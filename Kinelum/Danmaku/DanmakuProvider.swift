import Foundation

/// 弹幕源统一协议（屏蔽 KinelumRelay / 未来直连兼容源 / 本地文件差异）
nonisolated protocol DanmakuProvider: Sendable {
  func match(
    fileName: String,
    fileSizeBytes: Int64?,
    durationSeconds: TimeInterval?
  ) async throws -> [DanmakuMatchCandidate]

  func searchSeries(keyword: String) async throws -> [DanmakuSeries]

  func fetchSeriesDetail(animeID: Int) async throws -> DanmakuSeriesDetail

  func fetchComments(
    commentID: Int,
    animeID: Int?,
    animeTitle: String?,
    episodeTitle: String?,
    sourceTag: String?
  ) async throws -> DanmakuCommentPackage
}
