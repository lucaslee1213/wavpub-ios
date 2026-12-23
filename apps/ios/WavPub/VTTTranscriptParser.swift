import Foundation

/// Parses WebVTT / SRT into Apple-Music-style lyric lines.
/// RSS captions are sentence-level and can run 12–20 seconds, so long cues are
/// split at natural punctuation and the cue's duration is distributed by
/// spoken-character weight to produce short, readable lyric lines.
enum VTTTranscriptParser {
    private struct Cue {
        let start: Double
        let end: Double
        let text: String
    }

    static func parse(_ raw: String, maxChars: Int = 24) -> [TranscriptLine] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        let blocks = normalized.components(separatedBy: "\n\n")
        var lines: [TranscriptLine] = []
        for block in blocks {
            let rawLines = block.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard let timingIndex = rawLines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timing = rawLines[timingIndex]
            let parts = timing.components(separatedBy: "-->")
            guard parts.count >= 2,
                  let start = parseTime(parts[0]),
                  let end = parseTime(parts[1]),
                  end > start else { continue }
            let textLines = rawLines[(timingIndex + 1)...]
            let cleaned = textLines
                .map(cleanCueText)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let pieces = splitForLyrics(cleaned, maxChars: maxChars)
            guard !pieces.isEmpty else { continue }
            let weights = pieces.map(spokenWeight)
            let totalWeight = max(1, weights.reduce(0, +))
            let totalDuration = end - start
            var cursor = start
            for (index, piece) in pieces.enumerated() {
                let isLast = index == pieces.count - 1
                let pieceDuration = totalDuration * Double(weights[index]) / Double(totalWeight)
                let pieceEnd = isLast ? end : min(end, cursor + max(0.18, pieceDuration))
                let normalizedStart = roundMillis(cursor)
                let normalizedEnd = max(normalizedStart + 0.1, roundMillis(pieceEnd))
                let line = TranscriptLine(start: normalizedStart, end: min(end, normalizedEnd), text: piece, isFinal: true)
                if let previous = lines.last, previous.text == line.text, line.start - previous.end < 0.25 {
                    // Merge duplicate caption roll-up lines.
                    lines[lines.count - 1] = TranscriptLine(start: previous.start, end: max(previous.end, line.end), text: previous.text, isFinal: true)
                } else {
                    lines.append(line)
                }
                cursor = pieceEnd
            }
        }
        return lines.sorted { $0.start < $1.start }
    }

    static func parseTime(_ raw: String) -> Double? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Cue settings can follow the timestamp, e.g. "00:00:01.000 align:start".
        if let space = value.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            value = String(value[..<space])
        }
        value = value.replacingOccurrences(of: ",", with: ".")
        let parts = value.components(separatedBy: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let seconds = Double(parts.last ?? "")
        guard let seconds, seconds.isFinite else { return nil }
        if parts.count == 3 {
            guard let hours = Double(parts[0]), let minutes = Double(parts[1]) else { return nil }
            return hours * 3600 + minutes * 60 + seconds
        }
        guard let minutes = Double(parts[0]) else { return nil }
        return minutes * 60 + seconds
    }

    private static func cleanCueText(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Voice spans in Podcasting 2.0 VTT: <v 说话人 1>text</v>. Keep just the words.
        text = text.replacingOccurrences(of: "<v(?:\\.[^ >]+)?\\s+[^>]*>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "</v>", with: "")
        // Inline word timestamps and styling tags.
        text = text.replacingOccurrences(of: "<\\d{1,2}:\\d{2}(?::\\d{2})?[.,]\\d{1,3}>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = text.strippingHTML()
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits a cue into lyric-length pieces: sentence punctuation first, then
    /// commas/colons, then hard character-count breaks if a fragment is huge.
    static func splitForLyrics(_ text: String, maxChars: Int = 24) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.count <= maxChars { return [trimmed] }

        let sentences = splitAfter(trimmed, delimiters: Set("。！？!?；;…\n"))
        var result: [String] = []
        for sentence in sentences {
            let clean = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            if clean.count <= maxChars {
                result.append(clean)
                continue
            }
            let clauses = splitAfter(clean, delimiters: Set("，,、：:"))
            var buffer = ""
            func flush() {
                let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { result.append(value) }
                buffer = ""
            }
            for clause in clauses {
                let piece = clause.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !piece.isEmpty else { continue }
                if piece.count > maxChars {
                    flush()
                    result.append(contentsOf: hardSplit(piece, maxChars: maxChars))
                } else if buffer.isEmpty {
                    buffer = piece
                } else if buffer.count + piece.count <= maxChars {
                    buffer += piece
                } else {
                    flush()
                    buffer = piece
                }
            }
            flush()
        }
        return result.filter { !$0.isEmpty }
    }

    private static func splitAfter(_ text: String, delimiters: Set<Character>) -> [String] {
        var output: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if delimiters.contains(character) {
                output.append(current)
                current = ""
            }
        }
        if !current.isEmpty { output.append(current) }
        return output
    }

    private static func hardSplit(_ text: String, maxChars: Int) -> [String] {
        var output: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if current.count >= maxChars {
                output.append(current)
                current = ""
            }
        }
        if !current.isEmpty { output.append(current) }
        return output
    }

    private static func spokenWeight(_ text: String) -> Int {
        let ignored = Set("，。！？、；：,.!?;:…—-“”\"‘’'（）()《》<> \t\n".map { Character(String($0)) })
        let count = text.filter { !ignored.contains($0) && !$0.isWhitespace }.count
        return max(1, count)
    }

    private static func roundMillis(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }
}
