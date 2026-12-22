import SwiftUI

struct DurationPickerView: View {
    @ObservedObject var engine: StayAwakeEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("DURATION")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(engine.selectedPreset.accessibilityLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)

            HStack(spacing: 5) {
                ForEach(DurationPreset.defaults) { preset in
                    let isSelected = engine.selectedPreset == preset
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            engine.applyDurationOnTheFly(preset)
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
                }
            }

            if engine.selectedPreset == .custom {
                HStack(spacing: 12) {
                    StepperPill(
                        label: "Hours",
                        value: $engine.customHours,
                        range: 0...24
                    ) {
                        engine.updateCustomTimerOnTheFly()
                    }

                    StepperPill(
                        label: "Mins",
                        value: $engine.customMinutes,
                        range: 0...55,
                        step: 5
                    ) {
                        engine.updateCustomTimerOnTheFly()
                    }
                }
                .padding(.top, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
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
}

private struct StepperPill: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    let onChange: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                let next = value - step
                if next >= range.lowerBound {
                    value = next
                    onChange()
                }
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)

            Text("\(value)")
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .frame(minWidth: 22)

            Button {
                let next = value + step
                if next <= range.upperBound {
                    value = next
                    onChange()
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}
