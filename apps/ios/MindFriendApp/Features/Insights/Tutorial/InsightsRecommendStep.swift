//
//  InsightsRecommendStep.swift
//  MindFriendApp
//
//  Tutorial Step 3: AI recommendations
//

import SwiftUI

/// Step 3: Show AI-powered recommendations
struct InsightsRecommendStep: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onComplete: () -> Void

    @State private var showRecommendations = false

    var body: some View {
        TutorialStepView(
            icon: "sparkles",
            iconColor: SupportTheme.Area.insights.palette.ink,
            headline: "AI Recommendations",
            subheadline: "Get personalized suggestions based on your patterns and progress.",
            primaryLabel: "View Your Insights",
            primaryAction: onComplete
        ) {
            VStack(spacing: SupportTheme.Spacing.xs) {
                Text("Example suggestions")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Array(recommendations.enumerated()), id: \.element.title) { index, rec in
                    HStack(alignment: .top, spacing: SupportTheme.Spacing.s) {
                        Image(systemName: rec.icon)
                            .font(.title3)
                            .foregroundStyle(rec.color)
                            .frame(minWidth: 28)

                        VStack(alignment: .leading, spacing: SupportTheme.Spacing.xxs) {
                            Text(LocalizedStringKey(rec.title))
                                .font(.subheadline.weight(.medium))
                            Text(LocalizedStringKey(rec.description))
                                .font(.caption)
                                .foregroundStyle(SupportTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer()
                    }
                    .padding(SupportTheme.Spacing.s)
                    .background(rec.color.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: SupportTheme.controlRadius))
                    .opacity(showRecommendations ? 1 : 0)
                    .offset(y: reduceMotion ? 0 : (showRecommendations ? 0 : 15))
                    .animation(reduceMotion ? .easeInOut(duration: 0.2) :
                        .easeOut(duration: 0.4).delay(0.3 + Double(index) * 0.15),
                        value: showRecommendations
                    )
                }


            }
            .padding(.horizontal, SupportTheme.Spacing.m)
            .onAppear { showRecommendations = true }
        }
    }

    private var recommendations: [(icon: String, color: Color, title: String, description: String)] {
        [
            ("moon.stars", SupportTheme.Area.sleep.palette.ink, "Wind down", "Try an evening breathing exercise."),
            ("figure.walk", SupportTheme.Area.exercises.palette.ink, "Movement", "Make time for a short walk."),
            ("person.2", SupportTheme.Area.people.palette.ink, "Connection", "Check in with someone in your circle.")
        ]
    }
}

#Preview {
    InsightsRecommendStep(onComplete: {})
}
