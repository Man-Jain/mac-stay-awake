import CoreGraphics
import Foundation

struct DisplayBrightnessController {
    private typealias GetBrightnessFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (UInt32, Float) -> Int32

    private let handle: UnsafeMutableRawPointer?
    private let getFn: GetBrightnessFn?
    private let setFn: SetBrightnessFn?

    init() {
        let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        self.handle = h
        if let h {
            self.getFn = dlsym(h, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetBrightnessFn.self) }
            self.setFn = dlsym(h, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: SetBrightnessFn.self) }
        } else {
            self.getFn = nil
            self.setFn = nil
        }
    }

    var isAvailable: Bool {
        getFn != nil && setFn != nil
    }

    func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success, count > 0 else {
            return [CGMainDisplayID()]
        }
        return Array(ids.prefix(Int(count)))
    }

    func currentPrimaryBrightness() -> Float? {
        guard let getFn else { return nil }
        let displays = onlineDisplays()
        // Prefer built-in display first, otherwise main display
        let preferred = displays.first(where: { CGDisplayIsBuiltin($0) != 0 }) ?? CGMainDisplayID()
        var value: Float = -1
        if getFn(preferred, &value) == 0, value >= 0 {
            return value
        }
        for id in displays {
            var v: Float = -1
            if getFn(id, &v) == 0, v >= 0 {
                return v
            }
        }
        return nil
    }

    /// Saves current brightness for all controllable displays and sets them to 0.
    func dimAllDisplays(savingTo savedURL: URL) -> Bool {
        guard let getFn, let setFn else { return false }

        var savedLines: [String] = []
        var dimmedAny = false

        for id in onlineDisplays() {
            var current: Float = -1
            if getFn(id, &current) == 0, current >= 0 {
                savedLines.append("display:\(id)=\(current)")
                if setFn(id, 0.0) == 0 {
                    dimmedAny = true
                }
            }
        }

        if !savedLines.isEmpty {
            try? savedLines.joined(separator: "\n").write(to: savedURL, atomically: true, encoding: .utf8)
        }
        return dimmedAny
    }

    /// Restores brightness from saved file.
    func restoreDisplays(from savedURL: URL) -> Bool {
        guard let setFn,
              let content = try? String(contentsOf: savedURL, encoding: .utf8) else {
            return false
        }

        var restoredAny = false
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("display:") {
                let payload = line.dropFirst("display:".count)
                let parts = payload.split(separator: "=", maxSplits: 1)
                if parts.count == 2,
                   let id = UInt32(parts[0]),
                   let value = Float(parts[1]) {
                    let clamped = max(0.05, min(1.0, value))
                    if setFn(id, clamped) == 0 {
                        restoredAny = true
                    }
                }
            }
        }
        return restoredAny
    }

    func setPrimaryBrightness(_ value: Float) -> Bool {
        guard let setFn else { return false }
        let clamped = max(0.0, min(1.0, value))
        var ok = false
        for id in onlineDisplays() {
            if setFn(id, clamped) == 0 {
                ok = true
            }
        }
        return ok
    }
}
