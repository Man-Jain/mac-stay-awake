import Foundation
import IOKit

public struct FanInfo: Equatable, Sendable {
    public let index: Int
    public let actualRPM: Int
    public let minRPM: Int
    public let maxRPM: Int
    public let targetRPM: Int
    public let isManual: Bool
}

public struct FanTelemetry: Equatable, Sendable {
    public let fans: [FanInfo]
    public let cpuTempCelsius: Int?

    public init(fans: [FanInfo] = [], cpuTempCelsius: Int? = nil) {
        self.fans = fans
        self.cpuTempCelsius = cpuTempCelsius
    }

    public var fanCount: Int { fans.count }
    public var isAnyManual: Bool { fans.contains(where: \.isManual) }

    public var averageRPM: Int? {
        guard !fans.isEmpty else { return nil }
        let sum = fans.reduce(0) { $0 + $1.actualRPM }
        return Int(round(Double(sum) / Double(fans.count)))
    }

    public var minPossibleRPM: Int? {
        fans.map(\.minRPM).min()
    }

    public var maxPossibleRPM: Int? {
        fans.map(\.maxRPM).max()
    }

    public func estimatedRPM(forPercent percent: Int) -> Int? {
        guard !fans.isEmpty else { return nil }
        let p = max(0, min(100, percent))
        let avgEst = fans.reduce(0.0) { acc, fan in
            let lo = Double(fan.minRPM)
            let hi = Double(max(fan.maxRPM, fan.minRPM))
            return acc + lo + (hi - lo) * (Double(p) / 100.0)
        } / Double(fans.count)
        return Int(round(avgEst))
    }
}

public enum SMCError: LocalizedError {
    case serviceNotFound
    case openFailed(kern_return_t)
    case keyNotFound(String)
    case readFailed(String, kern_return_t, UInt8)
    case writeFailed(String, kern_return_t, UInt8)
    case noFansDetected

    public var errorDescription: String? {
        switch self {
        case .serviceNotFound:
            return "AppleSMC service not found"
        case .openFailed(let kr):
            return "Failed to open AppleSMC (code \(kr))"
        case .keyNotFound(let key):
            return "SMC key '\(key)' not found"
        case .readFailed(let key, let kr, let res):
            return "Failed to read SMC key '\(key)' (kr=\(kr), res=\(res))"
        case .writeFailed(let key, let kr, let res):
            return "Failed to write SMC key '\(key)' (kr=\(kr), res=\(res))"
        case .noFansDetected:
            return "No controllable fans detected on this Mac"
        }
    }
}

public final class SMCClient {
    private struct SMCKeyData {
        struct vers_t {
            var major: UInt8 = 0
            var minor: UInt8 = 0
            var build: UInt8 = 0
            var reserved: UInt8 = 0
            var release: UInt16 = 0
        }
        struct pLimitData_t {
            var version: UInt16 = 0
            var length: UInt16 = 0
            var cpuPLimit: UInt32 = 0
            var gpuPLimit: UInt32 = 0
            var memPLimit: UInt32 = 0
        }
        struct keyInfo_t {
            var dataSize: UInt32 = 0
            var dataType: UInt32 = 0
            var dataAttributes: UInt8 = 0
            var pad1: UInt8 = 0
            var pad2: UInt8 = 0
            var pad3: UInt8 = 0
        }

        var key: UInt32 = 0
        var vers = vers_t()
        var pLimitData = pLimitData_t()
        var keyInfo = keyInfo_t()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var pad: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }

    private struct KeyValue {
        let dataType: String
        let dataSize: UInt32
        let bytes: [UInt8]
    }

    private let kSMCHandleYPCEvent: UInt32 = 2
    private let kSMCReadKey: UInt8 = 5
    private let kSMCWriteKey: UInt8 = 6
    private let kSMCGetKeyInfo: UInt8 = 9

