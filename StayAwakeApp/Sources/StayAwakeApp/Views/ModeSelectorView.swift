import SwiftUI

struct ModeSelectorView: View {
    @ObservedObject var engine: StayAwakeEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("MODE")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                if engine.selectedMode.requiresAdminPrivileges || engine.activeMode.requiresAdminPrivileges || !engine.passwordlessReady {
                    if engine.passwordlessReady {
                        Label("Passwordless Ready", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.green)
                    } else {
                        Button {
                            Task { await engine.installPasswordlessSudo() }
                        } label: {
                            Label("Skip Prompts (1-Time Setup)", systemImage: "key.fill")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(engine.displayAccentColor.opacity(0.16)))
                                .foregroundStyle(engine.displayAccentColor)
                        }
                        .buttonStyle(.plain)
                        .disabled(engine.isBusy)
                        .help("Install stay-awake-fan and update /etc/sudoers.d/stay-awake once so Lid-Down, Remote, and Fan Control never ask for your password again.")
                    }
                }
            }
            .padding(.horizontal, 2)

            HStack(spacing: 8) {
                ForEach(AwakeMode.allCases) { mode in
                    ModeCardButton(
                        mode: mode,
                        isSelected: engine.selectedMode == mode,
                        isRunningThisMode: engine.isActive && engine.activeMode == mode
                    ) {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                            engine.switchModeIfNeeded(to: mode)
                        }
                    }
                }
            }
        }
    }
}

private struct ModeCardButton: View {
    let mode: AwakeMode
    let isSelected: Bool
    let isRunningThisMode: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: mode.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSelected ? mode.accentColor : .secondary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isSelected ? mode.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                        )

                    Spacer()

                    if isRunningThisMode {
                        Circle()
                            .fill(mode.accentColor)
                            .frame(width: 7, height: 7)
                            .shadow(color: mode.accentColor, radius: 4)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                    Text(mode.shortSubtitle)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(
                        isSelected
                            ? mode.accentColor.opacity(0.12)
                            : Color.primary.opacity(isHovered ? 0.075 : 0.045)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? mode.accentColor.opacity(0.55)
                            : Color.white.opacity(isHovered ? 0.16 : 0.08),
                        lineWidth: isSelected ? 1.25 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}
