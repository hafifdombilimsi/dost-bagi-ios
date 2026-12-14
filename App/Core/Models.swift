import Foundation

// Sunucunun JSON yanıtlarıyla birebir eşleşen modeller.
// Boş gelebilecek her alan isteğe bağlı (Optional) tutulur ki çözümleme hiç kırılmasın.

struct MediaRef: Codable, Hashable, Identifiable {
    let id: String
    let kind: String
    let mime: String?
    let url: String
    let thumbUrl: String?
    let width: Double?
    let height: Double?
    let duration: Double?

    var isVideo: Bool { kind == "video" }
    var isAudio: Bool { kind == "audio" }
    var aspectRatio: CGFloat? {
        guard let w = width, let h = height, w > 0, h > 0 else { return nil }
        return CGFloat(w / h)
    }
}

struct UserLite: Codable, Hashable, Identifiable {
    let id: String
    let username: String?
    let displayName: String
    let birthday: String?
    let bio: String?
    let color: String?
    let avatar: MediaRef?
}

struct AuthResponse: Codable {
    let token: String
    let user: UserLite
}

struct OKResponse: Codable {
    let ok: Bool?
}

struct FriendGroup: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let emoji: String?
    let color: String?
    let inviteCode: String
    let myRole: String?
    let memberCount: Int
    let createdAt: String?

    var isAdmin: Bool { myRole == "admin" }
    var displayEmoji: String { emoji ?? "🫶" }
}

struct Member: Codable, Hashable, Identifiable {
    let id: String
    let username: String?
    let displayName: String
    let birthday: String?
    let bio: String?
    let color: String?
    let avatar: MediaRef?
    let role: String
    let joinedAt: String?

    var asUser: UserLite {
        UserLite(id: id, username: username, displayName: displayName, birthday: birthday, bio: bio, color: color, avatar: avatar)
    }
}

struct GroupDetail: Codable {
    let id: String
    let name: String
    let emoji: String?
    let inviteCode: String
    let myRole: String?
    let memberCount: Int
    let members: [Member]
}

struct ReactionSum: Codable, Hashable {
    let emoji: String
    let count: Int
    let mine: Bool
}

struct SocialSummary: Codable {
    let reactions: [ReactionSum]
    let commentCount: Int
}

struct Comment: Codable, Identifiable {
    let id: String
    let text: String
    let user: UserLite?
    let createdAt: String
}

// MARK: - Kapsüller

struct MemoryCapsule: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let title: String
    let description: String?
    let emoji: String?
    let startDate: String?
    let endDate: String?
    let location: String?
    let unlockAt: String?
    let locked: Bool
    let cover: MediaRef?
    let itemCount: Int
    let photoCount: Int
    let videoCount: Int
    let noteCount: Int
    let contributorCount: Int
    let myItemCount: Int
    let createdBy: UserLite?
    let createdAt: String
    var items: [CapsuleItem]?
    var contributors: [UserLite]?

    var isTimeCapsule: Bool { unlockAt != nil }
}

struct CapsuleItem: Codable, Identifiable, Hashable {
    let id: String
    let capsuleId: String
    let type: String
    let text: String?
    let location: String?
    let takenAt: String?
    let createdAt: String
    let author: UserLite?
    let media: MediaRef?
    var reactions: [ReactionSum]
    var commentCount: Int
}

// MARK: - Zaman tüneli

struct EventPayload: Codable, Hashable {
    let title: String?
    let emoji: String?
    let text: String?
    let name: String?
    let itemType: String?
    let capsuleId: String?
    let media: MediaRef?
    let game: String?
    let gameId: String?
    let winnerIds: [String]?
    let players: Int?
    let amount: Double?
    let unit: String?
    let activityType: String?
    let week: String?
    let mood: String?
    let year: Int?
    let firstAnswer: String?
    let question: String?
    let quote: String?
    let month: String?
    let count: Int?
    let recurrence: String?
    let date: String?
    let honoreeId: String?
    let specialDayId: String?
    let unlockAt: String?
}

struct TimelineEvent: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let type: String
    let refType: String?
    let refId: String?
    let actor: UserLite?
    let payload: EventPayload
    let occurredAt: String
    let createdAt: String
}

struct TimelinePage: Codable {
    let events: [TimelineEvent]
    let nextBefore: String?
}

struct OnThisDayYear: Codable, Identifiable {
    let year: Int
    let yearsAgo: Int
    let events: [TimelineEvent]
    var id: Int { year }
}

struct OnThisDay: Codable {
    let date: String
    let years: [OnThisDayYear]
    let unlockedCapsules: [MemoryCapsule]
}

struct UserCount: Codable, Hashable {
    let user: UserLite
    let count: Int
}

struct NamedCount: Codable, Hashable {
    let id: String?
    let title: String?
    let name: String?
    let emoji: String?
    let count: Int
}

