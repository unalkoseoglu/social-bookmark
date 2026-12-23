import Foundation
import Observation

enum OnboardingStep: Int, CaseIterable, Codable {
    case welcome, sources, problem, mode, firstSave, share, hour, plan, promise
}

enum OnboardingSource: String, CaseIterable, Codable {
    case youtube, x, instagram, reddit, linkedin, web

    /// Brand names are the same in every language; "web" has a translated label.
    var brandName: String? {
        switch self {
        case .youtube: return "YouTube"
        case .x: return "X"
        case .instagram: return "Instagram"
        case .reddit: return "Reddit"
        case .linkedin: return "LinkedIn"
        case .web: return nil
        }
    }

    /// The app people tap Share in.
    var appName: String { brandName ?? "Safari" }

    var logoAsset: String? {
        self == .web ? nil : "logo_\(rawValue)"
    }
}

enum OnboardingProblem: String, CaseIterable, Codable {
    case forget, find, time, scattered

    var titleKey: String { "onboarding.v3.problem.\(rawValue)" }
    /// Shown on the next screen as an answer to the choice.
    var replyKey: String { "onboarding.v3.problem.\(rawValue).reply" }
    /// Shown on the plan.
    var promiseKey: String { "onboarding.v3.problem.\(rawValue).promise" }
}

enum OnboardingMode: String, CaseIterable, Codable {
    case read, summary, listen

    var titleKey: String { "onboarding.v3.mode.\(rawValue)" }
    var detailKey: String { "onboarding.v3.mode.\(rawValue).detail" }

    var symbol: String {
        switch self {
        case .read: return "book"
        case .summary: return "text.alignleft"
        case .listen: return "headphones"
        }
    }

    /// The paywall opens on the feature the person just said they want.
    var paywallReason: PaywallReason {
        switch self {
        case .read: return .general
        case .summary: return .aiSummary
        case .listen: return .podcast
        }
    }
}

/// Short notes written by us, so the first save works without finding a link.
enum OnboardingStarter: String, CaseIterable, Codable {
    case ai, finance, growth

    var topicKey: String { "onboarding.v3.starter.\(rawValue).topic" }
    var titleKey: String { "onboarding.v3.starter.\(rawValue).title" }
    var pointKeys: [String] { (1...3).map { "onboarding.v3.starter.\(rawValue).point\($0)" } }

    var symbol: String {
        switch self {
        case .ai: return "sparkles"
        case .finance: return "chart.line.uptrend.xyaxis"
        case .growth: return "leaf"
        }
    }
}

enum OnboardingHour: Int, CaseIterable, Codable {
    case morning = 510, noon = 750, evening = 1110, night = 1260

    var titleKey: String {
        switch self {
        case .morning: return "onboarding.v3.hour.morning"
        case .noon: return "onboarding.v3.hour.noon"
        case .evening: return "onboarding.v3.hour.evening"
        case .night: return "onboarding.v3.hour.night"
        }
    }

    func date(on day: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: rawValue / 60, minute: rawValue % 60, second: 0, of: day) ?? day
    }

    func formatted(locale: Locale) -> String {
        date().formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }
}

/// Answers kept on the device until onboarding ends, so closing the app in the
/// middle does not start it over. The name and signature are never stored.
struct OnboardingDraft: Codable, Equatable {
    var step = OnboardingStep.welcome
    var sources: [OnboardingSource] = []
    var problem: OnboardingProblem?
    var mode: OnboardingMode?
    var starter: OnboardingStarter?
    /// Set only once the person saved their own link; the starter is empty then.
    var link: String?
    var hour = OnboardingHour.night
    var isReminderOn = false
}

@MainActor
@Observable
final class OnboardingFlow {
    static let draftKey = "onboarding.draft.v3"

    private(set) var draft: OnboardingDraft { didSet { store() } }

    /// What is typed in the link field, before it is saved.
    var linkInput = "" { didSet { if linkInput != oldValue { linkInputChanged() } } }
    private(set) var isLinkInvalid = false

    var name = ""
    var signature: [[CGPoint]] = []
    private(set) var isSigned = false
    private(set) var isAskingPermission = false
    private(set) var hasTriedSharing = false
    /// The sign-in sheet was opened from here, so a new session means "I already have an account".
    var isSigningIn = false

    /// Fetches the title of the person's own link while they go on.
    private(set) var linkForm: AddBookmarkViewModel?
    private var hasSavedFirstItem = false

    private let bookmarkRepository: BookmarkRepositoryProtocol
    private let categoryRepository: CategoryRepositoryProtocol
    private let reminders: ReminderService
    private let defaults: UserDefaults

    init(
        bookmarkRepository: BookmarkRepositoryProtocol,
        categoryRepository: CategoryRepositoryProtocol,
        reminders: ReminderService? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.bookmarkRepository = bookmarkRepository
        self.categoryRepository = categoryRepository
        self.reminders = reminders ?? .shared
        self.defaults = defaults
        draft = defaults.data(forKey: Self.draftKey)
            .flatMap { try? JSONDecoder().decode(OnboardingDraft.self, from: $0) } ?? OnboardingDraft()
        if let link = draft.link {
            linkInput = link
            startFetching(link)
        }
    }

