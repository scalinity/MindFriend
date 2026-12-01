import Foundation
import Combine

// MARK: - Coping Kit View Model

@MainActor
final class CopingKitsViewModel: ObservableObject {
    // MARK: - Published Properties

    @Published var availableKits: [CopingKit] = []
    @Published var activeProgress: [KitProgress] = []
    @Published private(set) var selectedKit: CopingKit?
    @Published private(set) var currentStepIndex: Int = 0
    @Published var isLoading = false
    /// True while a start, step, complete, discard or pin request is in flight. Every action
    /// ignores taps while it is set, so a double tap sends one request.
    @Published private(set) var isCompleting = false
    @Published private(set) var isHydrating = false
    @Published var error: CopingKitError?
    @Published var showError = false
    @Published private(set) var completionResult: KitCompletionResult?
    @Published private(set) var showCompletion = false
    @Published var showPremiumUpgrade = false

    // MARK: - Private Properties

    private let service: CopingKitServing
    /// Reads the app's live premium entitlement. Set by the screen from `AppState`; fails closed.
    var isPremiumUnlocked: () -> Bool
    /// Id of the kit with a server-side session in this sheet. The server keeps one progress row per
    /// user and kit, so step, complete and discard calls are addressed by kit id.
    private var activeKitId: String?
    private var activeRunID: String?
    /// Bumped on every selection and exit; a response that arrives for an older selection is dropped.
    private var selectionToken = 0

    // MARK: - Computed Properties

    var currentStep: CopingKitStep? {
        guard let kit = selectedKit,
              currentStepIndex >= 0, currentStepIndex < kit.steps.count else {
            return nil
        }
        return kit.steps[currentStepIndex]
    }

    var progressPercentage: Double {
        guard let kit = selectedKit, kit.stepsCount > 0 else { return 0 }
        return min(1, max(0, Double(currentStepIndex) / Double(kit.stepsCount)))
    }

    var isKitComplete: Bool {
        guard let kit = selectedKit, kit.isPlayable else { return false }
        return currentStepIndex >= kit.stepsCount
    }

    var hasActiveSession: Bool {
        guard let id = activeKitId else { return false }
        return id == selectedKit?.id
    }

    // MARK: - Initialization

    init(service: CopingKitServing, isPremiumUnlocked: @escaping () -> Bool = { false }) {
        self.service = service
        self.isPremiumUnlocked = isPremiumUnlocked
    }

    // MARK: - Catalog

    func loadKits() async {
        isLoading = true
        error = nil
        showError = false
        defer { isLoading = false }

        do {
            let catalog = try await service.fetchCatalog()
            availableKits = catalog.kits
            activeProgress = catalog.activeProgressKits.filter { !$0.isExpired }
        } catch {
            report(error)
        }
    }

    // MARK: - Selection

    /// Opens a kit. A kit with saved progress resumes where it was; any session from a previously
    /// opened kit is dropped first, so starting B after swiping A away always uses B.
    func selectKit(_ kit: CopingKit) async {
        if kit.isPremium && !isPremiumUnlocked() {
            showPremiumUpgrade = true
            return
        }

        resetSession()
        selectionToken += 1
        let token = selectionToken
        selectedKit = kit

        if let saved = activeProgress.first(where: { $0.kitId == kit.id && !$0.isExpired }) {
            currentStepIndex = Self.clamp(saved.currentStepIndex, to: kit.stepsCount > 0 ? kit.stepsCount : saved.totalSteps)
            // Older catalogs omit the run ID; opening Start against the upgraded service resumes
            // the existing run and returns its durable identity and saved step.
            if saved.id != saved.kitId {
                activeKitId = kit.id
                activeRunID = saved.id
            }
        }

        guard !kit.isPlayable else { return }

        isHydrating = true
        defer { if token == selectionToken { isHydrating = false } }
        do {
            let steps = try await service.fetchSteps(kitId: kit.id)
            guard token == selectionToken else { return }
            let hydrated = kit.withSteps(steps)
            selectedKit = hydrated
            if let index = availableKits.firstIndex(where: { $0.id == kit.id }) {
                availableKits[index] = hydrated
            }
            if activeKitId == kit.id {
                currentStepIndex = Self.clamp(currentStepIndex, to: hydrated.stepsCount)
            }
        } catch {
            guard token == selectionToken else { return }
            report(error)
        }
    }

    /// Reopens the kit behind a "Continue where you left off" row.
    func resumeKit(_ progress: KitProgress) async {
        if !availableKits.contains(where: { $0.id == progress.kitId }) {
            await loadKits()
        }
        guard let kit = availableKits.first(where: { $0.id == progress.kitId }) else {
            // Never open an empty sheet for a kit that is gone from the catalog.
            error = .notFound
            showError = true
            return
        }
        await selectKit(kit)
    }

    // MARK: - Playing

    func startKit() async {
        guard let kit = selectedKit, kit.isPlayable, !hasActiveSession, !isCompleting else { return }
        let token = selectionToken
        isCompleting = true
        defer { isCompleting = false }

        do {
            let response = try await service.startKit(kitId: kit.id)
            guard token == selectionToken else { return }
            guard response.success, let run = response.progressId else { throw CopingKitError.invalidResponse }
            activeKitId = kit.id
            activeRunID = run
            currentStepIndex = Self.clamp(response.activeProgress?.currentStepIndex ?? 0, to: kit.stepsCount)
        } catch {
            guard token == selectionToken else { return }
            report(error)
        }
    }

