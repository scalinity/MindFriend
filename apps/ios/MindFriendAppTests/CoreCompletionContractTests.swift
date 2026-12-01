import XCTest
#if !CORE_COMPLETION_STANDALONE
@testable import MindFriendApp
#endif

final class CoreCompletionContractTests: XCTestCase {
    private func response(_ settings: String = #"{"allow_ai_reference":true,"pinned_to_quick_actions":false}"#) -> Data {
        Data("""
        {"success":true,"data":{"id":"synthetic-plan","version":3,
        "created_at":"2026-10-22T12:00:00Z","updated_at":"2026-10-22T12:01:00Z",
        "payload":{"warningSigns":[{"id":"warning","text":"Synthetic warning"}],
        "coping":[{"id":"coping","type":"exercise","label":"Synthetic exercise","category":"breathing","exercise_id":"exercise","is_favorite":true}],
        "contacts":[{"id":"contact","name":"Synthetic contact","phone":"+12025550123","relationship":"friend","preferred_method":"text","what_to_say":"Synthetic message","notes":"Synthetic notes","is_primary":true}],
        "resources":[{"id":"resource","type":"custom","name":"Synthetic resource","url":"https://example.invalid/resource","notes":"Synthetic description"}],
        "environmentSteps":[],"anchors":[{"id":"anchor","text":"Synthetic anchor"}]},
        "settings":\(settings)},"error":null}
        """.utf8)
    }

    func testHandlerResponsePreservesAllContent() throws {
        let result = try JSONDecoder().decode(SafetyPlanResponse.self, from: response())
        let data = try XCTUnwrap(result.data)
        XCTAssertTrue(result.success)
        XCTAssertEqual(data.version, 3)
        XCTAssertTrue(data.settings.allowAiReference)
        XCTAssertFalse(data.settings.pinnedToQuickActions)
        XCTAssertEqual(data.payload.warningSigns.first?.text, "Synthetic warning")
        XCTAssertEqual(data.payload.warningSigns.first?.order, 0)
        XCTAssertEqual(data.payload.contacts.first?.whatToSay, "Synthetic message")
        XCTAssertEqual(data.payload.contacts.first?.notes, "Synthetic notes")
        XCTAssertEqual(data.payload.contacts.first?.preferredMethod, .text)
        XCTAssertEqual(data.payload.contacts.first?.isPrimary, true)
        XCTAssertEqual(data.payload.coping.first?.exerciseId, "exercise")
        XCTAssertEqual(data.payload.coping.first?.isFavorite, true)
        XCTAssertEqual(data.payload.resources.first?.website, "https://example.invalid/resource")
        XCTAssertEqual(data.payload.resources.first?.description, "Synthetic description")
        XCTAssertEqual(data.payload.anchors.first?.text, "Synthetic anchor")
        let roundTrip = try JSONDecoder().decode(SafetyPlanPayload.self, from: JSONEncoder().encode(data.payload))
        XCTAssertEqual(roundTrip, data.payload)
    }

