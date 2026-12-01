import SwiftUI

struct InsightsSummaryStep: View {
    let onNext: () -> Void
    let onSkip: () -> Void

    var body: some View {
        TutorialStepView(
            icon: "chart.bar.fill",
            iconColor: SupportTheme.Area.insights.palette.ink,
            headline: String(localized: "Your Weekly Summary"),
            subheadline: String(localized: "See how your check-ins, practices and quests fit together over the week."),
            primaryAction: onNext,
            skipAction: onSkip
        ) {
            VStack(alignment: .leading, spacing: 0) {
                summaryRow("Mood patterns", icon: "face.smiling", area: .insights)
                Divider()
                summaryRow("Practices", icon: "wind", area: .exercises)
                Divider()
                summaryRow("Quests", icon: "leaf", area: .quests)
            }
            .padding(.horizontal, SupportTheme.Spacing.m)
            .background(SupportTheme.surface, in: RoundedRectangle(cornerRadius: SupportTheme.cardRadius))
        }
    }

    private func summaryRow(_ title: LocalizedStringKey, icon: String, area: SupportTheme.Area) -> some View {
        HStack(spacing: SupportTheme.Spacing.s) {
            SupportAreaIconTile(icon: icon, area: area)
            Text(title).font(.headline)
        }
        .padding(.vertical, SupportTheme.Spacing.s)
    }
}