struct Wrapped: Codable {
    let year: Int
    let photos: Int
    let videos: Int
    let notes: Int
    let capsules: Int
    let topContributor: UserCount?
    let topCapsule: NamedCount?
    let gamesPlayed: Int
    let topWinner: UserCount?
    let topGame: NamedCount?
    let sportKm: Double
    let sportMinutes: Double
    let sportSessions: Int
    let topAthlete: UserCount?
    let voiceEntries: Int
    let jokes: Int
    let planAttendances: Int
    let tasksDone: Int
    let specialVideos: Int
    let mostActive: UserCount?
    let busiestMonth: String?
}

// MARK: - Özel günler, ses günlüğü

struct SpecialVideo: Codable, Identifiable, Hashable {
    let id: String
    let user: UserLite
    let message: String?
    let media: MediaRef?
    let createdAt: String
    var reactions: [ReactionSum]
    var commentCount: Int
}

struct SpecialDay: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let kind: String
    let title: String
    let emoji: String?
    let date: String
    let honoree: UserLite?
    let videoCount: Int
    let myVideo: Bool
    let revealed: Bool
    let isPast: Bool
    let isToday: Bool
    let contributors: [UserLite]
    var videos: [SpecialVideo]?
}

struct SpecialDaysResponse: Codable {
    let upcoming: [SpecialDay]
    let past: [SpecialDay]
}

struct WeekRange: Codable, Hashable {
    let start: String
    let end: String
}

struct VoiceEntry: Codable, Identifiable, Hashable {
    let id: String
    let user: UserLite
    let mood: String?
    let media: MediaRef?
    let createdAt: String
    var reactions: [ReactionSum]
    var commentCount: Int
}

struct VoiceWeek: Codable {
    let week: String
    let current: Bool
    let range: WeekRange
    let revealed: Bool
    let submitted: [UserLite]
    let waiting: [UserLite]
    let entries: [VoiceEntry]
}

struct VoiceWeekSummary: Codable, Identifiable, Hashable {
    let week: String
    let count: Int
    let mine: Bool
    let range: WeekRange
    var id: String { week }
}

struct WeekResult: Codable {
    let ok: Bool?
    let week: String?
}

// MARK: - Şakalar, haftalık soru

struct Joke: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let title: String
    let story: String?
    let quote: String?
    let emoji: String?
    let saidBy: UserLite?
    let createdBy: UserLite?
    let createdAt: String
    var reactions: [ReactionSum]
    var commentCount: Int
}

struct WeeklyAnswer: Codable, Hashable {
    let user: UserLite
    let answer: String
    let createdAt: String
}

struct WeeklyQuestion: Codable, Identifiable {
    let week: String
    let question: String
    let range: WeekRange
    let myAnswer: String?
    let revealed: Bool
    let answeredCount: Int
    let memberCount: Int
    let answered: [UserLite]
    let answers: [WeeklyAnswer]
    var id: String { week }
}

// MARK: - Profil

struct ProfileQuestion: Codable, Hashable, Identifiable {
    let key: String
    let text: String
    var id: String { key }
}

struct ProfileQuestionCategory: Codable, Hashable, Identifiable {
    let category: String
    let items: [ProfileQuestion]
    var id: String { category }
}

struct Interview: Codable, Hashable, Identifiable {
    let year: Int
    let answers: [String]
    let updatedAt: String?
    var id: Int { year }
}

struct GroupLite: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let emoji: String?
}

struct UserProfile: Codable {
    let user: UserLite
    let answers: [String: String]
    let interviews: [Interview]
    let sharedGroups: [GroupLite]
}

struct InterviewResult: Codable {
    let year: Int
    let answers: [String]
}

// MARK: - Masa oyunları

struct Game: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let name: String
    let emoji: String?
    let scoring: String
    let sessionCount: Int
    let lastPlayedAt: String?
}

struct LeaderRow: Codable, Identifiable, Hashable {
    let user: UserLite
    let plays: Int
    let wins: Int
    let podiums: Int
    let winRate: Int
    let elo: Int
    var id: String { user.id }
}

struct GameResult: Codable, Hashable, Identifiable {
    let user: UserLite
    let score: Double?
    let rank: Int
    var id: String { user.id }
}

struct GameSession: Codable, Identifiable, Hashable {
    let id: String
    let gameId: String
    let playedAt: String
    let notes: String?
    let createdBy: UserLite?
    let results: [GameResult]
    var reactions: [ReactionSum]
    var commentCount: Int
    let game: Game?
}

struct GamesResponse: Codable {
    let games: [Game]
    let leaderboard: [LeaderRow]
    let recent: [GameSession]
}

struct Rival: Codable, Identifiable, Hashable {
    let user: UserLite
    let won: Int
    let lost: Int
    let tied: Int
    var id: String { user.id }
}

struct GameRecord: Codable, Hashable {
    let user: UserLite
    let score: Double
}