    func testLegacyCacheAndSnakeCaseSettings() throws {
        let legacy = Data(#"{"allowAiReference":true,"pinnedToQuickActions":true}"#.utf8)
        let settings = try JSONDecoder().decode(SafetyPlanSettings.self, from: legacy)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        XCTAssertEqual(encoded["allow_ai_reference"] as? Bool, true)
        XCTAssertEqual(encoded["pinned_to_quick_actions"] as? Bool, true)
        XCTAssertNil(encoded["allowAiReference"])
        let original = SafetyPlanCachePayload(payload: .empty, settings: settings)
        let cached = try JSONDecoder().decode(SafetyPlanCachePayload.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(cached.payload, original.payload)
        XCTAssertEqual(cached.settings, settings)
    }

    func testStructuredAndLegacyErrorsAndNoPlan() throws {
        for error in [#"{"code":"CONFLICT","message":"A plan already exists"}"#, #""A plan already exists""#] {
            let result = try JSONDecoder().decode(SafetyPlanResponse.self, from: Data("{\"success\":false,\"error\":\(error)}".utf8))
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.error, "A plan already exists")
            XCTAssertNil(result.data)
        }
        let empty = try JSONDecoder().decode(SafetyPlanResponse.self, from: Data(#"{"success":true,"data":null,"error":null}"#.utf8))
        XCTAssertTrue(empty.success)
        XCTAssertNil(empty.data)
    }

    func testSafetyRequestsExcludeMetadataAndLocalSettings() throws {
        let payload = try XCTUnwrap(JSONDecoder().decode(SafetyPlanResponse.self, from: response()).data?.payload)
        let request = SafetyPlanRequest(operation: "update", payload: .init(payload), settings: nil)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        let content = try XCTUnwrap(json["payload"] as? [String: Any])
        XCTAssertEqual(Set(content.keys), Set(["warningSigns", "coping", "contacts", "resources", "environmentSteps", "anchors"]))
        XCTAssertNil(json["settings"], "Content saves must omit the separately managed preference")
        for preference in [false, true] {
            let settingsOnly = SafetyPlanRequest(operation: "update", payload: nil, settings: .init(allow_ai_reference: preference))
            let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settingsOnly)) as? [String: Any])
            XCTAssertNil(encoded["payload"])
            let settings = try XCTUnwrap(encoded["settings"] as? [String: Any])
            XCTAssertEqual(settings.count, 1)
            XCTAssertEqual(settings["allow_ai_reference"] as? Bool, preference)
        }
        for operation in ["get", "delete"] {
            let encoded = try JSONEncoder().encode(SafetyPlanRequest(operation: operation, payload: nil, settings: nil))
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            XCTAssertEqual(request["operation"] as? String, operation)
            XCTAssertNil(request["payload"])
            XCTAssertNil(request["settings"])
        }
    }

