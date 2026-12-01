import Foundation

// MARK: - Coping Kit Context Tag

enum CopingKitContextTag: String, Codable, CaseIterable {
    case anxiety
    case stress
    case sadness
    case sleep
    case focus
    case crisis

    var displayName: String {
        switch self {
        case .anxiety: return "Anxiety"
        case .stress: return "Stress"
        case .sadness: return "Sadness"
        case .sleep: return "Sleep"
        case .focus: return "Focus"
        case .crisis: return "In Crisis"
        }
    }

    var icon: String {
        switch self {
        case .anxiety: return "waveform.path.ecg"
        case .stress: return "bolt.fill"
        case .sadness: return "cloud.rain"
        case .sleep: return "moon.zzz"
        case .focus: return "scope"
        case .crisis: return "lifebuoy"
        }
    }

    var color: String {
        switch self {
        case .anxiety: return "orange"
        case .stress: return "yellow"
        case .sadness: return "blue"
        case .sleep: return "indigo"
        case .focus: return "green"
        case .crisis: return "red"
        }
    }
}

// MARK: - Coping Kit Step Type

enum CopingKitStepType: String, Codable {
    case exercise
    case grounding
    case chatCheckin = "chat_checkin"
    case breathing
}

// MARK: - Breathing Pattern
// See SOSModels.swift for BreathingPattern enum definition

// MARK: - Coping Kit Step

struct CopingKitStep: Codable, Identifiable, Equatable {
    var id: String { prompt }
    let type: CopingKitStepType
    let exerciseType: String?
    let prompt: String
    let durationSeconds: Int?
    let durationCycles: Int?
    let breathingPattern: BreathingPattern?
    let instructions: String?

    enum CodingKeys: String, CodingKey {
        case type
        case exerciseType = "exercise_type"
        case prompt
        case durationSeconds = "duration_seconds"
        case durationCycles = "duration_cycles"
        case breathingPattern = "breathing_pattern"
        case instructions
    }

    init(type: CopingKitStepType, exerciseType: String?, prompt: String, durationSeconds: Int?,
         durationCycles: Int?, breathingPattern: BreathingPattern?, instructions: String?) {
        self.type = type
        self.exerciseType = exerciseType
        self.prompt = prompt
        self.durationSeconds = durationSeconds
        self.durationCycles = durationCycles
        self.breathingPattern = breathingPattern
        self.instructions = instructions
    }

    /// Tolerant of the server's fallback step (no prompt; pattern named "box") and of unknown
    /// pattern names, so one odd step does not make the whole catalog fail to load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(CopingKitStepType.self, forKey: .type)) ?? .exercise
        exerciseType = try c.decodeIfPresent(String.self, forKey: .exerciseType)
        instructions = try c.decodeIfPresent(String.self, forKey: .instructions)
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? instructions ?? ""
        durationSeconds = try c.decodeIfPresent(Int.self, forKey: .durationSeconds)
        durationCycles = try c.decodeIfPresent(Int.self, forKey: .durationCycles)
        if let raw = try c.decodeIfPresent(String.self, forKey: .breathingPattern) {
            switch raw {
            case "box": breathingPattern = .boxBreathing
            case "4-7-8": breathingPattern = .calm478
            default: breathingPattern = BreathingPattern(rawValue: raw)
            }
        } else {
            breathingPattern = nil
        }
    }

    /// Duration in seconds, with fallback to 60 seconds if not specified
    var effectiveDurationSeconds: Int {
        durationSeconds ?? 60
    }

    /// Check if this step is a breathing exercise
    var isBreathingExercise: Bool {
        breathingPattern != nil
    }

    /// Get breathing pattern with fallback to box breathing
    var effectiveBreathingPattern: BreathingPattern {
        breathingPattern ?? .boxBreathing
    }
}

// MARK: - Coping Kit

