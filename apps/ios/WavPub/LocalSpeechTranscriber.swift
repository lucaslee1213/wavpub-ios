import Foundation
import AVFoundation
import Speech
import CoreMedia

enum LocalSpeechError: LocalizedError {
    case unavailable
    case unsupportedLocale
    case noAudioFormat
    case noConverter
    case emptyAudio

    var errorDescription: String? {
        switch self {
        case .unavailable: return "此设备暂不支持系统本机语音转写（iOS 模拟器不提供 SpeechTranscriber，请使用 iOS 26+ 真机）"
        case .unsupportedLocale: return "系统本机语音模型暂不支持中文（zh-CN）"
        case .noAudioFormat: return "无法准备本机语音模型所需的音频格式"
        case .noConverter: return "无法创建音频转换器"
        case .emptyAudio: return "音频内容为空，无法转写"
        }
    }
}

/// Bounded async channel used to apply back-pressure to the audio reader.
private actor AsyncChannel<Element> {
    private var buffer: [Element] = []
    private var receivers: [CheckedContinuation<Element?, Never>] = []
    private var senders: [CheckedContinuation<Void, Never>] = []
    private var finished = false
    private let capacity: Int

    init(capacity: Int = 8) { self.capacity = capacity }

    func send(_ element: Element) async {
        if !receivers.isEmpty {
            let receiver = receivers.removeFirst()
            receiver.resume(returning: element)
            return
        }
        while buffer.count >= capacity, !finished {
            await withCheckedContinuation { continuation in
                senders.append(continuation)
            }
        }
        if finished { return }
        buffer.append(element)
    }

    func finish() {
        finished = true
        senders.forEach { $0.resume() }
        senders.removeAll()
        receivers.forEach { $0.resume(returning: nil) }
        receivers.removeAll()
        if buffer.isEmpty { return }
    }

    func next() async -> Element? {
        if !buffer.isEmpty {
            let element = buffer.removeFirst()
            if !senders.isEmpty {
                let sender = senders.removeFirst()
                sender.resume()
            }
            return element
        }
        if finished { return nil }
        return await withCheckedContinuation { continuation in
            receivers.append(continuation)
        }
    }
}

/// On-device progressive transcription using Apple's SpeechAnalyzer +
/// SpeechTranscriber (iOS 26+). Audio is read from the cached file in chunks and
/// results are emitted as they finalize, so lyrics can appear while the episode
/// plays. No audio ever leaves the device.
final class LocalSpeechTranscriber {
    static let shared = LocalSpeechTranscriber()

    struct Callbacks {
        var onStatus: @MainActor (String) -> Void
        var onLines: @MainActor ([TranscriptLine], String?) -> Void
    }

