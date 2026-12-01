import Foundation
import Functions
import Supabase

// MARK: - Coping Kit Service Contract

/// What the Coping Kits screens need from the server. The view model depends on this, not on
/// Supabase, so its transitions are testable without a network.
@MainActor
protocol CopingKitServing: AnyObject {
    func fetchCatalog() async throws -> GetCopingKitsResponse
    /// Reads one kit's steps (the deployed catalog lists kits without them).
    func fetchSteps(kitId: String) async throws -> [CopingKitStep]
    func startKit(kitId: String) async throws -> TrackSuccessResponse
    func completeStep(kitId: String, progressId: String, stepIndex: Int, result: [String: String]?) async throws -> StepCompleteResult
    func completeKit(kitId: String, progressId: String) async throws -> KitCompletionResult
    /// Discards the saved progress for a kit.
    func discardProgress(kitId: String, progressId: String) async throws
    func setPinned(kitId: String, pinned: Bool) async throws
    func submitFeedback(kitId: String, helpful: Bool, comment: String?) async throws
}

// MARK: - Coping Kit Service

@MainActor
final class CopingKitService: CopingKitServing {
    private let supabase: SupabaseClient

    init(supabase: SupabaseClient) {
        self.supabase = supabase
    }

    // MARK: Catalog

    func fetchCatalog() async throws -> GetCopingKitsResponse {
        do {
            let emptyParams: [String: String] = [:]
            return try await supabase.functions.invoke(
                "get-coping-kits",
                options: FunctionInvokeOptions(body: emptyParams),
                decoder: CopingKitTimestamp.decoder
            )
        } catch {
            throw CopingKitError.from(error)
        }
    }

    func fetchSteps(kitId: String) async throws -> [CopingKitStep] {
        do {
            let rows: [CopingKitStepsRow] = try await supabase
                .from("coping_kits")
                .select("id, steps")
                .eq("id", value: kitId)
                .limit(1)
                .execute()
                .value
            guard let row = rows.first else { throw CopingKitError.notFound }
            return row.steps
        } catch {
            throw CopingKitError.from(error)
        }
    }

    // MARK: Track (start / step / complete / discard)

    /// The server keeps one progress row per user and kit, so every track call is addressed by kit id.
    func startKit(kitId: String) async throws -> TrackSuccessResponse {
        try await track(TrackCopingKitRequest(kitId: kitId, action: .start, stepIndex: nil, stepResult: nil, feedback: nil),
                            as: TrackSuccessResponse.self)
    }

    func completeStep(kitId: String, progressId: String, stepIndex: Int, result: [String: String]?) async throws -> StepCompleteResult {
        let response = try await track(
            TrackCopingKitRequest(kitId: kitId, action: .stepComplete, stepIndex: stepIndex, stepResult: result, feedback: nil, progressId: progressId),
            as: StepCompleteSuccessResponse.self
        )
        return response.step
    }

    func completeKit(kitId: String, progressId: String) async throws -> KitCompletionResult {
        let response = try await track(
            TrackCopingKitRequest(kitId: kitId, action: .complete, stepIndex: nil, stepResult: nil, feedback: nil, progressId: progressId),
            as: CompleteSuccessResponse.self
        )
        return response.complete
    }

    func discardProgress(kitId: String, progressId: String) async throws {
        _ = try await track(TrackCopingKitRequest(kitId: kitId, action: .cancel, stepIndex: nil, stepResult: nil, feedback: nil, progressId: progressId),
                            as: TrackAckResponse.self)
    }

    // MARK: Pin (user_coping_kits, owner-scoped by RLS)

    func setPinned(kitId: String, pinned: Bool) async throws {
        do {
            try await supabase
                .rpc("set_coping_kit_pin", params: CopingKitPinRequest(kitId: kitId, pinned: pinned))
                .execute()
        } catch {
            throw CopingKitError.from(error)
        }
    }

    // MARK: Feedback (kit_feedback, owner-scoped by RLS)

    /// Written on its own: it never calls `complete` again, so it cannot touch progress, XP or streaks.
    func submitFeedback(kitId: String, helpful: Bool, comment: String?) async throws {
        do {
            let userId = try await supabase.auth.session.user.id.uuidString
            let trimmed = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
            try await supabase
                .from("kit_feedback")
                .insert(CopingKitFeedbackRow(userId: userId, kitId: kitId, helpful: helpful,
                                             comment: (trimmed?.isEmpty ?? true) ? nil : trimmed))
                .execute()
        } catch {
            throw CopingKitError.from(error)
        }
    }

    // MARK: Private

    private func track<Response: Decodable>(_ request: TrackCopingKitRequest, as: Response.Type) async throws -> Response {
        do {
            return try await supabase.functions.invoke(
                "track-coping-kit",
                options: FunctionInvokeOptions(body: request),
                decoder: CopingKitTimestamp.decoder
            )
        } catch {
            throw CopingKitError.from(error)
        }
    }
}

// MARK: - Error Types

enum CopingKitError: LocalizedError, Equatable {
    case invalidResponse
    case serverError(statusCode: Int)
    case apiError(message: String, code: String?)
    case notFound
    case unauthorized
    case premiumRequired
    case offline

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Coping Kits sent something the app couldn't read. Please try again."
        case .serverError(let statusCode):
            return "Coping Kits had a problem (code \(statusCode)). Please try again."
        case .apiError(let message, _):
            return message
        case .notFound:
            return "That kit isn't available any more."
        case .unauthorized:
            return "Please sign in again to use Coping Kits."
        case .premiumRequired:
            return "This kit is part of Premium."
        case .offline:
            return "Couldn't reach Coping Kits. Check your connection and try again."
        }
    }

    /// Maps what the transport throws to an error that tells the truth about what went wrong.
    static func from(_ error: Error) -> CopingKitError {
        if let known = error as? CopingKitError { return known }
        if error is URLError { return .offline }
        if error is DecodingError { return .invalidResponse }
        if let function = error as? FunctionsError, case let .httpError(code, data) = function {
            let body = try? JSONDecoder().decode(CopingKitErrorResponse.self, from: data)
            if body?.code == "PREMIUM_REQUIRED" { return .premiumRequired }
            switch code {
            case 401: return .unauthorized
            case 404: return .notFound
            case 403 where body == nil: return .unauthorized
            default:
                if let body { return .apiError(message: body.error, code: body.code) }
                return .serverError(statusCode: code)
            }
        }
        return .apiError(message: error.localizedDescription, code: nil)
    }
}

// MARK: - Response Types

struct CopingKitErrorResponse: Codable, Equatable {
    let error: String
    let code: String?
}

struct TrackSuccessResponse: Codable {
    let success: Bool
    let progressId: String?
    let activeProgress: ActiveProgressInfo?

    enum CodingKeys: String, CodingKey {
        case success
        case progressId = "progress_id"
        case activeProgress = "active_progress"
    }
}

/// `cancel` answers `{ success, message }`.
struct TrackAckResponse: Codable {
    let success: Bool
}

struct ActiveProgressInfo: Codable {
    let currentStepIndex: Int
    let totalSteps: Int
    let expiresAt: Date

    enum CodingKeys: String, CodingKey {
        case currentStepIndex = "current_step_index"
        case totalSteps = "total_steps"
        case expiresAt = "expires_at"
    }
}

struct StepCompleteSuccessResponse: Codable {
    let success: Bool
    let step: StepCompleteResult
}

struct CompleteSuccessResponse: Codable {
    let success: Bool
    let complete: KitCompletionResult
}