struct CopingKit: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let description: String
    let contextTag: CopingKitContextTag
    let steps: [CopingKitStep]
    /// Step count the server reports; the catalog may list a kit without its steps.
    let reportedStepsCount: Int?
    let estimatedMinutes: Int
    let isPremium: Bool
    var userState: CopingKitUserState?

    init(id: String, title: String, description: String, contextTag: CopingKitContextTag,
         steps: [CopingKitStep], reportedStepsCount: Int? = nil, estimatedMinutes: Int,
         isPremium: Bool, userState: CopingKitUserState?) {
        self.id = id
        self.title = title
        self.description = description
        self.contextTag = contextTag
        self.steps = steps
        self.reportedStepsCount = reportedStepsCount
        self.estimatedMinutes = estimatedMinutes
        self.isPremium = isPremium
        self.userState = userState
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        contextTag = try c.decode(CopingKitContextTag.self, forKey: .contextTag)
        steps = try c.decodeIfPresent([CopingKitStep].self, forKey: .steps) ?? []
        reportedStepsCount = try c.decodeIfPresent(Int.self, forKey: .stepsCount)
        estimatedMinutes = try c.decode(Int.self, forKey: .estimatedMinutes)
        isPremium = try c.decodeIfPresent(Bool.self, forKey: .isPremium) ?? false
        userState = try c.decodeIfPresent(CopingKitUserState.self, forKey: .userState)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(description, forKey: .description)
        try c.encode(contextTag, forKey: .contextTag)
        try c.encode(steps, forKey: .steps)
        try c.encodeIfPresent(reportedStepsCount, forKey: .stepsCount)
        try c.encode(estimatedMinutes, forKey: .estimatedMinutes)
        try c.encode(isPremium, forKey: .isPremium)
        try c.encodeIfPresent(userState, forKey: .userState)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case description
        case contextTag = "context_tag"
        case steps
        case stepsCount = "steps_count"
        case estimatedMinutes = "estimated_minutes"
        case isPremium = "is_premium"
        case userState = "user_state"
    }

    var stepsCount: Int {
        steps.isEmpty ? (reportedStepsCount ?? 0) : steps.count
    }

    /// A kit can only be played when its steps are present.
    var isPlayable: Bool { !steps.isEmpty }

    /// The same kit with its steps filled in (the deployed catalog lists kits without steps).
    func withSteps(_ steps: [CopingKitStep]) -> CopingKit {
        CopingKit(id: id, title: title, description: description, contextTag: contextTag, steps: steps,
                  reportedStepsCount: reportedStepsCount, estimatedMinutes: estimatedMinutes,
                  isPremium: isPremium, userState: userState)
    }

    /// The same kit with its saved state replaced.
    func withUserState(_ state: CopingKitUserState?) -> CopingKit {
        var copy = self
        copy.userState = state
        return copy
    }

    var formattedDuration: String {
        "\(estimatedMinutes) min"
    }

    var contextIcon: String {
        contextTag.icon
    }
}

// MARK: - Coping Kit User State

struct CopingKitUserState: Codable, Equatable {
    let pinned: Bool
    let lastUsedAt: Date?
    let totalUses: Int
    let hasActiveProgress: Bool

    enum CodingKeys: String, CodingKey {
        case pinned
        case lastUsedAt = "last_used_at"
        case totalUses = "total_uses"
        case hasActiveProgress = "has_active_progress"
    }
}

// MARK: - Kit Progress

struct KitProgress: Codable, Identifiable, Equatable {
    let id: String
    let kitId: String
    let kitTitle: String
    let currentStepIndex: Int
    let totalSteps: Int
    let minutesRemaining: Int
    let expiresAt: Date

    init(id: String, kitId: String, kitTitle: String, currentStepIndex: Int, totalSteps: Int,
         minutesRemaining: Int, expiresAt: Date) {
        self.id = id
        self.kitId = kitId
        self.kitTitle = kitTitle
        self.currentStepIndex = currentStepIndex
        self.totalSteps = totalSteps
        self.minutesRemaining = minutesRemaining
        self.expiresAt = expiresAt
    }

    /// The server identifies progress by kit (one row per user and kit) and sends no separate id.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kitId = try c.decode(String.self, forKey: .kitId)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? kitId
        kitTitle = try c.decode(String.self, forKey: .kitTitle)
        currentStepIndex = try c.decode(Int.self, forKey: .currentStepIndex)
        totalSteps = try c.decode(Int.self, forKey: .totalSteps)
        minutesRemaining = try c.decodeIfPresent(Int.self, forKey: .minutesRemaining) ?? 0
        expiresAt = try c.decode(Date.self, forKey: .expiresAt)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case kitId = "kit_id"
        case kitTitle = "kit_title"
        case currentStepIndex = "current_step_index"
        case totalSteps = "total_steps"
        case minutesRemaining = "minutes_remaining"
        case expiresAt = "expires_at"
    }

    var progressPercentage: Double {
        guard totalSteps > 0 else { return 0 }
        return min(1, max(0, Double(currentStepIndex) / Double(totalSteps)))
    }

    var isExpired: Bool {
        Date() > expiresAt
    }

    var stepsRemaining: Int {
        max(0, totalSteps - currentStepIndex)
    }
}

// MARK: - Kit Completion Result

struct KitCompletionResult: Codable, Equatable {
    /// Only what the server confirmed: nil when the response carried no XP figure.
    let xpAwarded: Int?
    let levelUp: LevelUpInfo?
    let streakIncremented: Bool?

    init(xpAwarded: Int?, levelUp: LevelUpInfo?, streakIncremented: Bool?) {
        self.xpAwarded = xpAwarded
        self.levelUp = levelUp
        self.streakIncremented = streakIncremented
    }