    func nextStep(result: [String: String]? = nil) async {
        guard let kit = selectedKit, let run = activeRunID, hasActiveSession, !isCompleting else { return }
        guard currentStepIndex < kit.stepsCount else {
            // Already past the last step (a retry after a failed completion).
            await completeKit()
            return
        }
        let token = selectionToken
        isCompleting = true
        defer { isCompleting = false }

        do {
            let stepResult = try await service.completeStep(
                kitId: kit.id, progressId: run,
                stepIndex: Self.clamp(currentStepIndex, to: kit.stepsCount - 1),
                result: result
            )
            guard token == selectionToken else { return }
            // Always forward, never past the end, whatever index the server reports.
            let next = Self.clamp(max(stepResult.nextStepIndex, currentStepIndex + 1), to: kit.stepsCount)
            currentStepIndex = next
            if stepResult.isComplete || next >= kit.stepsCount {
                currentStepIndex = kit.stepsCount
                await finishKit(kit)
            }
        } catch {
            guard token == selectionToken else { return }
            report(error)
        }
    }

    /// Completes a kit whose steps are all done.
    func completeKit() async {
        guard let kit = selectedKit, hasActiveSession, isKitComplete, !isCompleting else { return }
        let token = selectionToken
        isCompleting = true
        defer { isCompleting = false }
        await finishKit(kit, token: token)
    }

    private func finishKit(_ kit: CopingKit, token: Int? = nil) async {
        let token = token ?? selectionToken
        do {
            guard let run = activeRunID else { return }
            let result = try await service.completeKit(kitId: kit.id, progressId: run)
            guard token == selectionToken else { return }
            completionResult = result
            showCompletion = true
            activeKitId = nil
            activeProgress.removeAll { $0.kitId == kit.id }
            // Refresh in the background of the result screen; failure here must not hide the result.
            if let catalog = try? await service.fetchCatalog() {
                availableKits = catalog.kits.map { fresh in
                    // Keep steps already read for a kit the refreshed catalog lists without them.
                    fresh.isPlayable ? fresh : (availableKits.first { $0.id == fresh.id && $0.isPlayable }.map { fresh.withSteps($0.steps) } ?? fresh)
                }
                activeProgress = catalog.activeProgressKits.filter { !$0.isExpired }
            }
        } catch {
            guard token == selectionToken else { return }
            report(error)
        }
    }

    // MARK: - Leaving

    /// A normal exit (close button or swiping the sheet away). Saved progress stays on the server, so
    /// the kit shows up under "Continue where you left off". Nothing is sent.
    func exitKit() {
        resetSession()
        selectionToken += 1
        selectedKit = nil
    }

    /// An intentional discard: deletes the saved progress on the server. Returns true when it did.
    @discardableResult
    func discardProgress() async -> Bool {
        guard let kit = selectedKit, hasActiveSession, !isCompleting else { return false }
        let token = selectionToken
        isCompleting = true
        defer { isCompleting = false }

        do {
            guard let run = activeRunID else { return false }
            try await service.discardProgress(kitId: kit.id, progressId: run)
            guard token == selectionToken else { return false }
            activeProgress.removeAll { $0.kitId == kit.id }
            exitKit()
            return true
        } catch {
            guard token == selectionToken else { return false }
            // Not discarded: keep the session so what the screen shows is what the server has.
            report(error)
            return false
        }
    }

    /// Closing the result screen.
    func dismissCompletion() {
        exitKit()
    }

    // MARK: - Pin

    /// Saves the pin on the signed-in user's own `user_coping_kits` row, and shows it only once saved.
    func togglePin(_ kit: CopingKit) async {
        guard !isCompleting else { return }
        let current = availableKits.first { $0.id == kit.id } ?? kit
        let pinned = !(current.userState?.pinned ?? false)
        isCompleting = true
        defer { isCompleting = false }

        do {
            try await service.setPinned(kitId: kit.id, pinned: pinned)
            let old = current.userState
            let state = CopingKitUserState(pinned: pinned, lastUsedAt: old?.lastUsedAt,
                                           totalUses: old?.totalUses ?? 0,
                                           hasActiveProgress: old?.hasActiveProgress ?? false)
            if let index = availableKits.firstIndex(where: { $0.id == kit.id }) {
                availableKits[index] = availableKits[index].withUserState(state)
            }
            if selectedKit?.id == kit.id { selectedKit = selectedKit?.withUserState(state) }
        } catch {
            report(error)
        }
    }

    // MARK: - Feedback

    /// Saved independently of completion; throws a truthful error for the caller to show.
    func submitFeedback(kitId: String, helpful: Bool, comment: String?) async throws {
        try await service.submitFeedback(kitId: kitId, helpful: helpful, comment: comment)
    }

    // MARK: - Errors

    func dismissError() {
        showError = false
        error = nil
    }

    // MARK: - Helpers

    private func resetSession() {
        activeRunID = nil
        activeKitId = nil
        currentStepIndex = 0
        completionResult = nil
        showCompletion = false
        isHydrating = false
    }

    private func report(_ thrown: Error) {
        let mapped = CopingKitError.from(thrown)
        if mapped == .premiumRequired {
            showPremiumUpgrade = true
            return
        }
        error = mapped
        showError = true
    }

    /// Keeps a step index inside 0...upperBound, whatever a corrupt row or response says.
    static func clamp(_ index: Int, to upperBound: Int) -> Int {
        min(max(0, index), max(0, upperBound))
    }
}
