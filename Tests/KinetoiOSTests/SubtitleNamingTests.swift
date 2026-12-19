import Foundation
import Testing

// This bundle compiles Sources/Player/Components/SubtitleNaming.swift directly
// (no app host), so SubtitleNaming is visible without importing a module.

/// Normalises subtitle track titles reported by mpv / Jellyfin.
@Suite("SubtitleNaming")
struct SubtitleNamingTests {

    // MARK: clean — rejections

    @Test("clean rejects URLs, API keys and stream-prefixed junk")
    func cleanRejectsUnusableTitles() {
        #expect(SubtitleNaming.clean("https://example.com/sub.srt") == nil)
        #expect(SubtitleNaming.clean("HTTP://EXAMPLE.COM/Sub.srt") == nil)
        #expect(SubtitleNaming.clean("Stream?API_KEY=abc123") == nil)
        #expect(SubtitleNaming.clean("api_key=abc") == nil)
        #expect(SubtitleNaming.clean("stream.subtitle.zh") == nil)
        #expect(SubtitleNaming.clean(nil) == nil)
        #expect(SubtitleNaming.clean("   \n\t ") == nil)
    }

    // MARK: clean — separators and suffixes

    @Test("clean cuts the title at the first separator character")
    func cleanCutsAtSeparators() {
        #expect(SubtitleNaming.clean("简体中文 | ASS") == "简体中文")
        #expect(SubtitleNaming.clean("English/English") == "English")
        #expect(SubtitleNaming.clean("中文\\简体") == "中文")
        #expect(SubtitleNaming.clean("正片£外挂") == "正片")
    }

    @Test("clean drops one known codec suffix and trims again")
    func cleanDropsCodecSuffix() {
        #expect(SubtitleNaming.clean("简体中文 SRT") == "简体中文")
        #expect(SubtitleNaming.clean("Episode 01-ASS") == "Episode 01")
        #expect(SubtitleNaming.clean("English-SRT") == "English")
        #expect(SubtitleNaming.clean("Deutsch-SSA") == "Deutsch")
        #expect(SubtitleNaming.clean("Français-VTT") == "Français")
        #expect(SubtitleNaming.clean(" 简体中文  ") == "简体中文")
    }

    @Test("clean enforces the 32 character cap")
    func cleanEnforcesLengthCap() {
        let atCap = String(repeating: "字", count: 32)
        let overCap = String(repeating: "字", count: 33)
        #expect(SubtitleNaming.clean(atCap) == atCap)
        #expect(SubtitleNaming.clean(overCap) == nil)
    }

    @Test("clean returns nil when the cut leaves nothing behind")
    func cleanEmptyAfterCut() {
        // Leading separator cuts everything away.
        #expect(SubtitleNaming.clean("| 简体中文") == nil)
    }

    // MARK: name

    @Test("name prefers a cleaned title over language fallback")
    func namePrefersTitle() {
        #expect(SubtitleNaming.name(title: "简体中文 SRT", language: "en") == "简体中文")
        #expect(SubtitleNaming.name(title: "  ", language: "zh") == "中文 字幕")
    }

    @Test("name falls back to language name, then to an unnamed placeholder")
    func nameFallsBackToLanguage() {
        #expect(SubtitleNaming.name(title: nil, language: "zh") == "中文 字幕")
        #expect(SubtitleNaming.name(title: nil, language: "CHS") == "中文 字幕")
        #expect(SubtitleNaming.name(title: nil, language: "en") == "英文 字幕")
        #expect(SubtitleNaming.name(title: nil, language: "ja") == "日文 字幕")
        #expect(SubtitleNaming.name(title: nil, language: "ko") == "韩文 字幕")
        #expect(SubtitleNaming.name(title: nil, language: "yue") == "粤语 字幕")
        // A URL-like title is rejected, so the language fallback still wins.
        #expect(SubtitleNaming.name(title: "https://example.com/x.srt", language: "en") == "英文 字幕")
        // Nothing usable at all.
        #expect(SubtitleNaming.name(title: nil, language: nil) == "未命名字幕")
        #expect(SubtitleNaming.name(title: nil, language: "und") == "未命名字幕")
    }

    @Test("languageName maps common codes case-insensitively")
    func languageNameMapping() {
        #expect(SubtitleNaming.languageName("zh-cn") == "中文")
        #expect(SubtitleNaming.languageName("zh-Hans") == "中文")
        #expect(SubtitleNaming.languageName("ZHO") == "中文")
        #expect(SubtitleNaming.languageName("eng") == "英文")
        #expect(SubtitleNaming.languageName("jpn") == "日文")
        #expect(SubtitleNaming.languageName("kor") == "韩文")
        #expect(SubtitleNaming.languageName("yue") == "粤语")
        #expect(SubtitleNaming.languageName("de") == nil)
        #expect(SubtitleNaming.languageName("") == nil)
    }
}