    private var connection: io_connect_t = 0

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else {
            throw SMCError.serviceNotFound
        }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == KERN_SUCCESS else {
            throw SMCError.openFailed(kr)
        }
        self.connection = conn
    }

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
        }
    }

    // MARK: - Public Telemetry & Fan Control
    public static func readTelemetry() -> FanTelemetry {
        guard let client = try? SMCClient() else {
            return FanTelemetry()
        }
        return client.readFanTelemetry()
    }

    public func readFanTelemetry() -> FanTelemetry {
        let fanCount = readFanCount()
        guard fanCount > 0 else {
            return FanTelemetry(fans: [], cpuTempCelsius: readAverageCPUTemp())
        }

        let forceMask = readInt(key: "FS! ")
        var fans: [FanInfo] = []
        fans.reserveCapacity(fanCount)

        for i in 0..<fanCount {
            let actual = Int(round(readFloat(key: "F\(i)Ac") ?? 0))
            let minRPM = Int(round(readFloat(key: "F\(i)Mn") ?? 1200))
            let maxRPM = Int(round(readFloat(key: "F\(i)Mx") ?? 6000))
            let target = Int(round(readFloat(key: "F\(i)Tg") ?? Float(actual)))

            let isManual: Bool
            if let modeByte = readInt(key: "F\(i)Md") {
                isManual = (modeByte != 0)
            } else if let mask = forceMask {
                isManual = ((mask >> i) & 1) != 0
            } else {
                isManual = false
            }

            fans.append(
                FanInfo(
                    index: i,
                    actualRPM: actual,
                    minRPM: minRPM,
                    maxRPM: maxRPM,
                    targetRPM: target,
                    isManual: isManual
                )
            )
        }

        return FanTelemetry(fans: fans, cpuTempCelsius: readAverageCPUTemp())
    }

    public func setFansAuto() throws {
        let count = readFanCount()
        guard count > 0 else { throw SMCError.noFansDetected }

        var anyModeKey = false
        for i in 0..<count {
            let mdKey = "F\(i)Md"
            if keyExists(mdKey) {
                anyModeKey = true
                try writeInt(key: mdKey, value: 0)
            }
        }

        if keyExists("FS! ") {
            try writeInt(key: "FS! ", value: 0)
        } else if !anyModeKey {
            throw SMCError.keyNotFound("F0Md / FS! ")
        }
    }

    public func setFansPercent(_ percent: Int) throws {
        let clamped = max(0, min(100, percent))
        let count = readFanCount()
        guard count > 0 else { throw SMCError.noFansDetected }

        var intelMask = 0
        var usesAppleSiliconMode = false

        for i in 0..<count {
            let minRPM = readFloat(key: "F\(i)Mn") ?? 1200
            let maxRPM = readFloat(key: "F\(i)Mx") ?? 6000
            let target = minRPM + (maxRPM - minRPM) * (Float(clamped) / 100.0)

            let mdKey = "F\(i)Md"
            if keyExists(mdKey) {
                usesAppleSiliconMode = true
                try writeInt(key: mdKey, value: 1)
            } else {
                intelMask |= (1 << i)
            }

            try writeRPM(key: "F\(i)Tg", rpm: target)
        }

        if !usesAppleSiliconMode && keyExists("FS! ") {
            try writeInt(key: "FS! ", value: intelMask)
        }
    }

    public func setFansMax() throws {
        try setFansPercent(100)
    }

    // MARK: - Low-Level SMC Helpers
    private func readFanCount() -> Int {
        readInt(key: "FNum") ?? 0
    }

    private func readAverageCPUTemp() -> Int? {
        // Apple Silicon & Intel common die temperature keys
        let candidateKeys = ["Tp01", "Tp05", "Tp09", "Tp0T", "TC0P", "TC0D", "TC0E"]
        var readings: [Float] = []
        for k in candidateKeys {
            if let v = readFloat(key: k), v > 10 && v < 125 {
                readings.append(v)
            }
        }
        guard !readings.isEmpty else { return nil }
        let avg = readings.reduce(0, +) / Float(readings.count)
        return Int(round(avg))
    }

    private func keyExists(_ key: String) -> Bool {
        (try? getKeyInfo(key)) != nil
    }

    private func readInt(key: String) -> Int? {
        guard let kv = try? readKey(key) else { return nil }
        switch kv.bytes.count {
        case 1:
            return Int(kv.bytes[0])
        case 2:
            return Int((UInt16(kv.bytes[0]) << 8) | UInt16(kv.bytes[1]))
        default:
            return nil
        }
    }

    private func readFloat(key: String) -> Float? {
        guard let kv = try? readKey(key) else { return nil }
        if kv.dataType == "flt ", kv.bytes.count == 4 {
            return kv.bytes.withUnsafeBytes { $0.load(as: Float.self) }
        }
        if kv.dataType == "fpe2", kv.bytes.count == 2 {
            let raw = (UInt16(kv.bytes[0]) << 8) | UInt16(kv.bytes[1])
            return Float(raw >> 2) + Float(raw & 3) * 0.25
        }
        if kv.dataType == "sp78", kv.bytes.count == 2 {
            let raw = Int16(bitPattern: (UInt16(kv.bytes[0]) << 8) | UInt16(kv.bytes[1]))
            return Float(raw) / 256.0
        }
        return nil
    }

    private func writeInt(key: String, value: Int) throws {
        let info = try getKeyInfo(key)
        var bytes = [UInt8](repeating: 0, count: Int(info.dataSize))
        if info.dataSize == 1 {
            bytes[0] = UInt8(clamping: value)
        } else if info.dataSize == 2 {
            let v = UInt16(clamping: value)
            bytes[0] = UInt8((v >> 8) & 0xff)
            bytes[1] = UInt8(v & 0xff)
        } else {
            throw SMCError.writeFailed(key, -1, 0)
        }
        try writeKey(key, dataSize: info.dataSize, bytes: bytes)
    }

    private func writeRPM(key: String, rpm: Float) throws {
        let info = try getKeyInfo(key)
        let typeStr = fromFourCC(info.dataType)

        var bytes: [UInt8]
        if typeStr == "flt ", info.dataSize == 4 {
            var f = rpm
            bytes = withUnsafeBytes(of: &f) { Array($0) }
        } else if typeStr == "fpe2", info.dataSize == 2 {
            let clamped = max(0, min(16383, Int(round(rpm))))
            let encoded = UInt16(clamped << 2)
            bytes = [UInt8((encoded >> 8) & 0xff), UInt8(encoded & 0xff)]
        } else {
            throw SMCError.writeFailed(key, -1, 0)
        }

        try writeKey(key, dataSize: info.dataSize, bytes: bytes)
    }

    private func getKeyInfo(_ key: String) throws -> SMCKeyData.keyInfo_t {
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = fourCC(key)
        input.data8 = kSMCGetKeyInfo

        var outSize = MemoryLayout<SMCKeyData>.size
        let kr = IOConnectCallStructMethod(
            connection,
            kSMCHandleYPCEvent,
            &input,
            MemoryLayout<SMCKeyData>.size,
            &output,
            &outSize
        )
        guard kr == KERN_SUCCESS, output.result == 0, output.keyInfo.dataSize > 0 else {
            throw SMCError.keyNotFound(key)
        }
        return output.keyInfo
    }

    private func readKey(_ key: String) throws -> KeyValue {
        let info = try getKeyInfo(key)
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = fourCC(key)
        input.keyInfo.dataSize = info.dataSize
        input.data8 = kSMCReadKey

        var outSize = MemoryLayout<SMCKeyData>.size
        let kr = IOConnectCallStructMethod(
            connection,
            kSMCHandleYPCEvent,
            &input,
            MemoryLayout<SMCKeyData>.size,
            &output,
            &outSize
        )
        guard kr == KERN_SUCCESS, output.result == 0 else {
            throw SMCError.readFailed(key, kr, output.result)
        }
        let raw = withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(info.dataSize))) }
        return KeyValue(dataType: fromFourCC(info.dataType), dataSize: info.dataSize, bytes: raw)
    }

    private func writeKey(_ key: String, dataSize: UInt32, bytes: [UInt8]) throws {
        var input = SMCKeyData()
        var output = SMCKeyData()
        input.key = fourCC(key)
        input.keyInfo.dataSize = dataSize
        input.data8 = kSMCWriteKey

        withUnsafeMutableBytes(of: &input.bytes) { ptr in
            for idx in 0..<min(bytes.count, 32) {
                ptr[idx] = bytes[idx]
            }
        }

        var outSize = MemoryLayout<SMCKeyData>.size
        let kr = IOConnectCallStructMethod(
            connection,
            kSMCHandleYPCEvent,
            &input,
            MemoryLayout<SMCKeyData>.size,
            &output,
            &outSize
        )
        guard kr == KERN_SUCCESS, output.result == 0 else {
            throw SMCError.writeFailed(key, kr, output.result)
        }
    }

    private func fourCC(_ s: String) -> UInt32 {
        var result: UInt32 = 0
        for b in s.utf8.prefix(4) {
            result = (result << 8) | UInt32(b)
        }
        return result
    }

    private func fromFourCC(_ v: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((v >> 24) & 0xff),
            UInt8((v >> 16) & 0xff),
            UInt8((v >> 8) & 0xff),
            UInt8(v & 0xff)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }
}
