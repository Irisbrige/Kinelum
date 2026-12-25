import Foundation
import OlyPlaybackModel
@testable import OlyTheater
import Testing

struct ExternalSubtitleParserTests {
  @Test func parsesASSSubtitlesStrippingOverrideTagsAndVectorDrawings() throws {
    let ass = """
    [Script Info]
    Title: Demo

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:01.00,0:00:04.50,Default,,0,0,0,,{\\an8\\pos(640,100)}Line One\\NLine Two
    Dialogue: 0,0:00:05.00,0:00:06.00,Sign,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100 0 100{\\p0}
    Dialogue: 0,0:00:07.00,0:00:09.25,Default,,0,0,0,,Hello, world!
    """

    let cues = try ExternalSubtitleParser.parse(text: ass, formatHint: "ass")
    #expect(cues.count == 2)
    #expect(cues[0].startTime == 1.0)
    #expect(cues[0].endTime == 4.5)
    #expect(cues[0].text == "Line One\nLine Two")
    #expect(cues[1].text == "Hello, world!")

    // 时间偏移验证（+0.5s 表示字幕推迟 0.5s 出现）
    let timeline = SubtitleTimeline(cues: cues)
    #expect(timeline.activeCues(at: 1.2, offset: 0).first?.text == "Line One\nLine Two")
    #expect(timeline.activeCues(at: 1.2, offset: 0.5).isEmpty)
    #expect(timeline.activeCues(at: 1.6, offset: 0.5).first?.text == "Line One\nLine Two")
  }

  @Test func parsesSRTAndWebVTTViaUnifiedEntryPoint() throws {
    let srt = """
    1
    00:00:01,000 --> 00:00:03,000
    <i>First line</i>
    """
    let srtCues = try ExternalSubtitleParser.parse(data: Data(srt.utf8), formatHint: "srt")
    #expect(srtCues.count == 1)
    #expect(srtCues[0].text == "First line")

    let vtt = """
    WEBVTT

    00:00:02.000 --> 00:00:04.000
    Second cue
    """
    let vttCues = try ExternalSubtitleParser.parse(data: Data(vtt.utf8), formatHint: "vtt")
    #expect(vttCues.count == 1)
    #expect(vttCues[0].text == "Second cue")
  }

  @Test func normalizesTrackLanguageCodesAndMatchesFamilies() {
    #expect(ExternalSubtitleParser.canonicalLanguageKey(code: "zho", title: "Chinese (Simplified)") == "zh-hans")
    #expect(ExternalSubtitleParser.canonicalLanguageKey(code: "chi", title: "繁體中文") == "zh-hant")
    #expect(ExternalSubtitleParser.canonicalLanguageKey(code: "eng", title: nil) == "en")
    #expect(ExternalSubtitleParser.canonicalLanguageKey(code: "jpn", title: "Japanese") == "ja")

    #expect(ExternalSubtitleParser.languageMatches(preferred: "zh-hans", candidate: "zh-hans") == 2)
    #expect(ExternalSubtitleParser.languageMatches(preferred: "zh-hans", candidate: "zh") == 1)
    #expect(ExternalSubtitleParser.languageMatches(preferred: "en", candidate: "ja") == 0)
  }
}
