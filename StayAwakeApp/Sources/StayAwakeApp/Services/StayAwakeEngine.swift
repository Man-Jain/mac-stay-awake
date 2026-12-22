import Foundation
import ServiceManagement
import StayAwakeSMC
import SwiftUI

@MainActor
final class StayAwakeEngine: ObservableObject {
    // MARK: - Published UI State
    @Published var isActive: Bool = false
    @Published var activeMode: AwakeMode = .standard
    @Published var selectedMode: AwakeMode = .standard
    @Published var selectedPreset: DurationPreset = .indefinite
    @Published var customHours: Int = 1
    @Published var customMinutes: Int = 30
    @Published var remainingSeconds: Int? = nil
    @Published var totalTimerSeconds: Int? = nil

    @Published var isBusy: Bool = false
    @Published var statusBanner: AlertBanner? = nil
    @Published var diagnostics: SystemDiagnostics = SystemDiagnostics()
    @Published var recentLogs: [SessionLogEntry] = []
    @Published var launchAtLogin: Bool = false
    @Published var lastRemoteSummary: String? = nil
    @Published var passwordlessReady: Bool = false

    @Published var liddownFanPreset: FanSpeedPreset
    @Published var liddownCustomFanPercent: Int
    @Published var remotemodeFanPreset: FanSpeedPreset
    @Published var remotemodeCustomFanPercent: Int

    // MARK: - Paths & Internals
    let stateDir: URL
    private let installedFanHelperPath = "/usr/local/libexec/stay-awake-fan"
    private let brightnessController = DisplayBrightnessController()
    private var pollTimer: Timer?
    private var countdownTimer: Timer?
    private var timerEndDate: Date?
    private var ownedCaffeinateProcess: Process?
    private var bannerClearWorkItem: DispatchWorkItem?