    enum CodingKeys: String, CodingKey {
        case xpAwarded = "xp_awarded"
        case levelUp = "level_up"
        case streakIncremented = "streak_incremented"
    }

    struct LevelUpInfo: Codable, Equatable {
        let oldLevel: Int
        let newLevel: Int

        enum CodingKeys: String, CodingKey {
            case oldLevel = "old_level"
            case newLevel = "new_level"
        }
    }
}

// MARK: - Step Complete Result

struct StepCompleteResult: Codable, Equatable {
    let success: Bool
    let nextStepIndex: Int
    let isComplete: Bool
    let exerciseSessionId: String?

    init(success: Bool, nextStepIndex: Int, isComplete: Bool, exerciseSessionId: String? = nil) {
        self.success = success
        self.nextStepIndex = nextStepIndex
        self.isComplete = isComplete
        self.exerciseSessionId = exerciseSessionId
    }

    enum CodingKeys: String, CodingKey {
        case success
        case nextStepIndex = "next_step_index"
        case isComplete = "is_complete"
        case exerciseSessionId = "exercise_session_id"
    }
}

// MARK: - API Response Types

struct GetCopingKitsResponse: Codable {
    let kits: [CopingKit]
    let activeProgressKits: [KitProgress]

    enum CodingKeys: String, CodingKey {
        case kits
        case activeProgressKits = "active_progress_kits"
    }
}

// MARK: - Track Request Types

enum CopingKitAction: String, Codable {
    case start
    case stepComplete = "step_complete"
    case complete
    case cancel
}

struct TrackCopingKitRequest: Codable {
    let kitId: String
    let action: CopingKitAction
    let stepIndex: Int?
    let stepResult: [String: String]?
    let feedback: KitFeedbackRequest?
    var progressId: String? = nil

    enum CodingKeys: String, CodingKey {
        case kitId = "kit_id"
        case action
        case stepIndex = "step_index"
        case stepResult = "step_result"
        case feedback
        case progressId = "progress_id"
    }
}

struct KitFeedbackRequest: Codable {
    let helpful: Bool
    let comment: String?

    enum CodingKeys: String, CodingKey {
        case helpful
        case comment
    }
}


// MARK: - Direct table rows (existing RLS-scoped tables)

/// `coping_kits.steps`, read with the signed-in user's session (authenticated users can read the table).
struct CopingKitStepsRow: Codable, Equatable {
    let id: String
    let steps: [CopingKitStep]
}

/// The pin RPC takes its owner from the authenticated session.
struct CopingKitPinRequest: Encodable {
    let kitId: String
    let pinned: Bool

    enum CodingKeys: String, CodingKey {
        case kitId = "p_kit_id"
        case pinned = "p_pinned"
    }
}

/// Insert payload for `kit_feedback`. `xp_granted` is 0: feedback sent on its own grants nothing.
struct CopingKitFeedbackRow: Codable, Equatable {
    let userId: String
    let kitId: String
    let helpful: Bool
    let comment: String?

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case kitId = "kit_id"
        case helpful
        case comment
    }
}

// MARK: - PostgREST timestamps

/// Decodes the timestamps edge functions return straight from Postgres: ISO 8601 with or without
/// fractional seconds (any number of digits), `Z` or a numeric offset, `+00` short offsets, and a
/// space instead of `T`. Foundation's default date strategy rejects all of these.
enum CopingKitTimestamp {
    static func parse(_ raw: String) -> Date? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 19 else { return nil }
        let tIndex = text.index(text.startIndex, offsetBy: 10)
        if text[tIndex] == " " { text.replaceSubrange(tIndex...tIndex, with: "T") }

        // Split the date-time from its zone so hyphens in the date are never mistaken for an offset.
        guard let zoneStart = text[tIndex...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) else {
            return nil
        }
        var clock = String(text[..<zoneStart])
        var zone = String(text[zoneStart...])

        // Fractional seconds → exactly three digits.
        var hasFraction = false
        if let dot = clock.firstIndex(of: ".") {
            let digits = clock[clock.index(after: dot)...]
            guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
            clock = String(clock[..<dot]) + "." + String((digits + "000").prefix(3))
            hasFraction = true
        }

        if zone != "Z" {
            let sign = zone.removeFirst()
            let parts = zone.replacingOccurrences(of: ":", with: "")
            guard parts.allSatisfy(\.isNumber), parts.count == 2 || parts.count == 4 else { return nil }
            zone = "\(sign)\(parts.prefix(2)):\(parts.count == 4 ? parts.suffix(2) : "00")"
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = hasFraction
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return formatter.date(from: clock + zone)
    }

    /// The decoder every Coping Kits function response goes through.
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = parse(raw) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognized timestamp: \(raw)")
            }
            return date
        }
        return decoder
    }
}
