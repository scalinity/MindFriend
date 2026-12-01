import SwiftUI

struct CopingKitsView: View {
    @StateObject private var viewModel: CopingKitsViewModel
    @EnvironmentObject private var appState: AppState

    init(viewModel: @autoclosure @escaping () -> CopingKitsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SupportTheme.Spacing.m) {
            if viewModel.showError {
                SupportUnavailableState(title: "Kits unavailable", message: viewModel.error?.localizedDescription ?? "Please try again.", actionTitle: "Try again") {
                    viewModel.dismissError()
                    Task { await viewModel.loadKits() }
                }
            }
            // Loading state
            if viewModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, SupportTheme.Spacing.m)
            } else {
                // Active progress section
                if !viewModel.activeProgress.isEmpty {
                    activeProgressSection
                }

                if viewModel.availableKits.isEmpty && !viewModel.showError {
                    SupportUnavailableState(title: "No kits yet", message: "There are no coping kits to show right now. Check back soon.")
                } else {
                    catalog
                }
            }
        }
        .toolbar {
            Button {
                Task { await viewModel.loadKits() }
            } label: {
                Label("Refresh coping kits", systemImage: "arrow.clockwise")
            }
            .disabled(viewModel.isLoading)
        }
        .sheet(item: Binding(
            get: { viewModel.selectedKit },
            set: { if $0 == nil { viewModel.exitKit() } }
        ), onDismiss: {
            // Swiping the sheet away is a normal exit: saved progress stays, so refresh "Continue".
            Task { await viewModel.loadKits() }
        }) { kit in
            CopingKitDetailView(viewModel: viewModel, initialKit: kit)
        }
        .sheet(isPresented: $viewModel.showPremiumUpgrade) {
            // The app's real paywall; entitlement comes from the same account state as the rest of the app.
            PaywallView()
        }
        .task {
            viewModel.isPremiumUnlocked = { [appState] in appState.entitlements.tier == .premium }
            await viewModel.loadKits()
        }
    }

    // MARK: - Active Progress Section

    private var activeProgressSection: some View {
        VStack(alignment: .leading, spacing: SupportTheme.Spacing.xs) {
            Text("Continue where you left off")
                .font(.subheadline)
                .foregroundStyle(SupportTheme.textSecondary)

            ForEach(viewModel.activeProgress) { progress in
                Button {
                    Task { await viewModel.resumeKit(progress) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: SupportTheme.Spacing.xxs) {
                            Text(progress.kitTitle)
                                .font(.subheadline)
                                .fontWeight(.medium)

                            Text("\(progress.stepsRemaining) step\(progress.stepsRemaining == 1 ? "" : "s") remaining")
                                .font(.caption)
                                .foregroundStyle(SupportTheme.textSecondary)
                        }

                        Spacer()

                        Image(systemName: "play.fill")
                            .foregroundStyle(SupportTheme.accent)
                    }
                    .padding(SupportTheme.Spacing.s)
                    .background(SupportTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: SupportTheme.controlRadius))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var catalog: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(viewModel.availableKits) { kit in
                if kit.id != viewModel.availableKits.first?.id { Divider() }
                Button {
                    Task { await viewModel.selectKit(kit) }
                } label: {
                    HStack(spacing: SupportTheme.Spacing.s) {
                        SupportAreaIconTile(icon: kit.contextIcon, area: .copingKits)
                        VStack(alignment: .leading, spacing: SupportTheme.Spacing.xxs) {
                            Text(kit.title).font(.headline).foregroundStyle(SupportTheme.textPrimary)
                            Text(kit.formattedDuration).font(.subheadline).foregroundStyle(SupportTheme.textSecondary)
                        }
                        Spacer(minLength: SupportTheme.Spacing.xs)
                        if kit.isPremium {
                            Image(systemName: "star.fill")
                                .foregroundStyle(SupportTheme.Celebration.gold)
                                .accessibilityLabel("Premium")
                        }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(SupportTheme.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, SupportTheme.Spacing.m)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, SupportTheme.Spacing.m)
        .background(SupportTheme.surface, in: RoundedRectangle(cornerRadius: SupportTheme.cardRadius))
    }
}
