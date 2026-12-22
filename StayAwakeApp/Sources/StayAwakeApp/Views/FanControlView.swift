import StayAwakeSMC
import SwiftUI

struct FanControlView: View {
    @ObservedObject var engine: StayAwakeEngine

    private var currentMode: AwakeMode {
        engine.isActive ? engine.activeMode : engine.selectedMode
    }

    private var telemetry: FanTelemetry {
        engine.diagnostics.fanTelemetry
    }

    private var activePreset: FanSpeedPreset {
        engine.fanPreset(for: currentMode)
    }

    private var customPercentBinding: Binding<Double> {
        Binding(
            get: { Double(engine.customFanPercent(for: currentMode)) },
            set: { engine.setCustomFanPercent(Int($0.rounded()), for: currentMode, applyIfActive: false) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "fan.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(telemetry.isAnyManual ? engine.displayAccentColor : .secondary)

                Text("FAN COOLING")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                if let temp = telemetry.cpuTempCelsius {
                    Text("\(temp)°C")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(telemetrySummary)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(telemetry.isAnyManual ? engine.displayAccentColor : .secondary)
            }
            .padding(.horizontal, 2)

            if telemetry.fanCount == 0 && engine.diagnostics.fanToolName == nil {
                HStack(spacing: 8) {
                    Image(systemName: "wind")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text("Passive cooling — no hardware fans detected on this Mac.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            } else {
                HStack(spacing: 5) {
                    ForEach(FanSpeedPreset.defaults) { preset in
                        let isSelected = activePreset == preset
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                engine.applyFanPreset(preset, for: currentMode)
                            }
                        } label: {
                            Text(preset.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6.5)
                                .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.78))
                                .background(
                                    Capsule()
                                        .fill(
                                            isSelected
                                                ? AnyShapeStyle(
                                                    LinearGradient(
                                                        colors: [
                                                            engine.displayAccentColor,
                                                            engine.displaySecondaryAccentColor
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                : AnyShapeStyle(Color.primary.opacity(0.06))
                                        )
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            Color.white.opacity(isSelected ? 0.25 : 0.06),
                                            lineWidth: 0.8
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(engine.isBusy)
                    }
                }

                if activePreset == .custom {
                    VStack(spacing: 5) {
                        HStack {
                            Text("Target Speed")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(customTargetLabel)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(engine.displayAccentColor)
                        }

                        Slider(value: customPercentBinding, in: 0...100, step: 5) { editing in
                            if !editing {
                                engine.setCustomFanPercent(
                                    engine.customFanPercent(for: currentMode),
                                    for: currentMode,
                                    applyIfActive: true
                                )
                            }
                        }
                        .tint(engine.displayAccentColor)
                        .controlSize(.small)
                        .disabled(engine.isBusy)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if !engine.passwordlessReady {
                    HStack(spacing: 8) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                        Text("1-time setup needed to skip password prompts")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("Enable Now") {
                            Task { await engine.installPasswordlessSudo() }
                        }
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.orange.opacity(0.20)))
                        .foregroundStyle(.orange)
                        .buttonStyle(.plain)
                        .disabled(engine.isBusy)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.09))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.orange.opacity(0.22), lineWidth: 1)
                            )
                    )
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                )
        )
    }

    private var telemetrySummary: String {
        if let avg = telemetry.averageRPM {
            let modeTag = telemetry.isAnyManual ? "Manual" : "Auto"
            return "\(avg) RPM • \(modeTag)"
        }
        return engine.fanPresetSummary(for: currentMode)
    }

    private var customTargetLabel: String {
        let pct = engine.customFanPercent(for: currentMode)
        if let est = telemetry.estimatedRPM(forPercent: pct) {
            return "\(pct)% (~\(est) RPM)"
        }
        return "\(pct)%"
    }
}
