import SwiftUI

struct DiagnosticsDrawerView: View {
    @ObservedObject var engine: StayAwakeEngine
    @State private var isExpanded = false

    private var diag: SystemDiagnostics { engine.diagnostics }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("SYSTEM STATUS")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                if let pid = diag.caffeinatePID {
                    Text("PID \(pid) (\(diag.caffeinateFlags ?? "-dims"))")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 2)

            // 2x2 Rounded Bento Grid
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                StatusTile(
                    icon: "bed.double.fill",
                    title: "pmset Sleep",
                    value: diag.sleepDisabled ? "Disabled (1)" : "Normal (0)",
                    accent: diag.sleepDisabled ? .orange : .secondary,
                    isHighlighted: diag.sleepDisabled
                )

                StatusTile(
                    icon: "bolt.shield.fill",
                    title: "Assertions",
                    value: assertionLabel,
                    accent: (diag.preventIdleSystemSleep || diag.preventDisplaySleep || diag.preventSystemSleep)
                        ? engine.displayAccentColor
                        : .secondary,
                    isHighlighted: engine.isActive
                )

                StatusTile(
                    icon: "network",
                    title: "Tailscale",
                    value: tailscaleLabel,
                    accent: diag.tailscaleUpConfirmed ? .indigo : (diag.tailscaleInstalled ? .blue : .secondary),
                    isHighlighted: diag.tailscaleUpConfirmed
                )

                StatusTile(
                    icon: "fan.fill",
                    title: "Cooling & Dim",
                    value: coolingDisplayLabel,
                    accent: (diag.fansForcedMax || diag.brightnessDimmed) ? .purple : .secondary,
                    isHighlighted: diag.fansForcedMax || diag.brightnessDimmed
                )
            }

            // Collapsible Live Assertions & Log Card
            VStack(spacing: 0) {
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text("Live Assertions & Log")
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        Spacer()
                        Text("\(diag.activeAssertionCount)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    Divider()
                        .opacity(0.4)
                        .padding(.horizontal, 10)

                    VStack(alignment: .leading, spacing: 8) {
                        if !diag.fanTelemetry.fans.isEmpty {
                            HStack(spacing: 6) {
                                Text("Fans:")
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                ForEach(diag.fanTelemetry.fans, id: \.index) { fan in
                                    Text("F\(fan.index) \(fan.actualRPM)/\(fan.maxRPM) rpm")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(fan.isManual ? engine.displayAccentColor : .secondary)
                                }
                                if let temp = diag.fanTelemetry.cpuTempCelsius {
                                    Spacer()
                                    Text("\(temp)°C")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Divider().opacity(0.35)
                        }

                        if !diag.assertionsSummary.isEmpty {
                            Text(diag.assertionsSummary)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text("No active power assertions reported.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }

                        if !engine.recentLogs.isEmpty {
                            Divider().opacity(0.35)
                            Text("Recent Sessions")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                            ForEach(engine.recentLogs.prefix(4)) { entry in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(entry.timestamp.replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: ""))
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                    Text(entry.message)
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .padding(11)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    )
            )
        }
    }

    private var assertionLabel: String {
        var flags: [String] = []
        if diag.preventDisplaySleep { flags.append("Disp") }
        if diag.preventIdleSystemSleep { flags.append("Idle") }
        if diag.preventSystemSleep { flags.append("Sys") }
        if flags.isEmpty {
            return "\(diag.activeAssertionCount) system"
        }
        return flags.joined(separator: " • ")
    }

    private var tailscaleLabel: String {
        if diag.tailscaleUpConfirmed { return "Connected" }
        if diag.tailscaleInstalled { return "Installed" }
        return "Not found"
    }

    private var coolingDisplayLabel: String {
        let pctStr = diag.currentBrightnessPercent.map { "\($0)%" }
        let fanPart: String
        if let avgRPM = diag.fanTelemetry.averageRPM {
            fanPart = "\(avgRPM) rpm"
        } else if diag.fansForcedMax {
            fanPart = diag.fanTargetLabel ?? "Manual"
        } else {
            fanPart = "Auto"
        }

        if diag.brightnessDimmed {
            return "\(fanPart) • 0%"
        }
        if let pctStr {
            return "\(fanPart) • \(pctStr)"
        }
        return fanPart
    }
}

private struct StatusTile: View {
    let icon: String
    let title: String
    let value: String
    let accent: Color
    let isHighlighted: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isHighlighted ? accent : .secondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isHighlighted ? accent.opacity(0.16) : Color.primary.opacity(0.06))
                )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(isHighlighted ? .primary : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8.5)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isHighlighted ? accent.opacity(0.32) : Color.white.opacity(0.08),
                            lineWidth: 1
                        )
                )
        )
    }
}
