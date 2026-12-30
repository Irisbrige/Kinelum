import Foundation

nonisolated struct ParsedFilenameMediaSpec: Equatable, Sendable {
  let width: Int?
  let height: Int?
  let videoCodec: String?
  let hdrFormat: String?
  let audioSummary: String?
}

/// 当服务端未探测 `MediaStreams` 时，从文件名提取基础画质、HDR、视频编码与音轨标签作为兜底展示与排序依据。
nonisolated enum MediaFilenameSpecParser {
  private static let separatorSet = CharacterSet(charactersIn: " ._-[](){}+/\\,")

  static func parse(_ fileName: String?) -> ParsedFilenameMediaSpec {
    guard let raw = fileName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return ParsedFilenameMediaSpec(width: nil, height: nil, videoCodec: nil, hdrFormat: nil, audioSummary: nil)
    }

    let lower = raw.lowercased()
    let tokens = lower
      .components(separatedBy: separatorSet)
      .filter { !$0.isEmpty }
    let tokenSet = Set(tokens)

    // 1. 分辨率（优先显式 p/i 标记，避免误匹配片名里的年份或数字如 "2001" / "48 Hours"）
    let resolution: (Int, Int)?
    if tokenSet.contains("2160p") || tokenSet.contains("4k") || tokenSet.contains("uhd") {
      resolution = (3840, 2160)
    } else if tokenSet.contains("1440p") || tokenSet.contains("2k") {
      resolution = (2560, 1440)
    } else if tokenSet.contains("1080p") || tokenSet.contains("1080i") || tokenSet.contains("fhd") {
      resolution = (1920, 1080)
    } else if tokenSet.contains("720p") {
      resolution = (1280, 720)
    } else if tokenSet.contains("480p") || tokenSet.contains("576p") {
      resolution = (720, 480)
    } else {
      resolution = nil
    }

    // 2. HDR 格式
    let hdrFormat: String?
    if lower.contains("hdr10+") || lower.contains("hdr10plus") {
      hdrFormat = "HDR10+"
    } else if tokenSet.contains("dovi") || tokenSet.contains("dv") || containsPattern(lower, #"\bdolby[ ._-]?vision\b"#) {
      hdrFormat = "Dolby Vision"
    } else if tokenSet.contains("hdr10") || tokenSet.contains("hdr") || tokenSet.contains("hlg") {
      hdrFormat = "HDR"
    } else {
      hdrFormat = nil
    }

    // 3. 视频编码
    let videoCodec: String?
    if tokenSet.contains("av1") {
      videoCodec = "AV1"
    } else if tokenSet.contains("hevc") || tokenSet.contains("x265") || tokenSet.contains("h265") || containsPattern(lower, #"\bh\.265\b"#) {
      videoCodec = "HEVC"
    } else if tokenSet.contains("h264") || tokenSet.contains("x264") || tokenSet.contains("avc") || containsPattern(lower, #"\bh\.264\b"#) {
      videoCodec = "H264"
    } else {
      videoCodec = nil
    }

    // 4. 音频摘要
    let audioSummary: String?
    if tokenSet.contains("truehd") && tokenSet.contains("atmos") {
      audioSummary = "TrueHD Atmos"
    } else if tokenSet.contains("atmos") {
      audioSummary = "Atmos"
    } else if tokenSet.contains("truehd") {
      audioSummary = "TrueHD"
    } else if containsPattern(lower, #"\bdts[-_. ]?x\b"#) || lower.contains("dts:x") {
      audioSummary = "DTS:X"
    } else if containsPattern(lower, #"\bdts[-_. ]?hd([-_. ]?ma)?\b"#) {
      audioSummary = "DTS-HD"
    } else if tokenSet.contains("ddp") || tokenSet.contains("eac3") || containsPattern(lower, #"\be[-_.]?ac[-_.]?3\b|\bddp[0-9.]*"#) {
      audioSummary = "EAC3"
    } else if tokenSet.contains("ac3") || containsPattern(lower, #"\bdd5\.1\b"#) {
      audioSummary = "AC3"
    } else if tokenSet.contains("flac") {
      audioSummary = "FLAC"
    } else if tokenSet.contains("aac") {
      audioSummary = "AAC"
    } else {
      audioSummary = nil
    }

    return ParsedFilenameMediaSpec(
      width: resolution?.0,
      height: resolution?.1,
      videoCodec: videoCodec,
      hdrFormat: hdrFormat,
      audioSummary: audioSummary
    )
  }

  private static func containsPattern(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: .regularExpression) != nil
  }
}
