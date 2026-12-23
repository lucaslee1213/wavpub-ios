import Foundation

/// Lightweight HTML → NoteBlock converter for RSS `content:encoded` / show notes.
/// This parser handles both wav.pub `notes_html` and RSS show notes.
enum HTMLNoteParser {
    static func blocks(from html: String) -> [NoteBlock] {
        let cleaned = stripNonContent(html)
        guard !cleaned.isEmpty else { return [] }
        let pattern = #"<(h2|h3|h4|p|li|blockquote)\b[^>]*>([\s\S]*?)</\1>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            let text = plainText(cleaned)
            return text.isEmpty ? [] : [NoteBlock(kind: "paragraph", text: text, level: nil)]
        }
        let ns = cleaned as NSString
        var blocks: [NoteBlock] = []
        for match in regex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges >= 3 else { continue }
            let tag = ns.substring(with: match.range(at: 1)).lowercased()
            var text = plainText(ns.substring(with: match.range(at: 2)))
            if tag == "li" {
                text = text.replacingOccurrences(of: #"^•\s*"#, with: "", options: .regularExpression)
            }
            guard !text.isEmpty else { continue }
            switch tag {
            case "h2", "h3", "h4":
                let level = Int(tag.dropFirst()) ?? 2
                blocks.append(NoteBlock(kind: "heading", text: text, level: level))
            case "li":
                blocks.append(NoteBlock(kind: "listItem", text: text, level: nil))
            case "blockquote":
                blocks.append(NoteBlock(kind: "quote", text: text, level: nil))
            default:
                blocks.append(NoteBlock(kind: "paragraph", text: text, level: nil))
            }
        }
        if blocks.isEmpty {
            let fallback = plainText(cleaned)
            if !fallback.isEmpty {
                blocks.append(NoteBlock(kind: "paragraph", text: fallback, level: nil))
            }
        }
        return blocks
    }

    static func plainText(_ fragment: String) -> String {
        var text = stripNonContent(fragment)
        // Keep the visible label inside timestamp/action buttons.
        text = text.replacingOccurrences(of: #"<button\b[^>]*>([\s\S]*?)</button>"#, with: " $1 ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"</(p|div|h[1-6]|li|blockquote|tr|section)>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<li\b[^>]*>"#, with: "\n• ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        text = decodeEntities(text)
        text = text.replacingOccurrences(of: #"[ \t\f\v\u{00a0}]+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #" *\n *"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\n{2,}"#, with: "\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripNonContent(_ html: String) -> String {
        var text = html
        for pattern in [#"<script[\s\S]*?</script>"#, #"<style[\s\S]*?</style>"#, #"<svg[\s\S]*?</svg>"#] {
            text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return text
    }

    private static func decodeEntities(_ input: String) -> String {
        var text = input
        let named: [String: String] = [
            "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
            "mdash": "—", "ndash": "–", "hellip": "…", "ldquo": "“", "rdquo": "”",
            "lsquo": "‘", "rsquo": "’", "middot": "·", "bull": "•", "times": "×",
            "copy": "©", "reg": "®", "trade": "™", "rarr": "→", "larr": "←",
        ]
        for (name, value) in named {
            text = text.replacingOccurrences(of: "&\(name);", with: value, options: .caseInsensitive)
        }
        text = decodeNumericEntities(text, pattern: #"&#x([0-9a-fA-F]+);"#, radix: 16)
        text = decodeNumericEntities(text, pattern: #"&#(\d+);"#, radix: 10)
        return text
    }

    private static func decodeNumericEntities(_ input: String, pattern: String, radix: Int) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        var output = input
        for match in matches.reversed() where match.numberOfRanges >= 2 {
            let raw = ns.substring(with: match.range(at: 1))
            guard let code = Int(raw, radix: radix), let scalar = UnicodeScalar(code) else { continue }
            if let range = Range(match.range, in: output) {
                output.replaceSubrange(range, with: String(Character(scalar)))
            }
        }
        return output
    }
}
