import SwiftUI

struct HeroStatusCard: View {
    @ObservedObject var engine: StayAwakeEngine
    @State private var pulse = false

    private var activeMode: AwakeMode {
        engine.isActive ? engine.activeMode : engine.selectedMode
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                // Animated status orb
                ZStack {
                    if engine.isActive {
                        Circle()
                            .fill(activeMode.accentColor.opacity(0.24))
                            .frame(width: 56, height: 56)
                            .scaleEffect(pulse ? 1.18 : 0.94)
                            .opacity(pulse ? 0.35 : 0.85)
                            .animation(
                                .easeInOut(duration: 1.8).repeatForever(autoreverses: true),
                                value: pulse
                            )
                    }

                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            engine.isActive
                                ? LinearGradient(
                                    colors: [activeMode.accentColor, activeMode.secondaryAccentColor],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                : LinearGradient(
                                    colors: [Color.primary.opacity(0.10), Color.primary.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                        )
                        .frame(width: 48, height: 48)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(engine.isActive ? 0.35 : 0.12), lineWidth: 1)
                        )
                        .shadow(
                            color: engine.isActive ? activeMode.accentColor.opacity(0.40) : .clear,
                            radius: 12,
                            y: 4
                        )

                    Image(systemName: engine.isActive ? activeMode.icon : "moon.zzz.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(engine.isActive ? .white : .secondary)
                        .symbolEffect(.bounce, value: engine.isActive)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(engine.isActive ? "Awake" : "Sleep Allowed")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))

                        if engine.isActive {
                            Text(activeMode.title.uppercased())
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .tracking(0.6)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    Capsule()
                                        .fill(activeMode.accentColor.opacity(0.20))
                                )
                                .foregroundStyle(activeMode.accentColor)
                        }
                    }

                    Text(engine.isActive ? activeMode.activeDescription : "Ready to keep your Mac awake")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                // Primary Power Pill Button
                Button {
                    engine.toggleSession()
                } label: {
                    HStack(spacing: 6) {
                        if engine.isBusy {
                            ProgressView()
                                .controlSize(.small)
                                .tint(engine.isActive ? .primary : .white)
                        } else {
                            Image(systemName: engine.isActive ? "stop.fill" : "bolt.fill")
                                .font(.system(size: 11, weight: .bold))
                        }
                        Text(engine.isActive ? "Stop" : "Start")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .foregroundStyle(engine.isActive ? Color.primary : Color.white)
                    .background(
                        Capsule()
                            .fill(
                                engine.isActive
                                    ? AnyShapeStyle(Color.primary.opacity(0.12))
                                    : AnyShapeStyle(
                                        LinearGradient(
                                            colors: [activeMode.accentColor, activeMode.secondaryAccentColor],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                            )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                Color.white.opacity(engine.isActive ? 0.16 : 0.30),
                                lineWidth: 1
                            )
                    )
                    .shadow(
                        color: engine.isActive ? .clear : activeMode.accentColor.opacity(0.32),
                        radius: 8,
                        y: 3
                    )
                }
                .buttonStyle(.plain)
                .disabled(engine.isBusy)
            }

            // Live Countdown Bar (when timed session is running)
            if engine.isActive, let countdown = engine.formattedCountdown {
                VStack(spacing: 7) {
                    HStack {
                        Label("Auto-stop countdown", systemImage: "timer")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(countdown)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .contentTransition(.numericText())
                            .foregroundStyle(activeMode.accentColor)
                    }

                    if let progress = engine.countdownProgress {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.09))
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [activeMode.accentColor, activeMode.secondaryAccentColor],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(6, geo.size.width * progress))
                                    .animation(.linear(duration: 0.4), value: progress)
                            }
                        }
                        .frame(height: 5)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }

            // Stale liddown warning banner (session inactive, but pmset disablesleep=1 marker remains)
            if !engine.isActive && (engine.diagnostics.liddownMarkerPresent || engine.diagnostics.sleepDisabled) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("System sleep is still disabled")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("pmset disablesleep=1 is active")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Revert") {
                        Task { await engine.revertStaleLiddown() }
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.orange.opacity(0.20)))
                    .foregroundStyle(.orange)
                    .buttonStyle(.plain)
                    .disabled(engine.isBusy)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
                        )
                )
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    engine.isActive ? activeMode.accentColor.opacity(0.42) : Color.white.opacity(0.18),
                                    Color.white.opacity(0.05)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
        )
        .onAppear { pulse = true }
    }
}
