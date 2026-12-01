//
//  InsightsTutorialFlow.swift
//  MindFriendApp
//
//  First-time tutorial for Weekly Insights
//  Explains summaries, trends, and AI recommendations
//

import SwiftUI

/// Main container for the Insights tutorial walkthrough
struct InsightsTutorialFlow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onComplete: () -> Void

    @State private var currentStep: TutorialStep = .summary

    enum TutorialStep: Int, CaseIterable, TutorialStepProtocol {
        case summary = 0
        case trends = 1
        case recommend = 2
    }

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: currentStep.progress)
                .progressViewStyle(.linear)
                .tint(SupportTheme.Area.insights.palette.ink)
                .padding(.horizontal, SupportTheme.Spacing.m)
                .padding(.top, SupportTheme.Spacing.xl)

            GeometryReader { geometry in
                ScrollView {
                    Group {
                        switch currentStep {
                        case .summary:
                            InsightsSummaryStep(onNext: advanceStep, onSkip: skipTutorial)
                        case .trends:
                            InsightsTrendsStep(onNext: advanceStep, onSkip: skipTutorial)
                        case .recommend:
                            InsightsRecommendStep(onComplete: completeTutorial)
                        }
                    }
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                    .padding(.top, SupportTheme.Spacing.m)
                    .frame(minHeight: geometry.size.height)
                }
            }
            .id(currentStep)
        }
        .background(SupportTheme.canvas)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.3), value: currentStep)
    }

    private func advanceStep() {
        if let nextStep = TutorialStep(rawValue: currentStep.rawValue + 1) {
            withAnimation(.easeInOut(duration: 0.2)) { currentStep = nextStep }
        }
    }

    private func skipTutorial() { onComplete() }
    private func completeTutorial() { onComplete() }
}

#Preview {
    InsightsTutorialFlow(onComplete: {})
        .environmentObject(DependencyContainer())
}
