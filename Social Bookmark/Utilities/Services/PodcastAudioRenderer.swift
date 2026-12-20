import AVFoundation
import Foundation

enum PodcastAudioError: LocalizedError {
    case noVoice
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .noVoice: String(localized: "podcast.audio.error.no_voice")
        case .renderFailed: String(localized: "podcast.audio.error.failed")
        }
    }
}

/// Renders a podcast episode's script to a shareable `.m4a` file on device,
/// using a different system voice for each host.
@MainActor
final class PodcastAudioRenderer {
    static let shared = PodcastAudioRenderer()

    private let synthesizer = AVSpeechSynthesizer()
    private let fileManager = FileManager.default

    private var rootDirectory: URL {
        fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("PodcastAudio", isDirectory: true)
    }

    /// The rendered file for an episode, if it already exists.
    func existingAudioURL(for episode: PodcastEpisode) -> URL? {
        let url = audioURL(for: episode)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func deleteAudio(for episode: PodcastEpisode) {
        try? fileManager.removeItem(at: directory(for: episode))
    }

    /// Renders the whole episode. `progress` is called with values in 0...1.
    func render(
        _ episode: PodcastEpisode,
        progress: @escaping (Double) -> Void
    ) async throws -> URL {
        if let existing = existingAudioURL(for: episode) { return existing }

        let voices = Self.voices(for: episode.language)
        guard let firstVoice = voices.first else { throw PodcastAudioError.noVoice }
        let secondVoice = voices.count > 1 ? voices[1] : firstVoice

        let folder = directory(for: episode)
        try? fileManager.removeItem(at: folder)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let partialURL = folder.appendingPathComponent("rendering.m4a")
        let finalURL = audioURL(for: episode)

        let writer = AudioFileWriter(url: partialURL)
        let total = Double(episode.segments.count)

        do {
            for (index, segment) in episode.segments.enumerated() {
                try Task.checkCancellation()
                let utterance = AVSpeechUtterance(string: segment.text)
                utterance.voice = segment.speaker == 2 ? secondVoice : firstVoice
                utterance.rate = AVSpeechUtteranceDefaultSpeechRate
                // A different pitch keeps the hosts apart when only one voice exists.
                if firstVoice == secondVoice, segment.speaker == 2 {
                    utterance.pitchMultiplier = 0.85
                }
                try await speak(utterance, into: writer)
                try writer.appendSilence(seconds: 0.35)
                progress(Double(index + 1) / total)
            }
            try writer.finish()
            guard writer.hasAudio else { throw PodcastAudioError.renderFailed }
            try fileManager.moveItem(at: partialURL, to: finalURL)
            return finalURL
        } catch {
            synthesizer.stopSpeaking(at: .immediate)
            try? fileManager.removeItem(at: folder)
            throw error
        }
    }

    // MARK: - Private

    private func directory(for episode: PodcastEpisode) -> URL {
        rootDirectory.appendingPathComponent(episode.id.uuidString, isDirectory: true)
    }

    /// Named after the episode title so the shared file reads well for the recipient.
    private func audioURL(for episode: PodcastEpisode) -> URL {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:").union(.newlines)
        var name = episode.title
            .components(separatedBy: invalid)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        if name.isEmpty { name = "Podcast" }
        if name.count > 80 { name = String(name.prefix(80)) }
        return directory(for: episode).appendingPathComponent("\(name).m4a")
    }

    private func speak(_ utterance: AVSpeechUtterance, into writer: AudioFileWriter) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var finished = false
            synthesizer.write(utterance) { buffer in
                guard !finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    finished = true
                    continuation.resume()
                    return
                }
                do {
                    try writer.append(pcm)
                } catch {
                    finished = true
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Picks up to two voices for the language, best quality first, preferring
    /// two different genders so the hosts are easy to tell apart.
    static func voices(for language: String) -> [AVSpeechSynthesisVoice] {
        let prefix = String(language.lowercased().prefix(2))
        let candidates = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix(prefix) }
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { $0.quality.rawValue > $1.quality.rawValue }

        guard let first = candidates.first ?? AVSpeechSynthesisVoice(language: language) else { return [] }
        let second = candidates.first { $0 != first && $0.gender != first.gender && $0.gender != .unspecified }
            ?? candidates.first { $0 != first }
        return [first, second].compactMap { $0 }
    }
}

/// Appends PCM buffers of possibly differing formats to one AAC file.
private final class AudioFileWriter {
    private let url: URL
    private var file: AVAudioFile?
    private var outputFormat: AVAudioFormat?
    private var converters: [String: AVAudioConverter] = [:]
    private(set) var hasAudio = false

    init(url: URL) {
        self.url = url
    }

    func append(_ buffer: AVAudioPCMBuffer) throws {
        let file = try openFile(matching: buffer.format)
        guard let outputFormat else { return }

        if buffer.format == outputFormat {
            try file.write(from: buffer)
        } else {
            try file.write(from: try convert(buffer, to: outputFormat))
        }
        hasAudio = true
    }

    func appendSilence(seconds: Double) throws {
        guard let file, let outputFormat else { return }
        let frames = AVAudioFrameCount(outputFormat.sampleRate * seconds)
        guard let silence = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: frames) else { return }
        silence.frameLength = frames
        // Freshly allocated buffers are zeroed, i.e. silent.
        try file.write(from: silence)
    }

    func finish() throws {
        file = nil  // Closing the AVAudioFile flushes the AAC encoder.
    }

    private func openFile(matching format: AVAudioFormat) throws -> AVAudioFile {
        if let file { return file }
        guard let processing = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: format.sampleRate,
            channels: 1,
            interleaved: false
        ) else { throw PodcastAudioError.renderFailed }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ]
        let newFile = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        file = newFile
        outputFormat = processing
        return newFile
    }

    private func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let key = "\(buffer.format.commonFormat.rawValue)-\(buffer.format.sampleRate)-\(buffer.format.channelCount)"
        let converter: AVAudioConverter
        if let cached = converters[key] {
            converter = cached
        } else {
            guard let made = AVAudioConverter(from: buffer.format, to: format) else {
                throw PodcastAudioError.renderFailed
            }
            converters[key] = made
            converter = made
        }

        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw PodcastAudioError.renderFailed
        }

        var consumed = false
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if let conversionError { throw conversionError }
        return output
    }
}
