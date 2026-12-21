import Combine
import Foundation
import OSLog
import UIKit
import UserNotifications

/// Generates podcast scripts on a background `URLSession`, so a request keeps
/// running after the user leaves the app, and posts a local notification when
/// the episode is ready (or failed) while the user is not looking at the studio.
@MainActor
final class PodcastGenerationManager: NSObject, ObservableObject {
    static let shared = PodcastGenerationManager()

    static let sessionIdentifier = "\(Bundle.main.bundleIdentifier ?? "SocialBookmark").podcast-generation"
    static let episodeIDUserInfoKey = "podcastEpisodeID"

    @Published private(set) var isGenerating = false
    /// Set when a generation finishes; the studio shows it and then clears it.
    @Published var finishedEpisode: PodcastEpisode?
    @Published var errorMessage: String?

    /// True while the studio is on screen; then the result is shown there instead of a notification.
    var isStudioVisible = false

    private var session: URLSession!
    private var receivedData: [Int: Data] = [:]
    private var backgroundCompletionHandler: (() -> Void)?
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SocialBookmark", category: "Podcast")

    private override init() {
        super.init()
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        // Long episodes can take minutes to write; don't give up on a quiet connection.
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 15 * 60
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)

        // Reattach to a request still running from before the app was suspended or relaunched.
        session.getAllTasks { [weak self] tasks in
            let running = tasks.contains { $0.state == .running || $0.state == .suspended }
            Task { @MainActor in self?.isGenerating = running }
        }
    }

    /// Called by the app delegate when iOS wakes the app for finished background transfers.
    func handleBackgroundEvents(identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Self.sessionIdentifier else { return }
        backgroundCompletionHandler = completionHandler
    }

    func start(
        bookmarks: [Bookmark],
        style: PodcastStyle,
        duration: PodcastDuration,
        language: String
    ) throws {
        guard !isGenerating else { return }
        guard !bookmarks.isEmpty else { throw PodcastGenerationError.noSources }
        guard bookmarks.count <= 5 else { throw PodcastGenerationError.tooManySources }
        guard let token = AuthTokenStore.token else { throw PodcastGenerationError.unavailable }
        guard let url = URL(string: APIConstants.baseURLString + APIConstants.Endpoints.aiPodcastScript) else {
            throw PodcastGenerationError.unavailable
        }

        let body = PodcastScriptRequest(
            sources: bookmarks.map {
                PodcastScriptRequest.Source(
                    id: $0.id,
                    title: $0.title,
                    text: CloudPodcastScriptGenerator.sourceText(for: $0),
                    url: $0.url
                )
            },
            style: style.rawValue,
            durationMinutes: duration.rawValue,
            language: language
        )
        let context = JobContext(
            sources: bookmarks.map { PodcastSource(id: $0.id, title: $0.title, url: $0.url) },
            style: style,
            durationMinutes: duration.rawValue,
            language: language
        )

        // Background sessions only upload from a file.
        let bodyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("podcast-request-\(UUID().uuidString).json")
        try JSONEncoder().encode(body).write(to: bodyURL, options: .atomic)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let task = session.uploadTask(with: request, fromFile: bodyURL)
        // The context travels with the task, so a relaunched app can still finish the job.
        task.taskDescription = String(data: try JSONEncoder().encode(context), encoding: .utf8)
        task.resume()

        isGenerating = true
        errorMessage = nil
        requestNotificationPermissionIfNeeded()
    }

    // MARK: - Completion

    private func finish(task: URLSessionTask, error: Error?) {
        let data = receivedData.removeValue(forKey: task.taskIdentifier) ?? Data()
        isGenerating = false

        let result: Result<PodcastEpisode, PodcastGenerationError>
        if let error {
            logger.error("Podcast generation transport error: \(error.localizedDescription)")
            result = .failure(.generationFailed(error.localizedDescription))
        } else {
            result = Self.episode(from: data, response: task.response, description: task.taskDescription)
        }

        switch result {
        case .success(let episode):
            PodcastEpisodeStore.shared.save(episode)
            if shouldNotify {
                postNotification(
                    title: String(localized: "podcast.notification.ready.title"),
                    body: episode.title,
                    episodeID: episode.id
                )
            } else {
                finishedEpisode = episode
            }
        case .failure(let failure):
            if shouldNotify {
                postNotification(
                    title: String(localized: "podcast.notification.failed.title"),
                    body: failure.localizedDescription,
                    episodeID: nil
                )
            } else {
                errorMessage = failure.localizedDescription
            }
        }
    }

    private var shouldNotify: Bool {
        UIApplication.shared.applicationState != .active || !isStudioVisible
    }

    private static func episode(
        from data: Data,
        response: URLResponse?,
        description: String?
    ) -> Result<PodcastEpisode, PodcastGenerationError> {
        guard let http = response as? HTTPURLResponse else { return .failure(.invalidResponse) }
        switch http.statusCode {
        case 200...299: break
        case 401: return .failure(.unavailable)
        case 403: return .failure(.quotaExceeded)
        default: return .failure(.generationFailed("HTTP \(http.statusCode)"))
        }

        guard let description,
              let context = try? JSONDecoder().decode(JobContext.self, from: Data(description.utf8)),
              let decoded = try? JSONDecoder().decode(PodcastScriptResponse.self, from: data) else {
            return .failure(.invalidResponse)
        }
        do {
            return .success(try CloudPodcastScriptGenerator.episode(
                from: decoded,
                sources: context.sources,
                style: context.style,
                durationMinutes: context.durationMinutes,
                language: context.language
            ))
        } catch let error as PodcastGenerationError {
            return .failure(error)
        } catch {
            return .failure(.invalidResponse)
        }
    }

    // MARK: - Notifications

    private func requestNotificationPermissionIfNeeded() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            Task { @MainActor in NotificationManager.shared.requestAuthorization() }
        }
    }

    private func postNotification(title: String, body: String, episodeID: UUID?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let episodeID {
            content.userInfo = [Self.episodeIDUserInfoKey: episodeID.uuidString]
        }
        let request = UNNotificationRequest(
            identifier: "podcast-\(episodeID?.uuidString ?? UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { [logger] error in
            if let error { logger.error("Podcast notification failed: \(error.localizedDescription)") }
        }
    }

    private struct JobContext: Codable {
        let sources: [PodcastSource]
        let style: PodcastStyle
        let durationMinutes: Int
        let language: String
    }
}

// The session delivers on the main queue, so these hop straight onto the main actor.
extension PodcastGenerationManager: URLSessionDataDelegate {
    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        MainActor.assumeIsolated {
            receivedData[dataTask.taskIdentifier, default: Data()].append(data)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            finish(task: task, error: error)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            backgroundCompletionHandler?()
            backgroundCompletionHandler = nil
        }
    }
}