struct GameDetail: Codable {
    let id: String
    let name: String
    let emoji: String?
    let scoring: String
    let sessionCount: Int
    let leaderboard: [LeaderRow]
    let sessions: [GameSession]
    let rivals: [Rival]
    let record: GameRecord?
}

// MARK: - Spor

struct ActivityType: Codable, Hashable, Identifiable {
    let key: String
    let name: String
    let emoji: String
    let unit: String
    var id: String { key }
}

struct Activity: Codable, Identifiable, Hashable {
    let id: String
    let user: UserLite
    let type: String
    let typeName: String?
    let emoji: String?
    let amount: Double
    let unit: String
    let date: String
    let note: String?
    let createdAt: String
}

struct SportPeriod: Codable, Hashable {
    let sessions: Int
    let km: Double
    let minutes: Double
}

struct SportSummary: Codable, Identifiable, Hashable {
    let user: UserLite
    let streak: Int
    let week: SportPeriod
    let month: SportPeriod
    var id: String { user.id }
}

struct ActivitiesResponse: Codable {
    let week: String
    let activities: [Activity]
    let summary: [SportSummary]
}

struct ChallengeParticipant: Codable, Hashable, Identifiable {
    let user: UserLite
    let value: Double
    let done: Bool
    var id: String { user.id }
}

struct Challenge: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let title: String
    let activityType: String
    let activityName: String
    let emoji: String
    let metric: String
    let target: Double
    let mode: String
    let startDate: String
    let endDate: String
    let status: String
    let total: Double
    let progress: Double?
    let participants: [ChallengeParticipant]
    let createdBy: UserLite?
}

// MARK: - Planlar ve oylamalar

struct PlanOccurrence: Codable, Hashable, Identifiable {
    let date: String
    let host: UserLite?
    let yes: [UserLite]
    let maybe: [UserLite]
    let no: [UserLite]
    let mine: String?
    var id: String { date }
}

struct Plan: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let title: String
    let description: String?
    let emoji: String?
    let location: String?
    let recurrence: String
    let date: String?
    let weekday: Int?
    let nth: Int?
    let time: String?
    let rotateHost: Bool
    let createdBy: UserLite?
    let next: [PlanOccurrence]
    let attended: [UserLite]?
}

struct PollOption: Codable, Hashable, Identifiable {
    let index: Int
    let text: String
    let voters: [UserLite]
    var id: Int { index }
}

struct Poll: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let question: String
    let multi: Bool
    let closesAt: String?
    let closed: Bool
    let createdBy: UserLite?
    let createdAt: String
    let options: [PollOption]
    let myVotes: [Int]
    let voterCount: Int
}

// MARK: - Görevler

struct GroupTask: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let month: String
    let title: String
    let description: String?
    let assignee: UserLite?
    let done: Bool
    let doneAt: String?
    let doneNote: String?
    let doneMedia: MediaRef?
    let createdBy: UserLite?
    var reactions: [ReactionSum]
    var commentCount: Int
}

struct TasksResponse: Codable {
    let month: String
    let months: [String]
    let tasks: [GroupTask]
}

// MARK: - Harcamalar

struct ExpenseShare: Codable, Hashable, Identifiable {
    let user: UserLite
    let amount: Double
    var id: String { user.id }
}

struct Expense: Codable, Identifiable, Hashable {
    let id: String
    let groupId: String
    let title: String
    let kind: String
    let amount: Double
    let currency: String
    let paidBy: UserLite?
    let date: String
    let capsuleId: String?
    let createdBy: UserLite?
    let shares: [ExpenseShare]
}

struct Balance: Codable, Hashable, Identifiable {
    let user: UserLite
    let amount: Double
    var id: String { user.id }
}

struct Settlement: Codable, Hashable, Identifiable {
    let from: UserLite
    let to: UserLite
    let amount: Double
    var id: String { from.id + to.id }
}

struct ExpenseSummary: Codable, Hashable, Identifiable {
    let currency: String
    let balances: [Balance]
    let settlements: [Settlement]
    var id: String { currency }
}

struct ExpensesResponse: Codable {
    let expenses: [Expense]
    let summaries: [ExpenseSummary]
}

// MARK: - Ana sayfa

struct HomeVoice: Codable {
    let done: Bool
    let count: Int
    let memberCount: Int
}

struct HomeDone: Codable {
    let done: Bool
}

struct HomeSpecial: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let emoji: String?
    let date: String
    let honoree: UserLite?
    let needsMyVideo: Bool
}

struct HomeSummary: Codable {
    let week: String
    let today: String
    let birthdayToday: Bool?
    let interviewPending: Bool
    let interviewYear: Int
    let voice: HomeVoice
    let weeklyQuestion: HomeDone
    let myOpenTasks: [GroupTask]
    let nextPlans: [Plan]
    let upcomingSpecialDays: [HomeSpecial]
    let onThisDayCount: Int
    let openPolls: [Poll]
}
