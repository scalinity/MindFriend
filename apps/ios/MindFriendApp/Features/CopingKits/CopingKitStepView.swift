import SwiftUI

// MARK: - Coping Kit Step View

struct CopingKitStepView: View {
    let step: CopingKitStep
    let stepNumber: Int
    let totalSteps: Int

    @State private var timerInterval: ClosedRange<Date>?

    private var palette: AreaPalette { SupportTheme.Area.copingKits.palette }

    var body: some View {
        VStack(spacing: SupportTheme.Spacing.l) {
            // Step header
            stepHeader

            // Step content
            stepContent

            if let duration = step.durationSeconds, duration > 0 {
                timerView(duration: duration)
            }
        }
        .padding(SupportTheme.Spacing.m)
    }

    // MARK: - Step Header

    private var stepHeader: some View {
        VStack(spacing: SupportTheme.Spacing.xs) {
            Text("Step \(stepNumber) of \(totalSteps)")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(palette.ink)

            Text(step.typeDescription)
                .font(.title2)
                .fontWeight(.bold)
        }
    }

    // MARK: - Step Content

    @ViewBuilder
    private var stepContent: some View {
        VStack(spacing: SupportTheme.Spacing.m) {
            // Step prompt
            Text(step.prompt)
                .font(.body)
                .multilineTextAlignment(.center)
                .padding(SupportTheme.Spacing.m)

            // Instructions (if any)
            if let instructions = step.instructions {
                Text(instructions)
                    .font(.subheadline)
                    .foregroundStyle(SupportTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, SupportTheme.Spacing.m)
            }

            // Breathing pattern visualization
            if let pattern = step.breathingPattern {
                BreathingVisualization(pattern: pattern)
                    .frame(height: 200)
            }
        }
    }

    // MARK: - Timer View

    private func timerView(duration: Int) -> some View {
        VStack(spacing: SupportTheme.Spacing.s) {
            Group {
                if let timerInterval {
                    Text(timerInterval: timerInterval, countsDown: true, showsHours: false)
                } else {
                    Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                }
            }
            .font(.system(.largeTitle, design: .rounded).weight(.medium))
            .monospacedDigit()
            .multilineTextAlignment(.center)

            Button {
                if timerInterval == nil {
                    let start = Date()
                    timerInterval = start...start.addingTimeInterval(TimeInterval(duration))
                } else {
                    timerInterval = nil
                }
            } label: {
                Label(timerInterval == nil ? "Start timer" : "Reset timer",
                      systemImage: timerInterval == nil ? "play.fill" : "arrow.counterclockwise")
            }
            .buttonStyle(.supportSecondary)
        }
    }
}

// MARK: - Breathing Visualization

struct BreathingVisualization: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let pattern: BreathingPattern

    @State private var phase: BreathingPhase = .inhale
    @State private var scale: CGFloat = 0.8
    @State private var animationCompleted = false

    private var palette: AreaPalette { SupportTheme.Area.copingKits.palette }

    enum BreathingPhase {
        case inhale
        case holdAfterInhale
        case exhale
        case holdAfterExhale
    }

    var body: some View {
        ZStack {
            // Outer circle
            Circle()
                .stroke(palette.ink.opacity(reduceTransparency ? 1 : 0.25), lineWidth: 4)
                .frame(width: 180, height: 180)

            // Animated inner circle: a calm tint behind the phase text, outlined in the kit's pink
            Circle()
                .fill(reduceTransparency ? palette.tint : palette.ink.opacity(0.3))
                .overlay(Circle().strokeBorder(palette.ink, lineWidth: 3))
                .frame(width: reduceMotion ? 100 : 100 * scale, height: reduceMotion ? 100 : 100 * scale)

            // Text overlay
            VStack {
                Text(phaseText)
                    .font(.headline)
                    .id(phaseText)
                    .transition(.opacity)
                    .foregroundStyle(SupportTheme.textPrimary)

                if animationCompleted {
                    Text("Breathe naturally")
                        .font(.caption)
                        .foregroundStyle(SupportTheme.textPrimary.opacity(0.8))
                }
            }
        }
        .onAppear {
            startAnimation()
        }
    }

    private var phaseText: String {
        switch phase {
        case .inhale: return "Inhale"
        case .holdAfterInhale: return "Hold"
        case .exhale: return "Exhale"
        case .holdAfterExhale: return "Hold"
        }
    }

    private func startAnimation() {
        let inhaleDuration = Double(pattern.inhaleSeconds)
        let holdInhaleDuration = Double(pattern.holdAfterInhaleSeconds)
        let exhaleDuration = Double(pattern.exhaleSeconds)
        let holdExhaleDuration = Double(pattern.holdAfterExhaleSeconds)

        let totalDuration = inhaleDuration + holdInhaleDuration + exhaleDuration + holdExhaleDuration

        // Calculate scale based on breath ratio
        let inhaleScale: CGFloat = 1.3
        let exhaleScale: CGFloat = 0.7

        // Create animation sequence
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: inhaleDuration)) {
            phase = .inhale
            scale = inhaleScale
        }

        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: holdInhaleDuration).delay(inhaleDuration)) {
            phase = .holdAfterInhale
        }

        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: exhaleDuration).delay(inhaleDuration + holdInhaleDuration)) {
            phase = .exhale
            scale = exhaleScale
        }

        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: holdExhaleDuration).delay(inhaleDuration + holdInhaleDuration + exhaleDuration)) {
            phase = .holdAfterExhale
        }

        // Loop animation
        DispatchQueue.main.asyncAfter(deadline: .now() + totalDuration + 0.1) {
            animationCompleted = true
            // Optionally loop again or just show "breathe naturally"
        }
    }
}

// MARK: - Preview

#Preview {
    CopingKitStepView(
        step: CopingKitStep(
            type: .breathing,
            exerciseType: nil,
            prompt: "Inhale for 4 seconds, hold for 7, exhale for 8",
            durationSeconds: 60,
            durationCycles: 3,
            breathingPattern: BreathingPattern.calm478,
            instructions: "Repeat this pattern 3 times"
        ),
        stepNumber: 1,
        totalSteps: 3
    )
}
