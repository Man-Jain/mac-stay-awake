import SwiftUI

struct ControlCenterView: View {
    @ObservedObject var engine: StayAwakeEngine
    @Binding var isPinned: Bool
    var onResize: ((CGSize) -> Void)? = nil
    var onClose: () -> Void
    var onQuit: () -> Void

    var body: some View {
        ZStack {
            // Native macOS frosted glass backing with continuous rounded corners
            VisualEffectSurface(material: .hudWindow, blendingMode: .behindWindow, cornerRadius: 24)

            // Subtle ambient glow when awake
            if engine.isActive {
                RadialGradient(
                    colors: [
                        engine.displayAccentColor.opacity(0.22),
                        engine.displaySecondaryAccentColor.opacity(0.08),
                        .clear
                    ],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 340
                )
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            VStack(spacing: 12) {
                headerBar

                if let banner = engine.statusBanner {
                    bannerView(banner)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                HeroStatusCard(engine: engine)

                ModeSelectorView(engine: engine)

                if (engine.isActive ? engine.activeMode : engine.selectedMode).supportsFanControl {
                    FanControlView(engine: engine)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                DurationPickerView(engine: engine)

                DiagnosticsDrawerView(engine: engine)

                footerBar
            }
            .padding(16)
        }
        .frame(width: 392)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { onResize?(geo.size) }
                    .onChange(of: geo.size) { _, newSize in
                        onResize?(newSize)
                    }
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.28),
                            Color.white.opacity(0.07)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: engine.isActive)
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: engine.selectedMode)
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: engine.statusBanner)
    }

    private var headerBar: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                engine.displayAccentColor.opacity(0.85),
                                engine.displaySecondaryAccentColor.opacity(0.85)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 24, height: 24)

                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white)
            }

            Text("Stay Awake")
                .font(.system(size: 14, weight: .semibold, design: .rounded))

            // Live status pill
            HStack(spacing: 5) {
                Circle()
                    .fill(engine.isActive ? engine.displayAccentColor : Color.secondary.opacity(0.5))
                    .frame(width: 6, height: 6)
                Text(engine.isActive ? "Active" : "Idle")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(engine.isActive ? .primary : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(Color.primary.opacity(0.06)))

            Spacer()

            HeaderIconButton(
                systemName: isPinned ? "pin.fill" : "pin",
                isActive: isPinned,
                accent: engine.displayAccentColor,
                helpText: isPinned ? "Unpin window" : "Pin window on screen"
            ) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    isPinned.toggle()
                }
            }

            HeaderIconButton(
                systemName: "arrow.clockwise",
                isActive: false,
                accent: engine.displayAccentColor,
                helpText: "Refresh system diagnostics"
            ) {
                Task { await engine.refreshAll() }
            }

            HeaderIconButton(
                systemName: "xmark",
                isActive: false,
                accent: engine.displayAccentColor,
                helpText: "Hide window"
            ) {
                onClose()
            }
        }
    }

    private func bannerView(_ banner: AlertBanner) -> some View {
        let tint: Color = banner.isError ? .red : (banner.isWarning ? .orange : engine.displayAccentColor)
        let iconName = banner.isError ? "xmark.circle.fill" : (banner.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")

        return HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 12))
                .foregroundStyle(tint)
            Text(banner.message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(tint.opacity(0.26), lineWidth: 1)
                )
        )
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { engine.launchAtLogin },
                set: { engine.setLaunchAtLogin($0) }
            )) {
                Text("Launch at Login")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            Spacer()

            HStack(spacing: 4) {
                Image(systemName: "terminal")
                    .font(.system(size: 9.5))
                Text("CLI Synced")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.045)))
            .help("Synced with ~/.local/state/stay-awake")

            Button {
                onQuit()
            } label: {
                Text("Quit")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 2)
    }
}

private struct HeaderIconButton: View {
    let systemName: String
    let isActive: Bool
    let accent: Color
    let helpText: String
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isActive ? accent : .secondary)
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(isActive ? accent.opacity(0.18) : Color.primary.opacity(hovered ? 0.11 : 0.06))
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovered = $0 }
    }
}
