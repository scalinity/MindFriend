import SwiftUI

// MARK: - Coping Kit Completion View

struct CopingKitCompletionView: View {
    @ObservedObject var viewModel: CopingKitsViewModel
    let kit: CopingKit

    @Environment(\.dismiss) private var dismiss
    @State private var selectedFeedback: Bool?
    @State private var feedbackComment: String = ""
    @State private var feedbackSaved = false
    @State private var isSendingFeedback = false
    @State private var feedbackError: String?

    var body: some View {
        VStack(spacing: SupportTheme.Spacing.l) {
            ScrollView {
                VStack(spacing: SupportTheme.Spacing.xl) {
                    // Celebration icon
                    celebrationIcon

                    // Success message
                    successMessage

                    // Stats
                    statsSection

                    // Feedback section
                    if feedbackSaved {
                        feedbackSubmittedSection
                    } else {
                        feedbackSection
                    }
                }
                .padding(SupportTheme.Spacing.m)
            }

            // Bottom action
            doneButton
        }
        .background(CelebrationBackdrop(palette: palette))
        .supportSheet()
    }

    private var palette: AreaPalette { SupportTheme.Area.copingKits.palette }

    // MARK: - Celebration Icon

    private var celebrationIcon: some View {
        CelebrationEmblem(.symbol("checkmark.circle.fill"), tint: palette.ink, fill: palette.heroGradient)
            .celebrationReveal()
            .padding(.top, SupportTheme.Spacing.m)
    }

    // MARK: - Success Message

    private var successMessage: some View {
        VStack(spacing: SupportTheme.Spacing.s) {
            Text("Well done")
                .font(.title)
                .fontWeight(.bold)

            Text(kit.contextTag.completionMessage)
                .font(.body)
                .foregroundStyle(SupportTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Stats Section

    private var statsSection: some View {
        VStack(spacing: SupportTheme.Spacing.m) {
            if let result = viewModel.completionResult {
                // XP is shown only when the server's response confirmed it.
                if let xp = result.xpAwarded, xp > 0 {
                HStack {
                    Image(systemName: "star.fill")
                        .foregroundStyle(SupportTheme.Celebration.gold)

                    Text("+\(xp) XP earned")
                        .fontWeight(.semibold)

                    Spacer()
                }
                .supportCard()
                }



                // Level up
                if let levelUp = result.levelUp {
                    HStack {
                        Image(systemName: "arrow.up.circle.fill")
                            .foregroundStyle(SupportTheme.Status.positive)

                        Text("Level \(levelUp.oldLevel) → \(levelUp.newLevel)")
                            .fontWeight(.semibold)

                        Spacer()
                    }
                    .supportCard()
                }
            } else {
                // Default stats
                HStack {
                    Image(systemName: "clock.fill")
                        .foregroundStyle(SupportTheme.Area.voice.palette.ink)

                    Text("\(kit.formattedDuration) completed")
                        .fontWeight(.medium)

                    Spacer()

                    Text("\(kit.stepsCount) steps")
                        .foregroundStyle(SupportTheme.textSecondary)
                }
                .supportCard()
            }
        }
    }

    // MARK: - Feedback Section

    private var feedbackSection: some View {
        VStack(spacing: SupportTheme.Spacing.m) {
            Text("Was this helpful?")
                .font(.headline)

            HStack(spacing: SupportTheme.Spacing.xl) {
                Button {
                    selectedFeedback = true
                } label: {
                    VStack(spacing: SupportTheme.Spacing.xs) {
                        Image(systemName: "hand.thumbsup.fill")
                            .font(.largeTitle)
                            .foregroundStyle(SupportTheme.Status.positive)
                        Text("Yes")
                            .font(.caption)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    selectedFeedback = false
                } label: {
                    VStack(spacing: SupportTheme.Spacing.xs) {
                        Image(systemName: "hand.thumbsdown.fill")
                            .font(.largeTitle)
                            .foregroundStyle(SupportTheme.textSecondary)
                        Text("Not really")
                            .font(.caption)
                    }
                }
                .buttonStyle(.plain)
            }

            // Comment field (optional)
            if selectedFeedback == false {
                TextField("How could we improve?", text: $feedbackComment)
                    .supportField()
                    .padding(.top, SupportTheme.Spacing.xs)
            }

            if let feedbackError {
                Text(feedbackError)
                    .font(.footnote)
                    .foregroundStyle(SupportTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .supportCard()
    }

    // MARK: - Feedback Submitted Section

    private var feedbackSubmittedSection: some View {
        HStack {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(SupportTheme.Status.positive)

            Text("Your feedback was saved.")
                .fontWeight(.medium)

            Spacer()
        }
        .supportCard()
    }

    // MARK: - Done Button

    private var doneButton: some View {
        VStack(spacing: SupportTheme.Spacing.xs) {
            Button {
                Task {
                    if let feedback = selectedFeedback, !feedbackSaved {
                        guard await sendFeedback(feedback) else { return }
                    }
                    viewModel.dismissCompletion()
                    dismiss()
                }
            } label: {
                Text(feedbackError == nil ? "Done" : "Try saving again")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CopingKitButtonStyle())
            .disabled(isSendingFeedback)

            if feedbackError != nil {
                Button("Close without saving feedback") {
                    viewModel.dismissCompletion()
                    dismiss()
                }
                .font(.footnote)
                .frame(minHeight: SupportTheme.minimumTarget)
            }
        }
        .padding(.horizontal, SupportTheme.Spacing.m)
        .padding(.bottom, SupportTheme.Spacing.m)
    }

    /// Saves feedback on its own. Returns false, with the reason shown, if it could not be saved.
    private func sendFeedback(_ helpful: Bool) async -> Bool {
        isSendingFeedback = true
        feedbackError = nil
        defer { isSendingFeedback = false }
        do {
            try await viewModel.submitFeedback(kitId: kit.id, helpful: helpful, comment: feedbackComment)
            feedbackSaved = true
            return true
        } catch {
            feedbackError = "Your feedback wasn't saved: \(CopingKitError.from(error).localizedDescription)"
            return false
        }
    }
}

// MARK: - Context Tag Extension

extension CopingKitContextTag {
    var completionMessage: String {
        switch self {
        case .anxiety:
            return "You took a moment to ground yourself and find calm. That's a powerful act of self-care."
        case .stress:
            return "You've given your nervous system a chance to reset. Remember, it's okay to take breaks."
        case .sadness:
            return "You showed up for yourself, even when it was hard. That's what matters most."
        case .sleep:
            return "Your mind and body are now better prepared for rest. Sleep well."
        case .focus:
            return "You've cleared mental space and centered yourself. Now you're ready to focus."
        case .crisis:
            return "You got through this moment. Remember, this feeling will pass. You're not alone."
        }
    }
}
