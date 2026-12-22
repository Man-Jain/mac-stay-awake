import Foundation
import StayAwakeSMC
import SwiftUI

enum AwakeMode: String, CaseIterable, Identifiable, Codable {
    case standard
    case liddown
    case remotemode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .liddown: return "Lid-Down"
        case .remotemode: return "Remote"
        }
    }

    var shortSubtitle: String {
        switch self {
        case .standard: return "caffeinate -dims"
        case .liddown: return "pmset disablesleep"
        case .remotemode: return "Headless + Tailscale"
        }
    }

    var activeDescription: String {
        switch self {
        case .standard:
            return "Blocking display, idle, disk & AC sleep"
        case .liddown:
            return "Lid-closed sleep disabled system-wide"
        case .remotemode:
            return "Headless mode • lid-down, Tailscale & cooling"
        }
    }

    var icon: String {
        switch self {
        case .standard: return "cup.and.saucer.fill"
        case .liddown: return "macbook"
        case .remotemode: return "antenna.radiowaves.left.and.right"
        }
    }

    var accentColor: Color {
        switch self {
        case .standard: return Color(red: 0.20, green: 0.82, blue: 0.62)
        case .liddown: return Color(red: 1.00, green: 0.62, blue: 0.22)
        case .remotemode: return Color(red: 0.45, green: 0.56, blue: 1.00)
        }
    }

    var secondaryAccentColor: Color {
        switch self {
        case .standard: return Color(red: 0.14, green: 0.66, blue: 0.88)
        case .liddown: return Color(red: 0.96, green: 0.38, blue: 0.32)
        case .remotemode: return Color(red: 0.72, green: 0.42, blue: 0.98)
        }
    }

    var requiresAdminPrivileges: Bool {
        switch self {
        case .standard: return false
        case .liddown, .remotemode: return true
        }
    }

    var supportsFanControl: Bool {
        switch self {
        case .standard: return false
        case .liddown, .remotemode: return true
        }
    }
}

enum FanSpeedPreset: Equatable, Hashable, Identifiable {
    case auto
    case percent(Int)
    case max
    case custom

    var id: String {
        switch self {
        case .auto: return "auto"
        case .percent(let p): return "p_\(p)"
        case .max: return "max"
        case .custom: return "custom"
        }
    }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .percent(let p): return "\(p)%"
        case .max: return "Max"
        case .custom: return "Custom"
        }
    }

    var storageValue: String {
        switch self {
        case .auto: return "auto"
        case .percent(let p): return "percent:\(p)"
        case .max: return "max"
        case .custom: return "custom"
        }
    }

    init(storageValue: String?) {
        guard let storageValue else {
            self = .auto
            return
        }
        if storageValue == "max" {
            self = .max
        } else if storageValue == "custom" {
            self = .custom
        } else if storageValue.hasPrefix("percent:"),
                  let p = Int(storageValue.dropFirst("percent:".count)) {
            self = .percent(Swift.max(0, Swift.min(100, p)))
        } else {
            self = .auto
        }
    }

    static let defaults: [FanSpeedPreset] = [
        .auto,
        .percent(50),
        .percent(75),
        .max,
        .custom
    ]
}

enum DurationPreset: Equatable, Hashable, Identifiable {
    case indefinite
    case minutes(Int)
    case custom

    var id: String {
        switch self {
        case .indefinite: return "indefinite"
        case .minutes(let m): return "m_\(m)"
        case .custom: return "custom"
        }
    }

    var title: String {
        switch self {
        case .indefinite: return "∞"
        case .minutes(let m):
            if m >= 60 && m % 60 == 0 {
                return "\(m / 60)h"
            }
            return "\(m)m"
        case .custom: return "Custom"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .indefinite: return "Indefinite"
        case .minutes(let m):
            if m >= 60 && m % 60 == 0 {
                let hrs = m / 60
                return hrs == 1 ? "1 hour" : "\(hrs) hours"
            }
            return "\(m) minutes"
        case .custom: return "Custom duration"
        }
    }

    static let defaults: [DurationPreset] = [
        .indefinite,
        .minutes(15),
        .minutes(30),
        .minutes(60),
        .minutes(120),
        .minutes(240),
        .custom
    ]
}

struct SystemDiagnostics: Equatable {
    var sleepDisabled: Bool = false
    var preventDisplaySleep: Bool = false
    var preventIdleSystemSleep: Bool = false
    var preventSystemSleep: Bool = false
    var activeAssertionCount: Int = 0
    var assertionsSummary: String = ""

    var tailscaleInstalled: Bool = false
    var tailscaleBinaryPath: String?
    var tailscaleUpConfirmed: Bool = false

    var brightnessCLIPath: String?
    var brightnessDimmed: Bool = false
    var currentBrightnessPercent: Int? = nil

    var fanToolName: String? // "stay-awake-fan", "only-fans", or "smc"
    var fansForcedMax: Bool = false
    var fanTargetLabel: String? = nil
    var fanTelemetry: FanTelemetry = FanTelemetry()

    var caffeinatePID: Int32?
    var caffeinateFlags: String?
    var liddownMarkerPresent: Bool = false
    var remotemodeMarkerPresent: Bool = false
}

struct SessionLogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: String
    let message: String
}

enum AlertBanner: Equatable {
    case info(String)
    case warning(String)
    case error(String)

    var message: String {
        switch self {
        case .info(let m), .warning(let m), .error(let m): return m
        }
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }

    var isWarning: Bool {
        if case .warning = self { return true }
        return false
    }
}
