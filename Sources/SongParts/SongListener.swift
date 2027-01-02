import AVFoundation
import Foundation
import Speech

/// Apple's speech recognition on this Mac. Nothing leaves it.
public enum SongListener {
    public enum Trouble: Error { case notHere }
    /// Whether the system already has what it needs for a language. If not, macOS itself would have to download it.
    public static func isInstalled(_ locale: Locale) async -> Bool {
        guard let it = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return false }
        return await AssetInventory.status(forModules: [ear(it)]) == .installed
    }

    /// Every app has to ask macOS for a language by itself, once, also when the Mac has it already. Until then the status is only
    /// "supported", and nothing can be heard. If the Mac doesn't have Apple's free model yet, macOS fetches it.
    private static func prepare(_ locale: Locale) async throws {
        if await isInstalled(locale) { return }
        guard let it = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw Trouble.notHere }
        try await AssetInventory.reserve(locale: it)
        if await isInstalled(locale) { return }
        try await AssetInventory.assetInstallationRequest(supporting: [ear(it)])?.downloadAndInstall()
        guard await isInstalled(locale) else { throw Trouble.notHere }
    }
    private static func ear(_ it: Locale) -> SpeechTranscriber { SpeechTranscriber(locale: it, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence]) }

    /// `sound` is one channel at 44.1 kHz.
    public static func hear(_ sound: [Float], locale: Locale = Locale(identifier: "en-US")) async throws -> [SungWords.Word] {
        try await prepare(locale)
        guard let it = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw Trouble.notHere }
        let ear = ear(it)
        guard let goal = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [ear]),
              let from = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1), let converter = AVAudioConverter(from: from, to: goal) else { throw Trouble.notHere }
        let analyzer = SpeechAnalyzer(modules: [ear])
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let collect = Task {
            var words: [SungWords.Word] = []
            for try await result in ear.results where !result.text.characters.isEmpty {
                for run in result.text.runs {
                    guard let range = run.audioTimeRange else { continue }
                    let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespaces)
                    if !text.isEmpty { words.append(.init(text: text, start: range.start.seconds, end: range.end.seconds, sure: run.transcriptionConfidence ?? 0)) }
                }
            }
            return words
        }
        func listen() async throws -> [SungWords.Word] {
            try await analyzer.start(inputSequence: stream)
            let size = 44100
            for start in stride(from: 0, to: sound.count, by: size) {
                try Task.checkCancellation()
                let n = min(size, sound.count - start)
                guard let a = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(n)), let b = AVAudioPCMBuffer(pcmFormat: goal, frameCapacity: AVAudioFrameCount(Double(n) * goal.sampleRate / 44100) + 64) else { continue }
                a.frameLength = AVAudioFrameCount(n)
                sound.withUnsafeBufferPointer { a.floatChannelData![0].update(from: $0.baseAddress! + start, count: n) }
                nonisolated(unsafe) var given = false
                nonisolated(unsafe) let piece = a
                converter.convert(to: b, error: nil) { _, status in
                    if given { status.pointee = .noDataNow; return nil }
                    given = true; status.pointee = .haveData; return piece
                }
                if b.frameLength > 0 { feed.yield(AnalyzerInput(buffer: b)) }
            }
            feed.finish()
            try Task.checkCancellation()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await collect.value
        }
        do { return try await withTaskCancellationHandler { try await listen() } onCancel: { collect.cancel(); feed.finish() } } catch {
            collect.cancel(); feed.finish()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }
}