    // Same reason as in AyracMotion.
    nonisolated deinit {}

    // MARK: - Steps

    var step: OnboardingStep { draft.step }

    var canContinue: Bool {
        switch step {
        case .sources: return !draft.sources.isEmpty
        case .problem: return draft.problem != nil
        case .mode: return draft.mode != nil
        case .firstSave: return hasFirstSave || hasUnsavedLink
        case .hour: return !isAskingPermission
        case .promise: return isSigned || (!signature.isEmpty && !trimmedName.isEmpty)
        case .welcome, .share, .plan: return true
        }
    }

    func goBack() {
        guard !isAskingPermission, let previous = OnboardingStep(rawValue: step.rawValue - 1) else { return }
        draft.step = previous
    }

    /// Returns true when there is nothing left to show.
    func goForward() async -> Bool {
        guard canContinue else { return false }
        switch step {
        case .firstSave where hasUnsavedLink:
            saveLink()
            return false
        case .hour:
            await turnReminderOn()
        case .promise where !isSigned:
            isSigned = true
            return false
        case .promise:
            return true
        default:
            break
        }
        advance()
        return false
    }

    private func advance() {
        guard let next = OnboardingStep(rawValue: step.rawValue + 1) else { return }
        draft.step = next
    }

    // MARK: - Answers

    func toggle(_ source: OnboardingSource) {
        if let index = draft.sources.firstIndex(of: source) {
            draft.sources.remove(at: index)
        } else {
            draft.sources.append(source)
        }
    }

    func choose(_ problem: OnboardingProblem) { draft.problem = problem }
    func choose(_ mode: OnboardingMode) { draft.mode = mode }
    func choose(_ hour: OnboardingHour) { draft.hour = hour }
    func tryShare() { hasTriedSharing = true }

    // MARK: - First save

    var hasFirstSave: Bool { draft.starter != nil || draft.link != nil }

    var hasUnsavedLink: Bool {
        !linkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.link == nil
    }

    func choose(_ starter: OnboardingStarter) {
        linkInput = ""
        draft.link = nil
        linkForm = nil
        draft.starter = starter
    }

    private func linkInputChanged() {
        isLinkInvalid = false
        guard linkInput != draft.link else { return }
        draft.link = nil
        linkForm = nil
        if !linkInput.isEmpty { draft.starter = nil }
    }

    private func saveLink() {
        let link = URLValidator.sanitize(linkInput.trimmingCharacters(in: .whitespacesAndNewlines))
        guard URLValidator.isValid(link), Self.host(of: link)?.contains(".") == true else {
            isLinkInvalid = true
            return
        }
        draft.starter = nil
        draft.link = link
        linkInput = link
        startFetching(link)
    }

    private func startFetching(_ link: String) {
        let form = AddBookmarkViewModel(repository: bookmarkRepository, categoryRepository: categoryRepository)
        form.url = link
        linkForm = form
    }

    /// Title of the person's own link: the page's title once it is known, its address until then.
    var linkTitle: String? {
        guard let link = draft.link else { return nil }
        if let title = linkForm?.title, !title.isEmpty { return title }
        return Self.host(of: link) ?? link
    }

    static func host(of link: String) -> String? {
        URL(string: link)?.host()?.replacing(/^www\./, with: "")
    }

    /// Puts the first save in the library. Called once, when onboarding ends.
    @discardableResult
    func saveFirstItem(localized: (String) -> String) async -> Bool {
        guard !hasSavedFirstItem, hasFirstSave else { return false }
        hasSavedFirstItem = true

        let form: AddBookmarkViewModel
        if let starter = draft.starter {
            form = AddBookmarkViewModel(repository: bookmarkRepository, categoryRepository: categoryRepository)
            form.title = localized(starter.titleKey)
            form.note = starter.pointKeys.map { "• " + localized($0) }.joined(separator: "\n")
            form.selectedSource = .manual
        } else {
            guard let linkForm else { return false }
            form = linkForm
            // The page may still be loading: a short wait is worth a real title.
            for _ in 0..<20 where form.title.isEmpty && (form.isLoadingMetadata || form.serviceError == nil) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if form.title.isEmpty { form.title = linkTitle ?? "" }
        }
        return await form.saveBookmark()
    }

    // MARK: - Reminder

    private func turnReminderOn() async {
        isAskingPermission = true
        defer { isAskingPermission = false }
        do {
            try await reminders.updateDailyReview(isEnabled: true, time: draft.hour.date())
            draft.isReminderOn = true
        } catch {
            // Refused in the system prompt: the plan says reminders are off.
            draft.isReminderOn = false
        }
    }

    func declineReminder() async {
        guard !isAskingPermission else { return }
        if draft.isReminderOn {
            try? await reminders.updateDailyReview(isEnabled: false, time: draft.hour.date())
        }
        draft.isReminderOn = false
        advance()
    }

    // MARK: - Promise

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The way to promise without drawing.
    func signByHolding() {
        isSigned = true
    }

    // MARK: - Storage

    func clearDraft() {
        defaults.removeObject(forKey: Self.draftKey)
    }

    private func store() {
        guard let data = try? JSONEncoder().encode(draft) else { return }
        defaults.set(data, forKey: Self.draftKey)
    }
}