    private let commonBinPaths = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin"
    ]

    init() {
        let envState = ProcessInfo.processInfo.environment["XDG_STATE_HOME"]
        let baseDir: URL
        if let envState, !envState.isEmpty {
            baseDir = URL(fileURLWithPath: envState, isDirectory: true)
        } else {
            baseDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/state", isDirectory: true)
        }
        self.stateDir = baseDir.appendingPathComponent("stay-awake", isDirectory: true)

        let defaults = UserDefaults.standard
        self.liddownFanPreset = FanSpeedPreset(storageValue: defaults.string(forKey: "stayawake.liddownFanPreset"))
        let savedLidCustom = defaults.object(forKey: "stayawake.liddownCustomFanPercent") as? Int
        self.liddownCustomFanPercent = max(0, min(100, savedLidCustom ?? 60))

        if let savedRemote = defaults.string(forKey: "stayawake.remotemodeFanPreset") {
            self.remotemodeFanPreset = FanSpeedPreset(storageValue: savedRemote)
        } else {
            self.remotemodeFanPreset = .max
        }
        let savedRemoteCustom = defaults.object(forKey: "stayawake.remotemodeCustomFanPercent") as? Int
        self.remotemodeCustomFanPercent = max(0, min(100, savedRemoteCustom ?? 85))

        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        refreshLaunchAtLoginStatus()
        startPolling()
        Task {
            await refreshAll()
        }
    }

    // MARK: - Computed Helpers
    var configuredDurationSeconds: Int? {
        switch selectedPreset {
        case .indefinite:
            return nil
        case .minutes(let m):
            return m * 60
        case .custom:
            let total = (customHours * 3600) + (customMinutes * 60)
            return total > 0 ? total : 60
        }
    }

    var displayAccentColor: Color {
        let mode = isActive ? activeMode : selectedMode
        return mode.accentColor
    }

    var displaySecondaryAccentColor: Color {
        let mode = isActive ? activeMode : selectedMode
        return mode.secondaryAccentColor
    }

    var formattedCountdown: String? {
        guard let remaining = remainingSeconds, remaining >= 0 else { return nil }
        let hours = remaining / 3600
        let mins = (remaining % 3600) / 60
        let secs = remaining % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    var shortMenuBarCountdown: String? {
        guard let remaining = remainingSeconds, remaining >= 0 else { return nil }
        let hours = remaining / 3600
        let mins = (remaining % 3600) / 60
        let secs = remaining % 60
        if hours > 0 {
            return String(format: "%dh%02dm", hours, mins)
        }
        return String(format: "%02d:%02d", mins, secs)
    }

    var countdownProgress: Double? {
        guard let remaining = remainingSeconds, let total = totalTimerSeconds, total > 0 else {
            return nil
        }
        return max(0, min(1, Double(remaining) / Double(total)))
    }

    // MARK: - Lifecycle & Polling
    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshAll()
            }
        }

        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickCountdown()
            }
        }
    }

    private func tickCountdown() {
        guard isActive, let endDate = timerEndDate else {
            if remainingSeconds != nil && !isActive {
                remainingSeconds = nil
                totalTimerSeconds = nil
            }
            return
        }
        let secs = Int(ceil(endDate.timeIntervalSinceNow))
        if secs <= 0 {
            remainingSeconds = 0
            timerEndDate = nil
            removeStateFile("timer.end")
            Task {
                await stopSession(reason: "Timer finished — sleep settings restored.")
            }
        } else {
            remainingSeconds = secs
        }
    }

    func shutdownCleanup() {
        pollTimer?.invalidate()
        countdownTimer?.invalidate()
        // If we spawned caffeinate in this app session and it's active, stop cleanly on Quit
        // unless it's already inactive. Wait synchronously so liddown isn't left dangling if possible.
        if let proc = ownedCaffeinateProcess, proc.isRunning {
            proc.terminate()
            removeStateFile("caffeinate.pid")
            removeStateFile("flags")
            removeStateFile("timer.end")
        }
    }

    // MARK: - Public Actions
    func toggleSession() {
        Task {
            if isActive {
                await stopSession()
            } else {
                await startSession(mode: selectedMode, durationSeconds: configuredDurationSeconds)
            }
        }
    }

    func startWithPreset(mode: AwakeMode? = nil, minutes: Int? = nil) {
        if let mode { selectedMode = mode }
        if let minutes {
            selectedPreset = .minutes(minutes)
        }
        Task {
            if isActive {
                await stopSession(quiet: true)
            }
            await startSession(mode: selectedMode, durationSeconds: configuredDurationSeconds)
        }
    }

    func switchModeIfNeeded(to mode: AwakeMode) {
        selectedMode = mode
        guard isActive, mode != activeMode else { return }
        Task {
            let remaining = remainingSeconds
            await stopSession(quiet: true)
            await startSession(mode: mode, durationSeconds: remaining)
        }
    }

    func applyDurationOnTheFly(_ preset: DurationPreset) {
        selectedPreset = preset
        guard isActive else { return }

        if let seconds = configuredDurationSeconds {
            let end = Date().addingTimeInterval(TimeInterval(seconds))
            timerEndDate = end
            totalTimerSeconds = seconds
            remainingSeconds = seconds
            writeStateFile("timer.end", content: String(Int(end.timeIntervalSince1970)))
            showBanner(.info("Timer updated to \(preset.accessibilityLabel)."))
        } else {
            timerEndDate = nil
            totalTimerSeconds = nil
            remainingSeconds = nil
            removeStateFile("timer.end")
            showBanner(.info("Switched to indefinite session."))
        }
    }

    func updateCustomTimerOnTheFly() {
        guard isActive, selectedPreset == .custom else { return }
        if let seconds = configuredDurationSeconds {
            let end = Date().addingTimeInterval(TimeInterval(seconds))
            timerEndDate = end
            totalTimerSeconds = seconds
            remainingSeconds = seconds
            writeStateFile("timer.end", content: String(Int(end.timeIntervalSince1970)))
        }
    }

    // MARK: - Fan Control Settings
    func fanPreset(for mode: AwakeMode) -> FanSpeedPreset {
        switch mode {
        case .liddown: return liddownFanPreset
        case .remotemode: return remotemodeFanPreset
        case .standard: return .auto
        }
    }

    func customFanPercent(for mode: AwakeMode) -> Int {
        switch mode {
        case .liddown: return liddownCustomFanPercent
        case .remotemode: return remotemodeCustomFanPercent
        case .standard: return 60
        }
    }

    func resolvedFanPercent(for mode: AwakeMode) -> Int? {
        guard mode.supportsFanControl else { return nil }
        switch fanPreset(for: mode) {
        case .auto: return nil
        case .percent(let p): return max(0, min(100, p))
        case .max: return 100
        case .custom: return max(0, min(100, customFanPercent(for: mode)))
        }
    }

    func fanPresetSummary(for mode: AwakeMode) -> String {
        switch fanPreset(for: mode) {
        case .auto: return "System Auto"
        case .percent(let p): return "\(p)%"
        case .max: return "Max (100%)"
        case .custom: return "Custom \(customFanPercent(for: mode))%"
        }
    }

    func applyFanPreset(_ preset: FanSpeedPreset, for mode: AwakeMode) {
        guard mode.supportsFanControl else { return }
        let previousPreset = fanPreset(for: mode)
        saveFanPreset(preset, for: mode)

        if isActive && activeMode == mode {
            Task {
                let applied = await applyLiveFanSetting(for: mode)
                if !applied {
                    saveFanPreset(previousPreset, for: mode)
                }
            }
        }
    }

    private func saveFanPreset(_ preset: FanSpeedPreset, for mode: AwakeMode) {
        let defaults = UserDefaults.standard
        switch mode {
        case .liddown:
            liddownFanPreset = preset
            defaults.set(preset.storageValue, forKey: "stayawake.liddownFanPreset")
        case .remotemode:
            remotemodeFanPreset = preset
            defaults.set(preset.storageValue, forKey: "stayawake.remotemodeFanPreset")
        case .standard:
            return
        }
    }

    func setCustomFanPercent(_ percent: Int, for mode: AwakeMode, applyIfActive: Bool) {
        guard mode.supportsFanControl else { return }
        let clamped = max(0, min(100, percent))
        let defaults = UserDefaults.standard
        switch mode {
        case .liddown:
            liddownCustomFanPercent = clamped
            defaults.set(clamped, forKey: "stayawake.liddownCustomFanPercent")
        case .remotemode:
            remotemodeCustomFanPercent = clamped
            defaults.set(clamped, forKey: "stayawake.remotemodeCustomFanPercent")
        case .standard:
            return
        }

        if applyIfActive && isActive && activeMode == mode && fanPreset(for: mode) == .custom {
            Task { _ = await applyLiveFanSetting(for: mode) }
        }
    }

    @discardableResult
    func applyLiveFanSetting(for mode: AwakeMode) async -> Bool {
        guard !isBusy, mode.supportsFanControl else { return false }
        isBusy = true
        defer { isBusy = false }

        let targetPercent = resolvedFanPercent(for: mode)
        var succeeded = false

        if let pct = targetPercent {
            let telemetry = SMCClient.readTelemetry()
            if let helper = findActiveFanHelperBinary() {
                if telemetry.fanCount == 0 {
                    showBanner(.warning("No controllable fans detected on this Mac."))
                    return false
                }
                let args = (pct >= 100) ? [helper, "max"] : [helper, "percent", "\(pct)"]
                let res = await runPrivilegedCommands([args])
                if res.succeeded {
                    let label = (pct >= 100) ? "Max" : "\(pct)%"
                    writeStateFile("fan-method", content: "stay-awake-fan")
                    writeStateFile("fan-target", content: label)
                    showBanner(.info("Fan speed set to \(pct >= 100 ? "Max (100%)" : "\(pct)%")."))
                    succeeded = true
                } else if res.cancelled {
                    showBanner(.info("Cancelled — click \"Enable Now\" for passwordless control."))
                } else {
                    showBanner(.error("Could not update fan speed: \(res.errorMessage)"))
                }
            } else if let onlyFans = findBinary("only-fans") {
                let res = await runPrivilegedCommands([[onlyFans, "on"]])
                if res.succeeded {
                    writeStateFile("fan-method", content: "only-fans")
                    writeStateFile("fan-target", content: "Max")
                    showBanner(.info("Fans set to maximum (only-fans)."))
                    succeeded = true
                } else if !res.cancelled {
                    showBanner(.error("Could not update fan speed: \(res.errorMessage)"))
                }
            } else if let smcBin = findBinary("smc"), await enableSMCFansMax(smcBin: smcBin) {
                writeStateFile("fan-method", content: "smc")
                writeStateFile("fan-target", content: "Max")
                showBanner(.info("Fans set to maximum (smc)."))
                succeeded = true
            } else {
                showBanner(.warning("Fan helper unavailable on this Mac."))
            }
        } else {
            let method = readStateFile("fan-method")?.trimmingCharacters(in: .whitespacesAndNewlines)
            var ok = true
            if method == "only-fans", let onlyFans = findBinary("only-fans") {
                let res = await runPrivilegedCommands([[onlyFans, "off"]])
                ok = res.succeeded
            } else if method == "smc", let smcBin = findBinary("smc") {
                let res = await runShell(smcBin, args: ["-k", "FS! ", "-w", "0000"])
                ok = (res.exitCode == 0)
            } else if let helper = findActiveFanHelperBinary() {
                let res = await runPrivilegedCommands([[helper, "auto"]])
                ok = res.succeeded
            }

            if ok {
                removeStateFile("fan-method")
                removeStateFile("fan-target")
                showBanner(.info("Fans returned to system auto."))
                succeeded = true
            } else {
                showBanner(.warning("Could not reset fans to auto."))
            }
        }

        await refreshAll(force: true)
        return succeeded
    }

    func startSession(mode: AwakeMode, durationSeconds: Int?) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        ensureStateDir()

        if let existingPID = readRunningCaffeinatePID() {
            showBanner(.warning("Session already active (PID \(existingPID))."))
            await refreshAll(force: true)
            return
        }

        // 1. Elevated actions FIRST (pmset disablesleep 1 + optional fan control)
        //    Skip pmset elevation if SleepDisabled is already 1!
        var fanMethodUsed: String? = nil
        var fanTargetLabel: String? = nil
        let targetFanPercent = resolvedFanPercent(for: mode)

        if mode == .liddown || mode == .remotemode {
            let alreadyDisabled = await isSleepCurrentlyDisabled()
            var commandsToRun: [[String]] = []

            if !alreadyDisabled {
                commandsToRun.append(["/usr/bin/pmset", "-a", "disablesleep", "1"])
            }

            if let pct = targetFanPercent {
                let telemetry = SMCClient.readTelemetry()
                if let helper = findActiveFanHelperBinary(), telemetry.fanCount > 0 {
                    if pct >= 100 {
                        commandsToRun.append([helper, "max"])
                        fanTargetLabel = "Max"
                    } else {
                        commandsToRun.append([helper, "percent", "\(pct)"])
                        fanTargetLabel = "\(pct)%"
                    }
                    fanMethodUsed = "stay-awake-fan"
                } else if let onlyFans = findBinary("only-fans") {
                    commandsToRun.append([onlyFans, "on"])
                    fanMethodUsed = "only-fans"
                    fanTargetLabel = "Max"
                }
            }

            if !commandsToRun.isEmpty {
                let privResult = await runPrivilegedCommands(commandsToRun)
                if !privResult.succeeded {
                    if privResult.cancelled {
                        showBanner(.info("Administrator authentication cancelled."))
                    } else {
                        showBanner(.error("Could not enable \(mode.title): \(privResult.errorMessage)"))
                    }
                    await refreshAll(force: true)
                    return
                }
            }

            writeStateFile("liddown", content: "")
            if let fanMethodUsed {
                writeStateFile("fan-method", content: fanMethodUsed)
                if let fanTargetLabel {
                    writeStateFile("fan-target", content: fanTargetLabel)
                }
            } else {
                removeStateFile("fan-method")
                removeStateFile("fan-target")
            }
        }

        // 2. Start caffeinate process
        let caffeinateFlags = (mode == .remotemode) ? "-ims" : "-dims"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        process.arguments = [caffeinateFlags]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            showBanner(.error("Failed to launch caffeinate: \(error.localizedDescription)"))
            return
        }

        ownedCaffeinateProcess = process
        let pid = process.processIdentifier
        writeStateFile("caffeinate.pid", content: "\(pid)")
        writeStateFile("flags", content: caffeinateFlags)

        let liddownFlag = (mode == .liddown || mode == .remotemode) ? 1 : 0
        let remoteFlag = (mode == .remotemode) ? 1 : 0
        appendLog(pid: pid, liddown: liddownFlag, remotemode: remoteFlag)

        // 3. Remote mode non-root sub-steps (Tailscale, SMC CLI fallback fans, native DisplayServices dimming)
        if mode == .remotemode {
            writeStateFile("remotemode", content: "")
            await startRemoteModeExtras(
                fanMethodUsed: fanMethodUsed,
                fanTargetLabel: fanTargetLabel,
                targetFanPercent: targetFanPercent
            )
        }

        // 4. Timer setup
        if let seconds = durationSeconds, seconds > 0 {
            let end = Date().addingTimeInterval(TimeInterval(seconds))
            timerEndDate = end
            totalTimerSeconds = seconds
            remainingSeconds = seconds
            writeStateFile("timer.end", content: String(Int(end.timeIntervalSince1970)))
        } else {
            timerEndDate = nil
            totalTimerSeconds = nil
            remainingSeconds = nil
            removeStateFile("timer.end")
        }

        activeMode = mode
        isActive = true

        if mode == .remotemode, let summary = lastRemoteSummary {
            showBanner(.info(summary))
        } else {
            showBanner(.info("\(mode.title) session active (PID \(pid))."))
        }

        await refreshAll(force: true)
    }

    func stopSession(quiet: Bool = false, reason: String? = nil) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        var stoppedAny = false

        // 1. Kill caffeinate
        if let pid = readRunningCaffeinatePID() {
            terminatePID(pid)
            stoppedAny = true
        }
        if let proc = ownedCaffeinateProcess, proc.isRunning {
            proc.terminate()
            stoppedAny = true
        }
        ownedCaffeinateProcess = nil

        // Kill CLI background timer if one exists
        if let timerPIDStr = readStateFile("timer.pid"),
           let timerPID = Int32(timerPIDStr.trimmingCharacters(in: .whitespacesAndNewlines)),
           timerPID > 0 {
            kill(timerPID, SIGTERM)
        }

        // 2. Restore remote mode display & non-privileged SMC CLI fans
        if fileExists("remotemode") {
            await restoreRemoteDisplay()
        }
        let activeFanMethod = readStateFile("fan-method")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if activeFanMethod == "smc", let smcBin = findBinary("smc") {
            _ = await runShell(smcBin, args: ["-k", "FS! ", "-w", "0000"])
            removeStateFile("fan-method")
            removeStateFile("fan-target")
        }

        // 3. Privileged reverts: fan auto + pmset disablesleep 0 (only if needed!)
        let needsLiddownRevert = fileExists("liddown")
        let needsOnlyFansOff = (activeFanMethod == "only-fans")
        let needsHelperAuto = (activeFanMethod == "stay-awake-fan")

        var revertCommands: [[String]] = []
        if needsHelperAuto, let helper = findActiveFanHelperBinary() {
            revertCommands.append([helper, "auto"])
        } else if needsOnlyFansOff, let onlyFans = findBinary("only-fans") {
            revertCommands.append([onlyFans, "off"])
        }
        if needsLiddownRevert {
            if await isSleepCurrentlyDisabled() {
                revertCommands.append(["/usr/bin/pmset", "-a", "disablesleep", "0"])
            } else {
                removeStateFile("liddown")
            }
        }

        if !revertCommands.isEmpty {
            let privResult = await runPrivilegedCommands(revertCommands)
            if privResult.succeeded {
                if needsLiddownRevert { removeStateFile("liddown") }
                if needsOnlyFansOff || needsHelperAuto {
                    removeStateFile("fan-method")
                    removeStateFile("fan-target")
                }
            } else {
                showBanner(.error("Could not revert privileged settings — marker kept. Run: sudo pmset -a disablesleep 0"))
            }
        }

        if fileExists("remotemode") {
            removeStateFile("remotemode")
            removeStateFile("tailscale-up-ok")
        }

        removeStateFile("caffeinate.pid")
        removeStateFile("flags")
        removeStateFile("timer.pid")
        removeStateFile("timer.end")

        timerEndDate = nil
        totalTimerSeconds = nil
        remainingSeconds = nil
        lastRemoteSummary = nil
        isActive = false

        if !quiet {
            if let reason {
                showBanner(.info(reason))
            } else if stoppedAny && !fileExists("liddown") {
                showBanner(.info("Session stopped — normal sleep restored."))
            }
        }

        await refreshAll(force: true)
    }

    func revertStaleLiddown() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        if !(await isSleepCurrentlyDisabled()) {
            removeStateFile("liddown")
            showBanner(.info("System sleep is already enabled."))
            await refreshAll(force: true)
            return
        }

        let result = await runPrivilegedCommands([["/usr/bin/pmset", "-a", "disablesleep", "0"]])
        if result.succeeded {
            removeStateFile("liddown")
            showBanner(.info("System sleep re-enabled (disablesleep = 0)."))
        } else if result.cancelled {
            showBanner(.info("Authentication cancelled — disablesleep remains active."))
        } else {
            showBanner(.error("Failed to revert pmset: \(result.errorMessage)"))
        }
        await refreshAll(force: true)
    }

    func installPasswordlessSudo() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        let user = NSUserName()
        var allowed = [
            "/usr/bin/pmset -a disablesleep 0",
            "/usr/bin/pmset -a disablesleep 1"
        ]

        let bundledHelper = findBundledFanHelperBinary()
        if bundledHelper != nil {
            allowed.append("\(installedFanHelperPath) auto")
            allowed.append("\(installedFanHelperPath) max")
            allowed.append("\(installedFanHelperPath) percent *")
        }
        if let onlyFans = findBinary("only-fans") {
            allowed.append("\(onlyFans) on")
            allowed.append("\(onlyFans) off")
        }

        let ruleLine = "\(user) ALL=(root) NOPASSWD: " + allowed.joined(separator: ", ")
        let tmpFile = "/tmp/stay-awake-sudoers-\(UUID().uuidString)"
        let targetFile = "/etc/sudoers.d/stay-awake"

        // Write temp file from Swift so quoting stays simple, validate with visudo, install atomically
        do {
            try (ruleLine + "\n").write(toFile: tmpFile, atomically: true, encoding: .utf8)
        } catch {
            showBanner(.error("Could not stage sudoers rule: \(error.localizedDescription)"))
            return
        }
        defer { try? FileManager.default.removeItem(atPath: tmpFile) }

        var steps: [String] = []
        if let bundledHelper {
            steps.append("/bin/mkdir -p -m 0755 '/usr/local/libexec'")
            steps.append("/usr/bin/install -o root -g wheel -m 0755 \(shellQuote(bundledHelper)) \(shellQuote(installedFanHelperPath))")
        }
        steps.append("/usr/sbin/visudo -cf \(shellQuote(tmpFile))")
        steps.append("/usr/bin/install -o root -g wheel -m 0440 \(shellQuote(tmpFile)) \(targetFile)")

        let cmd = steps.joined(separator: " && ")
        let result = await runOsascriptElevated(cmd)
        if result.succeeded {
            await refreshPasswordlessStatus()
            showBanner(.info("Passwordless Lid-Down & fan control enabled — no more prompts!"))
        } else if result.cancelled {
            showBanner(.info("One-time setup cancelled."))
        } else {
            showBanner(.error("Setup failed: \(result.errorMessage)"))
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
        } catch {
            refreshLaunchAtLoginStatus()
            showBanner(.warning("Launch at Login requires running from the .app bundle (\(error.localizedDescription))."))
        }
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    // MARK: - Remote Mode Helpers
    private func startRemoteModeExtras(
        fanMethodUsed: String?,
        fanTargetLabel: String?,
        targetFanPercent: Int?
    ) async {
        var tsPart = "tailscale unavailable"
        if let tsBin = findTailscaleBinary() {
            let statusRes = await runShell(tsBin, args: ["status", "--json"])
            if statusRes.exitCode == 0 && statusRes.stdout.contains("\"BackendState\": \"Running\"") {
                writeStateFile("tailscale-up-ok", content: "")
                tsPart = "tailscale OK"
            } else {
                let res = await runShell(tsBin, args: ["up"])
                if res.exitCode == 0 {
                    writeStateFile("tailscale-up-ok", content: "")
                    tsPart = "tailscale OK"
                } else {
                    removeStateFile("tailscale-up-ok")
                    tsPart = "tailscale not confirmed"
                }
            }
        }

        var fanPart = "fans system auto"
        if let fanMethodUsed {
            fanPart = "fans \(fanTargetLabel ?? fanMethodUsed)"
        } else if targetFanPercent != nil, let smcBin = findBinary("smc") {
            if await enableSMCFansMax(smcBin: smcBin) {
                writeStateFile("fan-method", content: "smc")
                writeStateFile("fan-target", content: "Max")
                fanPart = "fans max (smc)"
            }
        }

        var displayPart = "brightness unchanged"
        let savedURL = stateURL("brightness.saved")
        if brightnessController.dimAllDisplays(savingTo: savedURL) {
            writeStateFile("display-method", content: "displayservices")
            displayPart = "brightness 0%"
        } else if let brightnessBin = findBinary("brightness") {
            let saved = await runShell(brightnessBin, args: ["-l"])
            if saved.exitCode == 0 && !saved.stdout.isEmpty {
                writeStateFile("brightness.saved", content: saved.stdout)
            }
            let dimRes = await runShell(brightnessBin, args: ["0"])
            if dimRes.exitCode == 0 {
                writeStateFile("display-method", content: "brightness")
                displayPart = "brightness 0%"
            }
        }

        lastRemoteSummary = "Remote — \(tsPart); \(displayPart); \(fanPart)."
    }

    private func restoreRemoteDisplay() async {
        guard fileExists("display-method") else { return }
        let method = readStateFile("display-method")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedURL = stateURL("brightness.saved")

        if method == "displayservices" {
            _ = brightnessController.restoreDisplays(from: savedURL)
        } else if let saved = readStateFile("brightness.saved"),
                  let brightnessBin = findBinary("brightness") {
            for line in saved.components(separatedBy: .newlines) {
                if let range = line.range(of: #"brightness\s+([0-9.]+)"#, options: .regularExpression) {
                    let matched = String(line[range])
                    let parts = matched.split(whereSeparator: \.isWhitespace)
                    if parts.count >= 2 {
                        _ = await runShell(brightnessBin, args: [String(parts[1])])
                        break
                    }
                }
            }
        }
        removeStateFile("brightness.saved")
        removeStateFile("display-method")
    }

    private func enableSMCFansMax(smcBin: String) async -> Bool {
        let countRes = await runShell(smcBin, args: ["-r", "FNum"])
        guard countRes.exitCode == 0,
              let hexRange = countRes.stdout.range(of: #"0x[0-9a-fA-F]+"#, options: .regularExpression),
              let fanCount = Int(countRes.stdout[hexRange].dropFirst(2), radix: 16),
              fanCount > 0 else {
            return false
        }

        var mask = 0
        for i in 0..<fanCount {
            let mxRes = await runShell(smcBin, args: ["-r", "F\(i)Mx"])
            guard mxRes.exitCode == 0 else { return false }
            guard let mxToken = mxRes.stdout.split(whereSeparator: \.isWhitespace).last,
                  let mxVal = Int(mxToken.replacingOccurrences(of: "0x", with: ""), radix: 16) else {
                return false
            }
            let maxRPM = mxVal >> 2
            let tgHex = String(format: "%04x", maxRPM << 2)
            let writeRes = await runShell(smcBin, args: ["-k", "F\(i)Tg", "-w", tgHex])
            if writeRes.exitCode != 0 { return false }
            mask |= (1 << i)
        }

        let maskHex = String(format: "%04x", mask)
        let modeRes = await runShell(smcBin, args: ["-k", "FS! ", "-w", maskHex])
        return modeRes.exitCode == 0
    }

    // MARK: - Live State & Diagnostics Refresh
    func refreshAll(force: Bool = false) async {
        if isBusy && !force { return }
        await refreshPasswordlessStatus()

        let runningPID = readRunningCaffeinatePID()
        let flags = readStateFile("flags")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasLiddown = fileExists("liddown")
        let hasRemotemode = fileExists("remotemode")

        let wasActive = isActive
        let detectedActive = (runningPID != nil)
        if detectedActive != isActive {
            isActive = detectedActive
        }

        if detectedActive {
            let detectedMode: AwakeMode
            if hasRemotemode {
                detectedMode = .remotemode
            } else if hasLiddown {
                detectedMode = .liddown
            } else {
                detectedMode = .standard
            }
            activeMode = detectedMode
            if !wasActive {
                selectedMode = detectedMode
            }

            // Sync timer from CLI or saved end date
            if timerEndDate == nil,
               let endStr = readStateFile("timer.end")?.trimmingCharacters(in: .whitespacesAndNewlines),
               let epoch = TimeInterval(endStr) {
                let end = Date(timeIntervalSince1970: epoch)
                if end > Date() {
                    timerEndDate = end
                    let rem = Int(ceil(end.timeIntervalSinceNow))
                    remainingSeconds = rem
                    if totalTimerSeconds == nil {
                        totalTimerSeconds = rem
                    }
                } else {
                    removeStateFile("timer.end")
                }
            }
        } else {
            if fileExists("caffeinate.pid") {
                removeStateFile("caffeinate.pid")
                removeStateFile("flags")
            }
            timerEndDate = nil
            remainingSeconds = nil
            totalTimerSeconds = nil
        }

        // Gather real system pmset, SMC fan & binary diagnostics in background
        let tsPath = findTailscaleBinary()
        let brPath = findBinary("brightness")
        let fanHelper = findActiveFanHelperBinary()
        let fanTool = (fanHelper != nil) ? "stay-awake-fan" : (findBinary("only-fans") != nil ? "only-fans" : (findBinary("smc") != nil ? "smc" : nil))
        let tsConfirmed = fileExists("tailscale-up-ok")
        let displayDimmed = fileExists("display-method")
        let fanMethod = readStateFile("fan-method")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fanTarget = readStateFile("fan-target")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let smcTelemetry = SMCClient.readTelemetry()

        let pmsetG = await runShell("/usr/bin/pmset", args: ["-g"])
        let pmsetA = await runShell("/usr/bin/pmset", args: ["-g", "assertions"])

        var diag = SystemDiagnostics()
        diag.caffeinatePID = runningPID
        diag.caffeinateFlags = flags
        diag.liddownMarkerPresent = hasLiddown
        diag.remotemodeMarkerPresent = hasRemotemode

        diag.tailscaleInstalled = (tsPath != nil)
        diag.tailscaleBinaryPath = tsPath
        diag.tailscaleUpConfirmed = tsConfirmed

        diag.brightnessCLIPath = brPath
        diag.brightnessDimmed = displayDimmed
        if let b = brightnessController.currentPrimaryBrightness() {
            diag.currentBrightnessPercent = Int(round(b * 100))
        }

        diag.fanToolName = fanTool
        diag.fansForcedMax = ((fanMethod != nil && !fanMethod!.isEmpty) || smcTelemetry.isAnyManual)
        diag.fanTargetLabel = fanTarget
        diag.fanTelemetry = smcTelemetry

        // Parse SleepDisabled from pmset -g
        for line in pmsetG.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("SleepDisabled") {
                let parts = trimmed.split(whereSeparator: \.isWhitespace)
                if let last = parts.last, last == "1" {
                    diag.sleepDisabled = true
                }
            }
        }

        // Parse assertions
        var assertionLines: [String] = []
        for line in pmsetA.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("PreventUserIdleDisplaySleep") {
                diag.preventDisplaySleep = trimmed.hasSuffix("1")
            } else if trimmed.hasPrefix("PreventUserIdleSystemSleep") {
                diag.preventIdleSystemSleep = trimmed.hasSuffix("1")
            } else if trimmed.hasPrefix("PreventSystemSleep ") {
                diag.preventSystemSleep = trimmed.hasSuffix("1")
            } else if trimmed.hasPrefix("pid ") {
                assertionLines.append(trimmed)
            }
        }
        diag.activeAssertionCount = assertionLines.count
        diag.assertionsSummary = assertionLines.prefix(6).joined(separator: "\n")

        self.diagnostics = diag
        self.recentLogs = readRecentLogs()
    }

    // MARK: - Subprocess & Privilege Helpers
    private struct ShellResult: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private struct PrivilegedResult {
        let succeeded: Bool
        let cancelled: Bool
        let errorMessage: String
    }

    private nonisolated func runShell(_ executable: String, args: [String]) async -> ShellResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = args

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    continuation.resume(returning: ShellResult(exitCode: proc.terminationStatus, stdout: outStr, stderr: errStr))
                } catch {
                    continuation.resume(returning: ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription))
                }
            }
        }
    }

    private func isSleepCurrentlyDisabled() async -> Bool {
        let pmsetG = await runShell("/usr/bin/pmset", args: ["-g"])
        for line in pmsetG.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("SleepDisabled") {
                if let last = trimmed.split(whereSeparator: \.isWhitespace).last {
                    return last == "1"
                }
            }
        }
        return false
    }

    private func refreshPasswordlessStatus() async {
        let pmsetRes = await runShell("/usr/bin/sudo", args: ["-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "1"])
        guard pmsetRes.exitCode == 0 else {
            passwordlessReady = false
            return
        }

        if findBundledFanHelperBinary() != nil {
            guard FileManager.default.isExecutableFile(atPath: installedFanHelperPath) else {
                passwordlessReady = false
                return
            }
            let fanRes = await runShell("/usr/bin/sudo", args: ["-n", "-l", installedFanHelperPath, "percent", "50"])
            passwordlessReady = (fanRes.exitCode == 0)
        } else {
            passwordlessReady = true
        }
    }

    private func runPrivilegedCommands(_ commands: [[String]]) async -> PrivilegedResult {
        var remaining: [[String]] = []
        for parts in commands {
            guard !parts.isEmpty else { continue }
            let res = await runShell("/usr/bin/sudo", args: ["-n"] + parts)
            if res.exitCode != 0 {
                remaining.append(parts)
            }
        }

        if remaining.isEmpty {
            return PrivilegedResult(succeeded: true, cancelled: false, errorMessage: "")
        }

        let shellCmd = remaining
            .map { $0.map { shellQuote($0) }.joined(separator: " ") }
            .joined(separator: " && ")
        return await runOsascriptElevated(shellCmd)
    }

    private func runOsascriptElevated(_ command: String) async -> PrivilegedResult {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"

        let osa = await runShell("/usr/bin/osascript", args: ["-e", script])
        if osa.exitCode == 0 {
            return PrivilegedResult(succeeded: true, cancelled: false, errorMessage: "")
        }

        let errLower = osa.stderr.lowercased()
        let cancelled = errLower.contains("user canceled") || errLower.contains("-128")
        return PrivilegedResult(
            succeeded: false,
            cancelled: cancelled,
            errorMessage: osa.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func readRunningCaffeinatePID() -> Int32? {
        guard let pidText = readStateFile("caffeinate.pid")?.trimmingCharacters(in: .whitespacesAndNewlines),
              let pid = Int32(pidText),
              pid > 0 else {
            return nil
        }
        guard kill(pid, 0) == 0 else {
            return nil
        }
        // Verify process is actually caffeinate (guards against stale PID reuse)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-p", "\(pid)", "-o", "comm="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        if (try? proc.run()) != nil {
            proc.waitUntilExit()
            let comm = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if comm.contains("caffeinate") {
                return pid
            }
            return nil
        }
        return pid
    }

    private func terminatePID(_ pid: Int32) {
        kill(pid, SIGTERM)
        usleep(150_000)
        if kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
    }

    private func findBundledFanHelperBinary() -> String? {
        let fm = FileManager.default
        let helpersPath = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/stay-awake-fan")
            .path
        if fm.isExecutableFile(atPath: helpersPath) {
            return helpersPath
        }
        if let siblingPath = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("stay-awake-fan")
            .path,
           fm.isExecutableFile(atPath: siblingPath) {
            return siblingPath
        }
        return nil
    }

    private func findActiveFanHelperBinary() -> String? {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: installedFanHelperPath) {
            return installedFanHelperPath
        }
        return findBundledFanHelperBinary()
    }

    private func findBinary(_ name: String) -> String? {
        let fm = FileManager.default
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = String(dir) + "/" + name
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        for dir in commonBinPaths {
            let candidate = dir + "/" + name
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private func findTailscaleBinary() -> String? {
        if let found = findBinary("tailscale") {
            return found
        }
        let macAppBin = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        if FileManager.default.isExecutableFile(atPath: macAppBin) {
            return macAppBin
        }
        return nil
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - State File Helpers
    private func ensureStateDir() {
        let defaults = UserDefaults.standard
        self.liddownFanPreset = FanSpeedPreset(storageValue: defaults.string(forKey: "stayawake.liddownFanPreset"))
        let savedLidCustom = defaults.object(forKey: "stayawake.liddownCustomFanPercent") as? Int
        self.liddownCustomFanPercent = max(0, min(100, savedLidCustom ?? 60))

        if let savedRemote = defaults.string(forKey: "stayawake.remotemodeFanPreset") {
            self.remotemodeFanPreset = FanSpeedPreset(storageValue: savedRemote)
        } else {
            self.remotemodeFanPreset = .max
        }
        let savedRemoteCustom = defaults.object(forKey: "stayawake.remotemodeCustomFanPercent") as? Int
        self.remotemodeCustomFanPercent = max(0, min(100, savedRemoteCustom ?? 85))

        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
    }

    private func stateURL(_ name: String) -> URL {
        stateDir.appendingPathComponent(name)
    }

    private func fileExists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: stateURL(name).path)
    }

    private func readStateFile(_ name: String) -> String? {
        try? String(contentsOf: stateURL(name), encoding: .utf8)
    }

    private func writeStateFile(_ name: String, content: String) {
        ensureStateDir()
        try? content.write(to: stateURL(name), atomically: true, encoding: .utf8)
    }

    private func removeStateFile(_ name: String) {
        try? FileManager.default.removeItem(at: stateURL(name))
    }

    private func appendLog(pid: Int32, liddown: Int, remotemode: Int) {
        ensureStateDir()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let ts = formatter.string(from: Date())
        let line = "\(ts) start pid=\(pid) liddown=\(liddown) remotemode=\(remotemode)\n"
        let logURL = stateURL("stay-awake.log")
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            if let data = line.data(using: .utf8) {
                handle.write(data)
            }
            try? handle.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    private func readRecentLogs() -> [SessionLogEntry] {
        guard let text = readStateFile("stay-awake.log") else { return [] }
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return lines.suffix(8).reversed().map { line in
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2 {
                return SessionLogEntry(timestamp: String(parts[0]), message: String(parts[1]))
            }
            return SessionLogEntry(timestamp: "", message: line)
        }
    }

    private func showBanner(_ banner: AlertBanner) {
        bannerClearWorkItem?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            statusBanner = banner
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.25)) {
                self?.statusBanner = nil
            }
        }
        bannerClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
    }
}
