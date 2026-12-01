import SwiftUI

// MARK: - Coping Kit Detail View

struct CopingKitDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var viewModel: CopingKitsViewModel
    let initialKit: CopingKit
    private var kit: CopingKit { viewModel.selectedKit ?? initialKit }

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDiscard = false

    private var palette: AreaPalette { SupportTheme.Area.copingKits.palette }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Progress bar
                progressBar

                // Step content
                if viewModel.showCompletion {
                    // The kit was completed on the server: show the result.
                    CopingKitCompletionView(viewModel: viewModel, kit: kit)
                } else if let step = viewModel.currentStep {
                    ScrollView {
                        CopingKitStepView(
                            step: step,
                            stepNumber: viewModel.currentStepIndex + 1,
                            totalSteps: kit.stepsCount
                        )
                        .id(viewModel.currentStepIndex)
                    }
                } else {
                    // No step - show kit overview
                    kitOverviewContent
                }

                // Bottom action bar (the completion view has its own Done button)
                if !viewModel.showCompletion {
                    actionBar
                }
            }
            .supportScreen()
            .navigationTitle(kit.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        // A normal exit keeps saved progress on the server; discarding is its own action.
                        viewModel.exitKit()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                        .frame(minWidth: SupportTheme.minimumTarget, minHeight: SupportTheme.minimumTarget)
                        .accessibilityLabel("Close")
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    let pinned = kit.userState?.pinned ?? false
                    Button {
                        Task { await viewModel.togglePin(kit) }
                    } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin")
                            .foregroundStyle(pinned ? palette.ink : SupportTheme.textSecondary)
                            .frame(minWidth: SupportTheme.minimumTarget, minHeight: SupportTheme.minimumTarget)
                            .accessibilityLabel(pinned ? "Unpin" : "Pin")
                    }
                    .disabled(viewModel.isCompleting)
                }
            }
            .confirmationDialog("Discard your saved progress?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard progress", role: .destructive) {
                    Task {
                        if await viewModel.discardProgress() { dismiss() }
                    }
                }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("You'll start this kit from the beginning next time.")
            }
            .overlay {
                if viewModel.isCompleting || viewModel.isHydrating {
                    ProgressView()
                        .scaleEffect(1.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(SupportTheme.canvas.opacity(0.2))
                }
            }
            .safeAreaInset(edge: .bottom) {
                if viewModel.showError {
                    VStack(alignment: .leading, spacing: SupportTheme.Spacing.s) {
                        Text(viewModel.error?.localizedDescription ?? "An error occurred")

                        Button("OK") {
                            viewModel.dismissError()
                        }
                    }
                    .foregroundStyle(SupportTheme.textSecondary)
                    .buttonStyle(.supportSecondary)
                    .supportCard()
                    .padding(SupportTheme.Spacing.m)
                }
            }
        }
    }

    // MARK: - Progress Bar

    private var progressBar: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(SupportTheme.separator)
                    .frame(height: 4)

                Rectangle()
                    .fill(palette.ink)
                    .frame(width: geometry.size.width * viewModel.progressPercentage, height: 4)
            }
        }
        .frame(height: 4)
    }

    // MARK: - Kit Overview Content

    private var kitOverviewContent: some View {
        VStack(spacing: SupportTheme.Spacing.l) {
            Spacer()

            // Kit icon
            ZStack {
                Circle()
                    .fill(palette.tint)
                    .frame(width: 80, height: 80)

                Image(systemName: kit.contextIcon)
                    .font(.system(.largeTitle))
                    .foregroundStyle(palette.ink)
            }

            // Kit info
            VStack(spacing: SupportTheme.Spacing.xs) {
                Text(kit.description)
                    .font(.body)
                    .foregroundStyle(SupportTheme.textSecondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: SupportTheme.Spacing.m) {
                    Label(kit.formattedDuration, systemImage: "clock")
                    Label("\(kit.stepsCount) steps", systemImage: "list.bullet")
                }
                .font(.subheadline)
                .foregroundStyle(SupportTheme.textSecondary)
            }
            .padding(.horizontal, SupportTheme.Spacing.l)

            // Steps preview
            VStack(alignment: .leading, spacing: SupportTheme.Spacing.s) {
                Text("What's included")
                    .font(.headline)
                    .padding(.horizontal, SupportTheme.Spacing.m)

                ForEach(Array(kit.steps.enumerated()), id: \.offset) { index, step in
                    HStack {
                        Text("\(index + 1)")
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundStyle(palette.ink)
                            .frame(width: 24, height: 24)
                            .background(palette.tint)
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: SupportTheme.Spacing.xxs) {
                            Text(step.typeDescription)
                                .font(.subheadline)
                                .fontWeight(.medium)

                            if let instructions = step.instructions {
                                Text(instructions)
                                    .font(.caption)
                                    .foregroundStyle(SupportTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Spacer()

                        if let duration = step.durationSeconds {
                            Text("\(duration)s")
                                .font(.caption)
                                .foregroundStyle(SupportTheme.textSecondary)
                        }
                    }
                    .padding(.horizontal, SupportTheme.Spacing.m)
                }
            }

            Spacer()
        }
    }

    // MARK: - Action Bar

    private var actionBar: some View {
        VStack(spacing: SupportTheme.Spacing.xs) {
            if !kit.isPlayable && viewModel.isHydrating {
                Text("Loading this kit's steps…")
                    .font(.caption)
                    .foregroundStyle(SupportTheme.textSecondary)
            } else if !kit.isPlayable {
                Text("This kit's steps aren't available right now. Try again later.")
                    .font(.caption)
                    .foregroundStyle(SupportTheme.textSecondary)
                    .multilineTextAlignment(.center)
            } else if !viewModel.isKitComplete {
                // Step counter
                Text("Step \(viewModel.currentStepIndex + 1) of \(kit.stepsCount)")
                    .font(.caption)
                    .foregroundStyle(SupportTheme.textSecondary)
            }

            // Action button
            Button {
                Task {
                    if !viewModel.hasActiveSession {
                        await viewModel.startKit()
                    } else if viewModel.isKitComplete {
                        await viewModel.completeKit()
                    } else {
                        await viewModel.nextStep()
                    }
                }
            } label: {
                Text(buttonTitle)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CopingKitButtonStyle())
            .disabled(viewModel.isCompleting || viewModel.isHydrating || !kit.isPlayable)

            if viewModel.hasActiveSession {
                Button("Discard saved progress", role: .destructive) { confirmingDiscard = true }
                    .font(.footnote)
                    .frame(minHeight: SupportTheme.minimumTarget)
                    .disabled(viewModel.isCompleting)
            }
        }
        .padding(SupportTheme.Spacing.m)
        .background(SupportTheme.canvas)
    }

    private var buttonTitle: String {
        if viewModel.isCompleting {
            return "Loading..."
        } else if viewModel.isKitComplete {
            return "Complete"
        } else if !viewModel.hasActiveSession {
            return "Start Kit"
        } else {
            return "Continue"
        }
    }
}

// MARK: - Coping kit button

/// The primary action of a coping kit: the kit's pink with the accent button's text color, so the
/// label keeps its contrast in both appearances. At least 48pt tall, grows with the text.
struct CopingKitButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(SupportTheme.onAccent)
            .padding(.horizontal, SupportTheme.Spacing.m)
            .padding(.vertical, SupportTheme.Spacing.s)
            .frame(maxWidth: .infinity, minHeight: SupportTheme.primaryButtonHeight)
            .background(SupportTheme.Area.copingKits.palette.ink,
                        in: RoundedRectangle(cornerRadius: SupportTheme.controlRadius))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: SupportTheme.controlRadius))
    }
}

// MARK: - Coping Kit Step Extension

extension CopingKitStep {
    var typeDescription: String {
        switch type {
        case .exercise:
            return exerciseType.map { $0.capitalized } ?? "Exercise"
        case .grounding:
            return "Grounding"
        case .chatCheckin:
            return "Reflection"
        case .breathing:
            return breathingPattern?.displayName ?? "Breathing"
        }
    }
}