    func transcribe(
        audioURL: URL,
        startAt: Double,
        callbacks: Callbacks
    ) async throws -> [TranscriptLine] {
        guard SpeechTranscriber.isAvailable else { throw LocalSpeechError.unavailable }
        let target = Locale(identifier: "zh-CN")
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: target) else {
            throw LocalSpeechError.unsupportedLocale
        }
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange]
        )

        await callbacks.onStatus("正在准备本机语音模型…")
        _ = try? await AssetInventory.reserve(locale: locale)
        // Asset installation can fail transiently (network hiccup, quota race);
        // retry once before giving up.
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                await callbacks.onStatus("正在下载本机语音模型（仅需一次）…")
                try await request.downloadAndInstall()
            }
        } catch {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if let retry = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                await callbacks.onStatus("正在下载本机语音模型（仅需一次）…")
                try await retry.downloadAndInstall()
            } else {
                throw error
            }
        }
        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw LocalSpeechError.noAudioFormat
        }

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: audioURL)
        } catch {
            throw LocalSpeechError.emptyAudio
        }
        let sourceFormat = file.processingFormat
        let sampleRate = sourceFormat.sampleRate
        guard sampleRate > 0, file.length > 0 else { throw LocalSpeechError.emptyAudio }
        guard let converter = AVAudioConverter(from: sourceFormat, to: analyzerFormat) else {
            throw LocalSpeechError.noConverter
        }
        let totalSeconds = Double(file.length) / sampleRate
        let clampedStart = max(0, min(startAt, max(0, totalSeconds - 0.5)))
        let startFrame = AVAudioFramePosition(clampedStart * sampleRate)
        file.framePosition = startFrame
        let offset = Double(startFrame) / sampleRate

        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: .init(priority: .userInitiated, modelRetention: .lingering)
        )
        try? await analyzer.prepareToAnalyze(in: analyzerFormat)

        let channel = AsyncChannel<AnalyzerInput>(capacity: 8)
        let inputStream = AsyncStream<AnalyzerInput> { continuation in
            let pump = Task {
                while let element = await channel.next() {
                    continuation.yield(element)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in pump.cancel() }
        }

        let callbacksRef = callbacks
        let resultsTask = Task<[TranscriptLine], Error> {
            var finalized: [TranscriptLine] = []
            do {
                for try await result in transcriber.results {
                    if Task.isCancelled { break }
                    let text = String(result.text.characters).trimmed
                    if result.isFinal {
                        let relativeStart = max(0, result.range.start.seconds)
                        let relativeEnd = max(relativeStart + 0.2, result.range.end.seconds)
                        let absStart = relativeStart + offset
                        let absEnd = relativeEnd + offset
                        // Replace any previously emitted lines that overlap this final range.
                        finalized.removeAll { line in
                            let mid = (line.start + line.end) / 2
                            return mid >= absStart - 0.05 && mid < absEnd + 0.05
                        }
                        let newLines = Self.lyricLines(text: text, start: absStart, end: absEnd)
                        finalized.append(contentsOf: newLines)
                        finalized.sort { $0.start < $1.start }
                        await callbacksRef.onLines(finalized, nil)
                    } else if !text.isEmpty {
                        await callbacksRef.onLines(finalized, text)
                    }
                }
            } catch {
                if Task.isCancelled { return finalized }
                throw error
            }
            await callbacksRef.onLines(finalized, nil)
            return finalized
        }

        // Reader task: sequential decoding via AVAudioFile + AVAudioConverter.
        let feedTask = Task<Void, Error> {
            var sentFrames: Int64 = 0
            let timeScale = CMTimeScale(max(1, Int(analyzerFormat.sampleRate.rounded())))
            let framesPerChunk: AVAudioFrameCount = 4096
            let outputCapacity: AVAudioFrameCount = 8192

            func convert(_ input: AVAudioPCMBuffer?, endOfStream: Bool) throws -> [AVAudioPCMBuffer] {
                var pendingInput = input
                var produced: [AVAudioPCMBuffer] = []
                var attempts = 0
                while attempts < 12 {
                    attempts += 1
                    guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: analyzerFormat, frameCapacity: outputCapacity) else { break }
                    var conversionError: NSError?
                    let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                        if let buffer = pendingInput {
                            pendingInput = nil
                            outStatus.pointee = .haveData
                            return buffer
                        }
                        outStatus.pointee = endOfStream ? .endOfStream : .noDataNow
                        return nil
                    }
                    if let conversionError { throw conversionError }
                    if outputBuffer.frameLength > 0 { produced.append(outputBuffer) }
                    if endOfStream {
                        if status == .endOfStream || status == .error { break }
                        if outputBuffer.frameLength == 0 { break }
                    } else {
                        // If the converter filled the output before we supplied any input,
                        // loop again so the current input buffer is not dropped.
                        if pendingInput != nil { continue }
                        break
                    }
                }
                return produced
            }

            while !Task.isCancelled {
                guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: framesPerChunk) else { break }
                do {
                    try file.read(into: inputBuffer, frameCount: framesPerChunk)
                } catch {
                    break
                }
                if inputBuffer.frameLength == 0 { break }
                for outputBuffer in try convert(inputBuffer, endOfStream: false) {
                    let startTime = CMTime(value: sentFrames, timescale: timeScale)
                    let wrapped = AnalyzerInput(buffer: outputBuffer, bufferStartTime: startTime)
                    await channel.send(wrapped)
                    sentFrames += Int64(outputBuffer.frameLength)
                }
            }
            // Flush resampler buffers at end of file so the tail is not lost.
            if !Task.isCancelled {
                for outputBuffer in try convert(nil, endOfStream: true) {
                    let startTime = CMTime(value: sentFrames, timescale: timeScale)
                    let wrapped = AnalyzerInput(buffer: outputBuffer, bufferStartTime: startTime)
                    await channel.send(wrapped)
                    sentFrames += Int64(outputBuffer.frameLength)
                }
            }
            await channel.finish()
        }

        do {
            try await analyzer.start(inputSequence: inputStream)
            await callbacks.onStatus("正在本机听写…")
            try await feedTask.value
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            let lines = try await resultsTask.value
            return lines
        } catch {
            feedTask.cancel()
            resultsTask.cancel()
            await analyzer.cancelAndFinishNow()
            await channel.finish()
            throw error
        }
    }

    static func lyricLines(text: String, start: Double, end: Double) -> [TranscriptLine] {
        let pieces = VTTTranscriptParser.splitForLyrics(text, maxChars: 22)
        guard !pieces.isEmpty else { return [] }
        let weights = pieces.map { piece -> Int in
            max(1, piece.filter { !$0.isWhitespace && !"，。！？、；：,.!?;:…".contains($0) }.count)
        }
        let totalWeight = max(1, weights.reduce(0, +))
        let duration = max(0.4, end - start)
        var cursor = start
        var lines: [TranscriptLine] = []
        for (index, piece) in pieces.enumerated() {
            let isLast = index == pieces.count - 1
            let pieceDuration = duration * Double(weights[index]) / Double(totalWeight)
            let pieceEnd = isLast ? end : min(end, cursor + max(0.25, pieceDuration))
            lines.append(TranscriptLine(start: round(cursor), end: round(max(cursor + 0.1, pieceEnd)), text: piece, isFinal: true))
            cursor = pieceEnd
        }
        return lines
    }

    private static func round(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }
}