    func testMalformedContentFailsWithoutReplacingItWithEmptyPlan() {
        let malformed = Data(#"{"success":true,"data":{"version":1,"settings":{},"payload":{"warningSigns":[],"coping":[],"contacts":[],"resources":[],"anchors":[]}}}"#.utf8)
        do {
            _ = try JSONDecoder().decode(SafetyPlanResponse.self, from: malformed)
            XCTFail("Malformed safety-plan content must fail decoding")
        } catch {
            // A decoding failure preserves the existing plan instead of replacing it.
        }
    }

    func testPersistedCertificateAndRPCResultDecode() throws {
        let fixture = Data(#"{"id":"33333333-3333-4333-8333-333333333333","user_id":"11111111-1111-4111-8111-111111111111","program_id":"44444444-4444-4444-8444-444444444444","enrollment_id":"55555555-5555-4555-8555-555555555555","certificate_number":"MF-2026-000001","completion_stats":{"days_completed":2,"streak_best":2,"skips_used":0,"program_title":"Synthetic program"},"issued_at":"2026-10-22T12:00:00Z","shared_to_circle":false,"shared_externally":false}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let certificate = try decoder.decode(DBProgramCertificate.self, from: fixture).toCertificate()
        XCTAssertEqual(certificate.certificateNumber, "MF-2026-000001")
        XCTAssertEqual(certificate.completionStats.daysCompleted, 2)
        let result = try decoder.decode(CompleteProgramDayResult.self, from: Data(#"{"day_completed":2,"program_complete":true,"next_day":null,"streak":2,"certificate_number":"MF-2026-000001"}"#.utf8))
        XCTAssertTrue(result.programComplete)
        XCTAssertNil(result.nextDay)
        XCTAssertEqual(result.certificateNumber, certificate.certificateNumber)
    }

    @MainActor
    private func recoveryExercise() -> Exercise {
        Exercise(id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", type: .breathing,
                 title: "Synthetic exercise", description: "Synthetic fixture", durationSeconds: 60,
                 contentKind: .text, contentText: nil, audioUrl: nil, instructions: nil,
                 evidenceBasis: nil, therapistReviewed: nil, reviewDate: nil, methodologyNote: nil)
    }

    @MainActor
    func testLostCompletionResponseRetriesTheSameSessionAndRating() async throws {
        let service = CompletionRetryService()
        service.loseCompletionResponse = true
        let player = LibraryExercisePlayerViewModel(exercise: recoveryExercise(), dataService: service)
        await player.startSession()
        player.rating = 4
        let originalId = try XCTUnwrap(player.session?.id)
        do {
            _ = try await player.submitCompletion()
            XCTFail("Lost completion response must remain a visible failure")
        } catch {}
        XCTAssertNotNil(player.completionError)
        XCTAssertFalse(player.isSubmittingCompletion)
        XCTAssertEqual(player.session?.id, originalId)
        XCTAssertEqual(player.rating, 4)
        XCTAssertEqual(service.completedIds.count, 1)
        XCTAssertEqual(service.totalXP, 0)
        await player.startSession()
        XCTAssertEqual(service.createdIds.count, 1, "View/task reappearance must retain recovery state")
        let confirmed = try await player.submitCompletion()
        XCTAssertEqual(confirmed, originalId)
        XCTAssertNil(player.completionError)
        XCTAssertEqual(service.completionAttempts, [originalId, originalId])
        XCTAssertEqual(service.ratings, [4, 4])
        XCTAssertEqual(service.completedIds.count, 1)
        XCTAssertEqual(service.totalXP, 30)
        _ = try await player.submitCompletion()
        XCTAssertEqual(service.rewardAttempts.count, 1, "Confirmed UI resubmission must not replay side effects")
    }

    @MainActor
    func testLostXPResponseRequiresConfirmationAndRetriesTheSameUUID() async throws {
        let service = CompletionRetryService()
        service.loseXPResponse = true
        let player = LibraryExercisePlayerViewModel(exercise: recoveryExercise(), dataService: service)
        await player.startSession()
        let originalId = try XCTUnwrap(player.session?.id)
        var confirmed: String?
        do {
            confirmed = try await player.submitCompletion()
            XCTFail("Lost XP response must not confirm program practice")
        } catch {}
        XCTAssertNil(confirmed)
        XCTAssertNotNil(player.completionError)
        XCTAssertEqual(service.completedIds.count, 1)
        XCTAssertEqual(service.totalXP, 30, "The mock server committed before the response was lost")
        await player.startSession()
        confirmed = try await player.submitCompletion()
        XCTAssertEqual(confirmed, originalId)
        XCTAssertEqual(service.createdIds.count, 1)
        XCTAssertEqual(service.completionAttempts, [originalId, originalId])
        XCTAssertEqual(service.rewardAttempts, [originalId, originalId])
        XCTAssertEqual(service.completedIds.count, 1)
        XCTAssertEqual(service.totalXP, 30)
    }

    @MainActor
    func testConcurrentStartIsGuardedButAnIntentionalNewPlayerStartsANewSession() async throws {
        let service = CompletionRetryService()
        let player = LibraryExercisePlayerViewModel(exercise: recoveryExercise(), dataService: service)
        async let first: Void = player.startSession()
        async let second: Void = player.startSession()
        _ = await (first, second)
        XCTAssertEqual(service.createdIds.count, 1)
        _ = try await player.submitCompletion()
        let nextPlayer = LibraryExercisePlayerViewModel(exercise: recoveryExercise(), dataService: service)
        await nextPlayer.startSession()
        XCTAssertEqual(service.createdIds.count, 2)
        XCTAssertNotEqual(player.session?.id, nextPlayer.session?.id)
    }

}


@MainActor
private final class CompletionRetryService: LibraryExerciseSessionService {
    var loseCompletionResponse = false
    var loseXPResponse = false
    var createdIds: [String] = []
    var completionAttempts: [String] = []
    var rewardAttempts: [String] = []
    var ratings: [Int?] = []
    var completedIds: Set<String> = []
    var rewardedIds: Set<String> = []
    var totalXP: Int { rewardedIds.count * 30 }

    func startExerciseSession(exerciseId: String) async throws -> String {
        let id = UUID().uuidString
        createdIds.append(id)
        await Task.yield()
        return id
    }

    func completeExerciseSession(sessionId: String, rating: Int?, note: String?) async throws {
        completionAttempts.append(sessionId)
        ratings.append(rating)
        completedIds.insert(sessionId)
        if loseCompletionResponse {
            loseCompletionResponse = false
            throw URLError(.networkConnectionLost)
        }
    }

    func awardXP(activity: XPActivity, exerciseSessionId: String?) async throws -> XPAward {
        let id = try XCTUnwrap(exerciseSessionId)
        XCTAssertTrue(completedIds.contains(id))
        rewardAttempts.append(id)
        let inserted = rewardedIds.insert(id).inserted
        if loseXPResponse {
            loseXPResponse = false
            throw URLError(.networkConnectionLost)
        }
        return XPAward(amount: inserted ? 30 : 0, newTotal: totalXP, newLevel: 1,
                       newTitle: "Synthetic beginner", leveledUp: false)
    }
}

// MARK: - Coping Kits

@MainActor
final class CopingKitsContractTests: XCTestCase {
    private func step(_ prompt: String) -> CopingKitStep {
        CopingKitStep(type: .grounding, exerciseType: nil, prompt: prompt, durationSeconds: nil,
                      durationCycles: nil, breathingPattern: nil, instructions: nil)
    }

    private func kit(_ id: String, steps: Int = 2, premium: Bool = false, reported: Int? = nil) -> CopingKit {
        CopingKit(id: id, title: "Kit \(id)", description: "d", contextTag: .anxiety,
                  steps: (0..<steps).map { step("\(id)-step-\($0)") }, reportedStepsCount: reported,
                  estimatedMinutes: 3, isPremium: premium, userState: nil)
    }

    private func progress(_ kitId: String, index: Int, total: Int = 2) -> KitProgress {
        KitProgress(id: "run-\(kitId)", kitId: kitId, kitTitle: "Kit \(kitId)", currentStepIndex: index,
                    totalSteps: total, minutesRemaining: 2, expiresAt: Date().addingTimeInterval(3600))
    }

    private func model(_ service: FakeCopingKitService, premium: Bool = true) -> CopingKitsViewModel {
        CopingKitsViewModel(service: service, isPremiumUnlocked: { premium })
    }

    // MARK: DTOs

    func testDeployedCatalogWithStepsCountAndFractionalTimestampsDecodes() throws {
        let json = Data("""
        {"kits":[{"id":"k1","title":"Grounding","description":"d","context_tag":"anxiety",
          "steps_count":3,"estimated_minutes":4,"is_premium":false,
          "user_state":{"pinned":true,"last_used_at":"2026-12-01T10:15:30.123456+00:00","total_uses":2,"has_active_progress":true}}],
         "active_progress_kits":[{"kit_id":"k1","kit_title":"Grounding","current_step_index":1,"total_steps":3,
          "minutes_remaining":4,"expires_at":"2026-12-02 10:15:30.5+00"}]}
        """.utf8)
        let response = try CopingKitTimestamp.decoder.decode(GetCopingKitsResponse.self, from: json)
        let kit = try XCTUnwrap(response.kits.first)
        XCTAssertEqual(kit.stepsCount, 3)
        XCTAssertFalse(kit.isPlayable, "steps are hydrated separately")
        XCTAssertEqual(kit.userState?.pinned, true)
        XCTAssertEqual(try XCTUnwrap(kit.userState?.lastUsedAt).timeIntervalSince1970, 1_796_120_130.123, accuracy: 0.001)
        let saved = try XCTUnwrap(response.activeProgressKits.first)
        XCTAssertEqual(saved.id, "k1", "the server sends no progress id; the kit id stands in")
        XCTAssertEqual(saved.expiresAt.timeIntervalSince1970, 1_796_206_530.5, accuracy: 0.001)
    }

    func testTimestampFormatsFromPostgresAndEdgeFunctions() {
        let expected = 1_796_120_130.0
        for raw in ["2026-12-01T10:15:30Z", "2026-12-01T10:15:30.000Z", "2026-12-01T10:15:30+00:00",
                    "2026-12-01 10:15:30+00", "2026-12-01T05:15:30-05:00", "2026-12-01T10:15:30.000000+0000"] {
            XCTAssertEqual(CopingKitTimestamp.parse(raw)?.timeIntervalSince1970 ?? 0, expected, accuracy: 0.001, raw)
        }
        XCTAssertNil(CopingKitTimestamp.parse("yesterday"))
        XCTAssertNil(CopingKitTimestamp.parse("2026-12-01"))
    }

    func testStepRowsAndFallbackStepsDecode() throws {
        let json = Data(#"[{"id":"k1","steps":[{"type":"breathing","breathing_pattern":"box","duration_cycles":2,"instructions":"Breathe"},{"type":"grounding","prompt":"5 things"}]}]"#.utf8)
        let rows = try JSONDecoder().decode([CopingKitStepsRow].self, from: json)
        XCTAssertEqual(rows[0].steps.count, 2)
        XCTAssertEqual(rows[0].steps[0].breathingPattern, .boxBreathing)
        XCTAssertEqual(rows[0].steps[0].prompt, "Breathe")
    }

    func testWriteRowsUseSnakeCaseColumnsAndNoXP() throws {
        let pin = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CopingKitPinRequest(kitId: "k", pinned: true))) as? [String: Any]
        XCTAssertEqual(Set(pin?.keys ?? [:].keys), ["p_kit_id", "p_pinned"])
        let row = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            CopingKitFeedbackRow(userId: "u", kitId: "k", helpful: false, comment: "Saved"))) as? [String: Any]
        XCTAssertEqual(Set(row?.keys ?? [:].keys), ["user_id", "kit_id", "helpful", "comment"])
        XCTAssertEqual(row?["helpful"] as? Bool, false)
    }

    func testCompletionResultNeverInventsXPOrStreak() throws {
        let result = try JSONDecoder().decode(KitCompletionResult.self, from: Data(#"{}"#.utf8))
        XCTAssertNil(result.xpAwarded)
        XCTAssertNil(result.streakIncremented)
    }

    // MARK: Transitions

    func testSelectingAThenStartingBUsesB() async {
        let service = FakeCopingKitService(kits: [kit("A"), kit("B")])
        let vm = model(service)
        await vm.loadKits()
        await vm.selectKit(vm.availableKits[0])
        vm.exitKit()                       // the sheet was swiped away
        await vm.selectKit(vm.availableKits[1])
        await vm.startKit()
        await vm.nextStep()
        XCTAssertEqual(service.calls, ["fetchCatalog", "start:B", "step:B:0"])
        XCTAssertEqual(vm.selectedKit?.id, "B")
    }

    func testStartingBWithoutExitingAStillDropsAsSession() async {
        let service = FakeCopingKitService(kits: [kit("A"), kit("B")])
        let vm = model(service)
        await vm.loadKits()
        await vm.selectKit(vm.availableKits[0])
        await vm.startKit()
        await vm.selectKit(vm.availableKits[1])
        XCTAssertFalse(vm.hasActiveSession)
        await vm.startKit()
        XCTAssertEqual(service.calls.last, "start:B")
    }

    func testNormalExitKeepsServerProgressAndResumes() async {
        let service = FakeCopingKitService(kits: [kit("A", steps: 3)])
        let vm = model(service)
        await vm.loadKits()
        await vm.selectKit(vm.availableKits[0])
        await vm.startKit()
        await vm.nextStep()
        vm.exitKit()
        XCTAssertFalse(service.calls.contains { $0.hasPrefix("discard") }, "exit must not delete progress")
        service.saved = [progress("A", index: 1, total: 3)]
        await vm.loadKits()
        await vm.resumeKit(vm.activeProgress[0])
        XCTAssertEqual(vm.currentStepIndex, 1)
        XCTAssertTrue(vm.hasActiveSession)
        await vm.nextStep()
        XCTAssertEqual(service.calls.last, "step:A:1")
    }

    func testIntentionalDiscardIsDistinctAndFailureKeepsTheSession() async {
        let service = FakeCopingKitService(kits: [kit("A")])
        service.saved = [progress("A", index: 1)]
        let vm = model(service)
        await vm.loadKits()
        await vm.selectKit(vm.availableKits[0])
        service.failNext = URLError(.notConnectedToInternet)
        let failed = await vm.discardProgress()
        XCTAssertFalse(failed)
        XCTAssertTrue(vm.hasActiveSession)
        XCTAssertEqual(vm.error, .offline)
        let ok = await vm.discardProgress()
        XCTAssertTrue(ok)
        XCTAssertNil(vm.selectedKit)
        XCTAssertTrue(vm.activeProgress.isEmpty)
        XCTAssertEqual(service.calls.filter { $0 == "discard:A" }.count, 2)
    }

    func testDoubleStartAndDoubleStepSendOneRequest() async {
        let service = FakeCopingKitService(kits: [kit("A", steps: 3)])
        let vm = model(service)
        await vm.loadKits()
        await vm.selectKit(vm.availableKits[0])
        async let first: Void = vm.startKit()
        async let second: Void = vm.startKit()
        _ = await (first, second)
        XCTAssertEqual(service.calls.filter { $0 == "start:A" }.count, 1)
        async let third: Void = vm.nextStep()
        async let fourth: Void = vm.nextStep()
        _ = await (third, fourth)
        XCTAssertEqual(service.calls.filter { $0.hasPrefix("step:A") }.count, 1)
        XCTAssertEqual(vm.currentStepIndex, 1)
    }

    func testCorruptIndicesAreClamped() async {
        let service = FakeCopingKitService(kits: [kit("A", steps: 2)])
        service.saved = [progress("A", index: 99)]
        let vm = model(service)
        await vm.loadKits()
        await vm.resumeKit(vm.activeProgress[0])
        XCTAssertEqual(vm.currentStepIndex, 2)
        XCTAssertTrue(vm.isKitComplete)
        XCTAssertLessThanOrEqual(vm.progressPercentage, 1)
        XCTAssertEqual(KitProgress(id: "x", kitId: "x", kitTitle: "x", currentStepIndex: -4, totalSteps: 2,
                                   minutesRemaining: 1, expiresAt: .distantFuture).progressPercentage, 0)

        // A server reporting a wild next index cannot move the player backward or past the end.
        let service2 = FakeCopingKitService(kits: [kit("B", steps: 3)])
        service2.stepResponse = StepCompleteResult(success: true, nextStepIndex: -7, isComplete: false)
        let vm2 = model(service2)
        await vm2.loadKits()
        await vm2.selectKit(vm2.availableKits[0])
        await vm2.startKit()
        await vm2.nextStep()
        XCTAssertEqual(vm2.currentStepIndex, 1)
        service2.stepResponse = StepCompleteResult(success: true, nextStepIndex: 500, isComplete: false)
        await vm2.nextStep()
        XCTAssertTrue(vm2.showCompletion)
    }

    func testCompletionShowsOnlyServerConfirmedResultAndFailureRetriesAsComplete() async {
        let service = FakeCopingKitService(kits: [kit("A", steps: 1)])
        service.completeResponses = [.failure(URLError(.timedOut)), .success(KitCompletionResult(xpAwarded: nil, levelUp: nil, streakIncremented: nil))]
        let vm = model(service)
        await vm.loadKits()
        await vm.selectKit(vm.availableKits[0])
        await vm.startKit()
        await vm.nextStep()
        XCTAssertFalse(vm.showCompletion)
        XCTAssertTrue(vm.isKitComplete)
        XCTAssertEqual(vm.error, .offline)
        await vm.completeKit()
        XCTAssertTrue(vm.showCompletion)
        XCTAssertNil(vm.completionResult?.xpAwarded)
        XCTAssertEqual(service.calls.filter { $0.hasPrefix("step:") }.count, 1, "retry must not replay the step")
        XCTAssertEqual(service.calls.filter { $0 == "complete:A" }.count, 2)
    }

    func testFeedbackIsSavedIndependentlyAndErrorsAreReported() async throws {
        let service = FakeCopingKitService(kits: [kit("A")])
        let vm = model(service)
        try await vm.submitFeedback(kitId: "A", helpful: true, comment: "ok")
        XCTAssertEqual(service.calls, ["feedback:A:true"], "feedback never calls complete")
        service.failNext = CopingKitError.unauthorized
        do {
            try await vm.submitFeedback(kitId: "A", helpful: false, comment: nil)
            XCTFail("expected the failure to reach the caller")
        } catch {
            XCTAssertEqual(CopingKitError.from(error), .unauthorized)
        }
    }

    func testPinPersistsThroughTheServiceAndShowsOnlyOnSuccess() async {
        let service = FakeCopingKitService(kits: [kit("A")])
        let vm = model(service)
        await vm.loadKits()
        let a = vm.availableKits[0]
        service.failNext = URLError(.notConnectedToInternet)
        await vm.togglePin(a)
        XCTAssertNil(vm.availableKits[0].userState, "a failed save must not show as pinned")
        XCTAssertEqual(vm.error, .offline)
        vm.dismissError()
        await vm.togglePin(a)
        XCTAssertEqual(vm.availableKits[0].userState?.pinned, true)
        await vm.togglePin(vm.availableKits[0])
        XCTAssertEqual(vm.availableKits[0].userState?.pinned, false)
        XCTAssertEqual(service.calls.filter { $0.hasPrefix("pin:") }, ["pin:A:true", "pin:A:true", "pin:A:false"])
    }

    func testPremiumKitUsesTheLiveEntitlementAndOpensThePaywall() async {
        let service = FakeCopingKitService(kits: [kit("P", premium: true)])
        var premium = false
        let vm = CopingKitsViewModel(service: service, isPremiumUnlocked: { premium })
        await vm.loadKits()
        await vm.selectKit(vm.availableKits[0])
        XCTAssertTrue(vm.showPremiumUpgrade)
        XCTAssertNil(vm.selectedKit)
        vm.showPremiumUpgrade = false
        premium = true
        await vm.selectKit(vm.availableKits[0])
        XCTAssertEqual(vm.selectedKit?.id, "P")
        XCTAssertFalse(vm.showPremiumUpgrade)
    }

    func testServerPremiumRejectionOpensThePaywallNotAnErrorBanner() async {
        let service = FakeCopingKitService(kits: [kit("A")])
        let vm = model(service)
        await vm.loadKits()
        await vm.selectKit(vm.availableKits[0])
        service.failNext = CopingKitError.premiumRequired
        await vm.startKit()
        XCTAssertTrue(vm.showPremiumUpgrade)
        XCTAssertFalse(vm.showError)
    }

    func testStepsAreHydratedForTheSelectedKitOnly() async {
        let service = FakeCopingKitService(kits: [kit("A", steps: 0, reported: 2), kit("B", steps: 0, reported: 2)])
        service.stepsByKit = ["A": [step("a1"), step("a2")], "B": [step("b1"), step("b2")]]
        let vm = model(service)
        await vm.loadKits()
        XCTAssertFalse(vm.availableKits[0].isPlayable)
        await vm.selectKit(vm.availableKits[0])
        XCTAssertEqual(vm.selectedKit?.steps.map(\.prompt), ["a1", "a2"])
        XCTAssertTrue(vm.availableKits[0].isPlayable)
        XCTAssertFalse(vm.availableKits[1].isPlayable)
        XCTAssertEqual(service.calls.filter { $0.hasPrefix("steps:") }, ["steps:A"])
    }

    func testFailedHydrationIsReportedAndKitStaysUnplayable() async {
        let service = FakeCopingKitService(kits: [kit("A", steps: 0, reported: 2)])
        let vm = model(service)
        await vm.loadKits()
        service.failNext = CopingKitError.offline
        await vm.selectKit(vm.availableKits[0])
        XCTAssertEqual(vm.error, .offline)
        await vm.startKit()
        XCTAssertFalse(service.calls.contains("start:A"))
    }

    func testMissingKitForSavedProgressShowsNotFoundNotAnEmptySheet() async {
        let service = FakeCopingKitService(kits: [kit("A")])
        service.saved = [progress("gone", index: 0)]
        let vm = model(service)
        await vm.loadKits()
        await vm.resumeKit(vm.activeProgress[0])
        XCTAssertNil(vm.selectedKit)
        XCTAssertEqual(vm.error, .notFound)
    }
}

@MainActor
private final class FakeCopingKitService: CopingKitServing {
    var kits: [CopingKit]
    var saved: [KitProgress] = []
    var stepsByKit: [String: [CopingKitStep]] = [:]
    var stepResponse: StepCompleteResult?
    var completeResponses: [Result<KitCompletionResult, Error>] = []
    var failNext: Error?
    private(set) var calls: [String] = []

    init(kits: [CopingKit]) { self.kits = kits }

    private func failIfNeeded() throws {
        if let error = failNext { failNext = nil; throw error }
    }

    func fetchCatalog() async throws -> GetCopingKitsResponse {
        calls.append("fetchCatalog")
        try failIfNeeded()
        return GetCopingKitsResponse(kits: kits, activeProgressKits: saved)
    }

    func fetchSteps(kitId: String) async throws -> [CopingKitStep] {
        calls.append("steps:\(kitId)")
        await Task.yield()
        try failIfNeeded()
        return stepsByKit[kitId] ?? []
    }

    func startKit(kitId: String) async throws -> TrackSuccessResponse {
        calls.append("start:\(kitId)")
        await Task.yield()
        try failIfNeeded()
        return TrackSuccessResponse(success: true, progressId: "run-\(kitId)", activeProgress: nil)
    }

    func completeStep(kitId: String, progressId: String, stepIndex: Int, result: [String: String]?) async throws -> StepCompleteResult {
        XCTAssertEqual(progressId, "run-\(kitId)")
        calls.append("step:\(kitId):\(stepIndex)")
        await Task.yield()
        try failIfNeeded()
        if let stepResponse { return stepResponse }
        let count = kits.first { $0.id == kitId }?.stepsCount ?? 0
        return StepCompleteResult(success: true, nextStepIndex: stepIndex + 1, isComplete: stepIndex + 1 >= count)
    }

    func completeKit(kitId: String, progressId: String) async throws -> KitCompletionResult {
        XCTAssertEqual(progressId, "run-\(kitId)")
        calls.append("complete:\(kitId)")
        try failIfNeeded()
        if !completeResponses.isEmpty { return try completeResponses.removeFirst().get() }
        return KitCompletionResult(xpAwarded: 10, levelUp: nil, streakIncremented: nil)
    }

    func discardProgress(kitId: String, progressId: String) async throws {
        XCTAssertEqual(progressId, "run-\(kitId)")
        calls.append("discard:\(kitId)")
        try failIfNeeded()
    }

    func setPinned(kitId: String, pinned: Bool) async throws {
        calls.append("pin:\(kitId):\(pinned)")
        try failIfNeeded()
    }

    func submitFeedback(kitId: String, helpful: Bool, comment: String?) async throws {
        try failIfNeeded()
        calls.append("feedback:\(kitId):\(helpful)")
    }
}
