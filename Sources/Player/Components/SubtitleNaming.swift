import MPVUI


/// mpv often reports a subtitle track's title as the file URL it was loaded
/// from, and Jellyfin titles carry release-group noise — both are unusable in a
/// picker, so names are normalised here.
enum SubtitleNaming {
    private static let separators: [Character] = ["£", "|", "/", "\\"]

    static func name(title: String?, language code: String?) -> String {
        if let cleaned = clean(title) { return cleaned }
        if let code, let mapped = languageName(code) { return "\(mapped) 字幕" }
        return "未命名字幕"
    }

    static func clean(_ raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }

        let lower = text.lowercased()
        if lower.contains("://") || lower.contains("api_key") || lower.hasPrefix("stream.") { return nil }

        if let cut = text.firstIndex(where: { separators.contains($0) }) {
            text = String(text[..<cut])
        }

        for suffix in ["-ASS", "-SRT", "-SSA", "-VTT", " ASS", " SRT"] where text.uppercased().hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
        }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 32 else { return nil }
        return text
    }

    static func languageName(_ code: String) -> String? {
        switch code.lowercased() {
        case "zh", "chi", "zho", "chs", "cht", "zh-cn", "zh-hans", "zh-hant": return "中文"
        case "en", "eng": return "英文"
        case "ja", "jpn": return "日文"
        case "ko", "kor": return "韩文"
        case "yue": return "粤语"
        default: return nil
        }
    }
}

extension MPVMediaTrack {
    var displayLabel: String {
        let name = title.map { SubtitleNaming.clean($0) ?? $0 } ?? language ?? "轨道 \(mpvID)"
        return "\(name) (\(codec ?? "unknown"))"
    }
}
