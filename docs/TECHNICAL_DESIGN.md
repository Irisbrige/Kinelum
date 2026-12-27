# OlyTheater 技术架构设计文档

| 属性 | 内容 |
| --- | --- |
| 产品名称 | **OlyTheater**（`com.irisbrige.OlyTheater`） |
| 关联文档 | [PRODUCT_DESIGN.md](PRODUCT_DESIGN.md)、[OlyPlaybackCore AGENTS.md](../../OlyPlaybackCore/AGENTS.md) |
| 平台与语言 | macOS 26.0+ 首发（工程预置 iOS / iPadOS / visionOS）、Swift 6（`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` + `MemberImportVisibility`） |
| 核心依赖 | 本地 SwiftPM 包 `../OlyPlaybackCore`（`OlyPlaybackCore` + `OlyPlaybackModel`）、系统框架 `SwiftUI` / `SwiftData` / `CryptoKit` / `Security` |
| 文档版本 | v1.0（V1.0 落地基线：TMDB 完整目录 + 多 Emby 播放源聚合 + App 内 AES-GCM 加密保险库） |

---

## 1. 总体分层架构

`OlyTheater` 严格执行 **“目录层（Catalog）— 播放源层（Sources）— 播放编排层（Playback）— 持久化与安全层（Persistence & Security）”** 四层单向依赖架构：

```text
┌─────────────────────────────────────────────────────────────────────────┐
│                             Views (SwiftUI)                             │
│  HomeView · DiscoverView · MediaDetailView · SourcePicker · PlayerView  │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ 读取 @Observable / 调用语义方法
┌────────────────────────────────────▼────────────────────────────────────┐
│                       Application / Feature Layer                       │
│  CatalogCoordinator · SourceAggregator · TheaterPlaybackSession         │
└──────────┬─────────────────────────┬─────────────────────────┬──────────┘
           │                         │                         │
           ▼                         ▼                         ▼
┌─────────────────────┐   ┌─────────────────────┐   ┌─────────────────────┐
│   Catalog Layer     │   │    Sources Layer    │   │   OlyPlaybackCore   │
│  • CatalogProvider  │   │ • MediaSourceProvider│  │  (共享 SwiftPM 包)   │
│  • RelayClient      │   │ • EmbySourceProvider│   │  • HybridEngine     │
│  • CatalogCache     │   │ • (预留 Jellyfin等) │   │  • PlaybackSource   │
└──────────┬──────────┘   └──────────┬──────────┘   └─────────────────────┘
           │                         │
           └────────────┬────────────┘
                        ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                    Persistence & Security Layer                         │
│  SwiftData (SourceRecord / WatchProgress / Watchlist / CatalogCache)    │
│  CredentialVault (CryptoKit AES-256-GCM + Data Protection Keychain)     │
└─────────────────────────────────────────────────────────────────────────┘
```

### 关键架构红线
1. **统一身份键**：全系统仅通过 `CanonicalMediaID`（`tmdb:movie:<id>` / `tmdb:tv:<id>`）串联目录、多源解析、观看进度与收藏。
2. **协议隔离**：`Views/` 与 `SourceAggregator` 只能看到 `MediaSourceProvider`、`ResolvedStream`、`PlaybackTicket`，**绝不直接导入或引用 Emby 专有 DTO**。
3. **并发隔离**：网络请求、JSON 解码、图片下采样、AES-GCM 加解密全部运行在 `nonisolated` 或独立 `actor` 上；`@MainActor` 仅用于 SwiftUI 状态更新与 `OlyPlaybackCore` 引擎调用。

---

## 2. 推荐目录结构

```text
OlyTheater/
├── App/
│   ├── OlyTheaterApp.swift              # App 入口、ModelContainer、主窗口与 Settings 场景
│   └── AppContainer.swift               # 依赖注入容器（Catalog / SourceRegistry / Vault / Store）
├── Domain/
│   ├── CanonicalMediaID.swift           # 统一影视身份（movie / tv + external IDs）
│   ├── CatalogModels.swift              # MediaSummary / MediaDetail / SeasonDetail / EpisodeDetail / Person
│   ├── SourceModels.swift               # MediaSourceKind / MediaSourceConfig / ResolvedStream / PlaybackTicket
│   └── WatchModels.swift                # 观看进度、想看、本片/本剧偏好源
├── Catalog/
│   ├── CatalogProvider.swift            # 目录层统一协议（预留 Trakt / 豆瓣扩展）
│   ├── Relay/
│   │   ├── RelayConfiguration.swift     # 官方 KinelumRelay 端点与签名版本配置（无 TMDB Key）
│   │   ├── RelayRequestSigner.swift     # HMAC-SHA256 防重放签名 + 时钟偏移自动校准
│   │   ├── RelayCatalogClient.swift     # actor：目录请求、语言回退、限流退避与本地缓存
│   │   ├── TMDBDTOs.swift               # TMDB v3 JSON 解码模型
│   │   └── RelayCatalogProvider.swift   # CatalogProvider 的 Relay 实现
│   └── ImageCache/
│       └── PosterImageLoader.swift      # 内存 NSCache + 磁盘下采样缓存（仅请求白名单尺寸）
├── Sources/
│   ├── MediaSourceProvider.swift        # 播放源统一协议（所有协议必须实现）
│   ├── MediaSourceRegistry.swift        # 协议注册表（按 MediaSourceKind 路由到具体 Provider）
│   ├── SourceAggregator.swift           # actor：多源并发解析、超时隔离、排序与去重
│   └── Emby/
│       ├── EmbyAPIClient.swift          # actor：Emby REST API 封装（认证、查询、PlaybackInfo、进度上报）
│       ├── EmbyDTOs.swift               # Emby Items / MediaSources / MediaStreams / UserData DTO
│       └── EmbySourceProvider.swift     # MediaSourceProvider 的 Emby 实现
├── Security/
│   ├── MasterKeyStore.swift             # Data Protection Keychain 读写 256-bit 对称主密钥
│   ├── CredentialVault.swift            # actor：CryptoKit AES-256-GCM 加解密与版本封装
│   └── MediaSourceSecret.swift          # 敏感凭据 Codable 结构（严禁明文打印）
├── Persistence/
│   ├── PersistenceStore.swift           # SwiftData Schema 与 ModelContainer 装配
│   ├── MediaSourceRecord.swift          # @Model：数据源非敏感配置 + encryptedSecretBlob
│   ├── WatchProgressRecord.swift        # @Model：按 CanonicalMediaID 聚合的跨源观看进度
│   ├── WatchlistRecord.swift            # @Model：收藏/想看与本片偏好源记录
│   ├── SourcePlayableIndexRecord.swift  # @Model：可选轻量可播索引（sourceID + canonicalID）
│   └── TheaterStore.swift               # 数据访问层封装
├── Playback/
│   ├── TheaterPlaybackSession.swift     # @Observable @MainActor：封装 OlyPlaybackCore + 切源/选集/连播/进度上报
│   ├── TheaterVideoSurface.swift        # NSViewRepresentable + PlaybackInteractiveView 协议绑定
│   └── PlaybackCoreLocalization.swift   # OlyPlaybackModel 错误与旋转文案本地化扩展
├── System/
│   ├── SleepAssertionManager.swift      # IOKit 防休眠断言
│   ├── NowPlayingBridge.swift           # 媒体键与 Now Playing
│   └── TheaterCommands.swift            # 菜单栏与快捷键命令
├── Views/
│   ├── Navigation/                      # MainSplitView / Sidebar
│   ├── Discover/                        # HomeView / HeroBanner / ContinueWatchingRow / DiscoverGridView
│   ├── Detail/                          # MovieDetailView / TVDetailView / SourcePickerSection / PersonDetailView
│   ├── Search/                          # GlobalSearchView
│   ├── Sources/                         # SourcesManagementView / AddSourceWizardView / EmbyBrowseView
│   ├── Player/                          # TheaterPlayerView / FloatingOSC / SourceSwitchPopover / EpisodeDrawer
│   └── Settings/                        # SettingsWindowView
└── Localization/                        # AppLanguage / L10n / Localizable.xcstrings
```

---

## 3. 核心领域模型与协议设计

### 3.1 统一影视身份（`CanonicalMediaID`）

```swift
public nonisolated enum MediaKind: String, Codable, Sendable {
  case movie
  case tv
}

public nonisolated struct CanonicalMediaID: Hashable, Codable, Sendable {
  public let kind: MediaKind
  public let tmdbID: Int

  /// 持久化主键格式："tmdb:movie:693134" 或 "tmdb:tv:1399"
  public var storageKey: String {
    "tmdb:\(kind.rawValue):\(tmdbID)"
  }
}

public nonisolated struct MediaLookupContext: Sendable {
  public let canonicalID: CanonicalMediaID
  public let imdbID: String?
  public let title: String
  public let originalTitle: String?
  public let releaseYear: Int?
}
```

### 3.2 播放源统一协议（`MediaSourceProvider`）

```swift
public nonisolated enum MediaSourceKind: String, Codable, CaseIterable, Sendable {
  case emby
  // V1.5+ 预留枚举，新增协议只需实现 MediaSourceProvider 并在 MediaSourceRegistry 注册
  // case jellyfin
  // case plex
  // case webdav
  // case smb
}

public nonisolated struct MediaSourceConfig: Identifiable, Hashable, Sendable {
  public let id: UUID
  public let kind: MediaSourceKind
  public let displayName: String
  public let baseURL: URL
  public let isEnabled: Bool
  public let priority: Int                 // 数值越小优先级越高（用于多源排序）
  public let syncWatchProgress: Bool
  public let enablePlayableIndex: Bool
  public let includedLibraryIDs: [String]  // 空数组表示全部库
}

public nonisolated struct ResolvedStream: Identifiable, Hashable, Sendable {
  public let id: String                    // "\(sourceID.uuidString):\(remoteItemID):\(mediaSourceID)"
  public let sourceID: UUID
  public let sourceName: String
  public let sourceKind: MediaSourceKind
  public let remoteItemID: String
  public let mediaSourceID: String
  public let displayLabel: String          // 文件名或版本标签，如 "2160p Remux"
  public let container: String?            // "mkv" / "mp4"
  public let width: Int?
  public let height: Int?
  public let videoCodec: String?           // "HEVC" / "H264" / "AV1"
  public let hdrFormat: String?            // "Dolby Vision" / "HDR10" / nil
  public let audioSummary: String?         // "TrueHD Atmos 7.1"
  public let bitRate: Int64?
  public let fileSizeBytes: Int64?
  public let latencyMs: Int?
}

public nonisolated struct ExternalSubtitleOption: Identifiable, Hashable, Sendable {
  public let id: String
  public let title: String
  public let languageCode: String?
  public let url: URL
  public let httpHeaders: [String: String]
  public let format: String                // "srt" / "vtt" / "ass"
}

/// 可直接交给 OlyPlaybackCore 的起播票据
public nonisolated struct PlaybackTicket: Sendable {
  public let stream: ResolvedStream
  public let playbackSource: PlaybackSource       // 直接来自 OlyPlaybackModel
  public let externalSubtitles: [ExternalSubtitleOption]
  public let introRange: ClosedRange<TimeInterval>?
  public let creditsStart: TimeInterval?
  public let playSessionID: String?               // 供 Emby 进度上报关联
}

public protocol MediaSourceProvider: Sendable {
  var kind: MediaSourceKind { get }

  func testConnection(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> SourceConnectionInfo

  func resolveMovieStreams(
    context: MediaLookupContext,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream]

  func resolveEpisodeStreams(
    context: MediaLookupContext,
    season: Int,
    episode: Int,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [ResolvedStream]

  func buildPlaybackTicket(
    for stream: ResolvedStream,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> PlaybackTicket

  func reportPlaybackProgress(
    _ report: PlaybackProgressReport,
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async

  func fetchContinueWatching(
    config: MediaSourceConfig,
    secret: MediaSourceSecret
  ) async throws -> [RemoteProgressItem]
}
```

---

## 4. 影视目录层与 `KinelumRelay` 对接设计

`KinelumRelay` 作为已部署的官方边缘中转与缓存服务（协议细节见 [KinelumRelay CLIENT_INTEGRATION.md](../../KinelumRelay/docs/CLIENT_INTEGRATION.md)），承接 `OlyTheater` 全部影视目录与海报请求。**客户端不再内置、也不要求用户输入或存储任何 TMDB API Key**，显著简化设置与安全面。

### 4.1 统一 Relay 接入配置（`RelayConfiguration`）

```swift
public nonisolated struct RelayConfiguration: Sendable {
  /// 官方部署的 KinelumRelay 根地址，例如 https://relay.olytheater.xxx
  public let baseURL: URL
  /// 当前客户端使用的签名密钥版本（对应 X-Kinelum-Key-Id，如 "v1"）
  public let signingKeyID: String
  /// 客户端签名密钥字节（仅用于向 Relay 鉴权，非 TMDB Key）
  public let signingSecret: Data
}
```

- API 路径统一请求 `{baseURL}/v1/tmdb/*`；
- 海报与剧照路径统一请求 `{baseURL}/v1/img/{size}/{file}`；
- 健康检查与时钟探测路径为 `{baseURL}/health`。

### 4.2 防重放签名与时钟自校准（`RelayRequestSigner`）
- **适用范围**：全部 `/v1/tmdb/*` 与 `/v1/img/*` 请求。
- **签名头**：每次请求注入 `X-Kinelum-Key-Id`、`X-Kinelum-Timestamp`、`X-Kinelum-Nonce`（单次随机 UUIDv4）、`X-Kinelum-Client-Id`（安装级持久 UUID，存 Keychain）与 `X-Kinelum-Signature`（Base64URL 无填充 `HMAC-SHA256`）。
- **时钟偏移恢复**：若服务端返回 `401` 且错误码为 `ERR_TIMESTAMP_EXPIRED`，读取响应体 `error.serverTime`（或响应头 `X-Kinelum-Server-Time`）更新内存中的 `clockOffsetSeconds`，**使用全新 Nonce 重新签名并静默重试 1 次**。
- **语言与图片尺寸收敛（配合服务端高缓存命中率）**：
  - 语言参数统一归一为标准码（`zh-CN` / `zh-TW` / `en-US` 等），与服务端分桶规则一致；
  - `PosterImageLoader` 严格仅请求白名单尺寸（头像 `w185`、海报墙 `w342`、详情海报 `w500`、分集剧照 `w780`、Hero 背景 `w1280`），禁止请求 `original`，并在本地维护内存 + 磁盘多级缓存（默认上限 `2 GB`）。
- **合规署名**：在“设置 → 关于”页面固定展示 TMDB 官方 Logo 与合规声明。

---

## 5. 多播放源并发聚合引擎（`SourceAggregator`）

当用户打开电影详情页或点击某集“选择播放源”时，`SourceAggregator` 负责并发调度所有已启用源并实时流出结果，避免慢源拖垮体验：

```swift
public nonisolated struct SourceResolutionSnapshot: Sendable {
  public let streams: [ResolvedStream]                 // 已按推荐规则排序的所有可用线路
  public let sourceStates: [UUID: SourceQueryState]    // .loading / .found(Int) / .notFound / .failed(String)
  public let isFinished: Bool
}
```

### 4.1 并发与超时策略
1. 通过 `AsyncStream<SourceResolutionSnapshot>` 向上层 ViewModel **增量推送**结果：
   - 初始立即推送全部已启用源的 `.loading` 状态；
   - 使用 `withTaskGroup` 为每个已启用源创建独立子任务（单源硬超时 `5s`）；
   - **每当任意一个源返回结果**，立即合并进 `streams`、重新排序并 yield 新快照——最快返回的那台 Emby 服务器会在 `< 300ms` 内点亮“播放”按钮。
2. **多源排序权重函数**：
   1. 用户在本片/本剧手动锁定或上次成功播放的 `sourceID`（若本次命中）；
   2. 用户在播放源设置中设定的服务器 `priority`；
   3. 分辨率阶梯（`4K > 1080p > 720p`）；
   4. HDR/杜比视界加权；
   5. 码率/响应延迟综合排序。
3. **剧集 `SeriesId` 短时缓存**：
   - 在 `SourceAggregator`（`actor`）内部维护 `[sourceID: [tmdbTVId: remoteSeriesID]]` 与 `[sourceID: [seriesID_season: [episodeNum: [ResolvedStream]]]]` 的内存 TTL 缓存（默认 `10 分钟`），切季/切集/播放内切源时免去重复网络往返。

---

## 6. Emby 协议对接技术细节（`EmbySourceProvider`）

### 5.1 认证与请求头规范
- 支持两种接入方式：
  1. **账号密码登录**：`POST /emby/Users/AuthenticateByName`，携带 `X-Emby-Authorization: MediaBrowser Client="OlyTheater", Device="Mac", DeviceId="<stableUUID>", Version="1.0"`，获取 `AccessToken` 与 `User.Id` 后立即丢弃明文密码（或仅按需加密留存用于自动续签）。
  2. **API Key / Token 直填**：调用 `GET /emby/Users` 校验并选择/绑定目标 `UserId`。
- 后续全部请求统一附带 Header：`X-Emby-Token: <accessToken>` 与 `X-Emby-Authorization`。

### 5.2 按 TMDB ID 精准匹配接口
- **电影查询**：
  `GET /emby/Users/{userId}/Items?AnyProviderIdEquals=tmdb.{tmdbId},imdb.{imdbId}&IncludeItemTypes=Movie&Recursive=true&Fields=MediaSources,ProviderIds,UserData,Path`
  - 若配置了 `includedLibraryIDs`，在结果或 `ParentId` 层面过滤非白名单媒体库。
  - 若 `AnyProviderIdEquals` 返回空，降级调用 `SearchTerm={title}&Years={year-1},{year},{year+1}&IncludeItemTypes=Movie&Recursive=true`，仅接受标准化片名高度匹配的结果。
- **剧集查询**：
  1. 先查剧集：`GET /emby/Users/{userId}/Items?AnyProviderIdEquals=tmdb.{tvId},imdb.{imdbId}&IncludeItemTypes=Series&Recursive=true`；
  2. 再查整季分集：`GET /emby/Shows/{seriesId}/Episodes?Season={season}&UserId={userId}&Fields=MediaSources,ProviderIds,UserData,Chapters`，一次请求缓存整季所有分集的 `MediaSources`。

### 5.3 Direct Play 直链构造与 `OlyPlaybackCore` 集成
1. 起播前调用 `POST /emby/Items/{itemId}/PlaybackInfo?UserId={userId}&MediaSourceId={mediaSourceId}&IsPlayback=true&AutoOpenLiveStream=true` 获取 `PlaySessionId` 与完整 `MediaSource`（兼容 302 直链/STRM 与多版本）。
2. **Direct Play URL 构造**：
   - 若服务器返回 `DirectStreamUrl` 或外链 `Path`（如 STRM 指向的 HTTP 直链且 `Protocol == "Http"`），直接使用；
   - 否则构造标准无转码直出地址：`{baseURL}/emby/Videos/{itemId}/stream?Static=true&MediaSourceId={mediaSourceID}&DeviceId={deviceID}&api_key={token}`（同时在 `httpHeaders` 中放入 `X-Emby-Token` 与 `User-Agent`，双保险兼容反代/CDN）。
3. **外挂字幕提取**：遍历 `MediaStreams` 中 `Type == "Subtitle" && IsExternal == true` 的轨道，构造 `/emby/Videos/{itemId}/{mediaSourceID}/Subtitles/{index}/Stream.{codec}`，同样附带 `X-Emby-Token` Header。
4. **交由 `OlyPlaybackCore` 播放**：
   ```swift
   let source = PlaybackSource(
     url: directPlayURL,
     httpHeaders: [
       "X-Emby-Token": secret.accessToken,
       "X-Emby-Authorization": authHeader,
     ]
   )
   let metadata = try await engine.load(
     source: source,
     initialRotation: .degrees0,
     startTime: resumePosition
   )
   ```
5. **进度回写（仅当 `config.syncWatchProgress == true`）**：
   - 开始播放：`POST /emby/Sessions/Playing`
   - 每 15 秒 / 暂停 / Seek：`POST /emby/Sessions/Playing/Progress`（`PositionTicks = Int64(seconds * 10_000_000)`）
   - 停止播放：`POST /emby/Sessions/Playing/Stopped`
   - 进度 ≥ 90%：`POST /emby/Users/{userId}/PlayedItems/{itemId}`

---

## 7. App 内凭据加密保险库（`CredentialVault`）

满足“凭据在 App 内加密存储、不以明文落盘、无系统密码弹窗”的安全要求：

### 6.1 加密方案（`CryptoKit` AES-256-GCM）
- **明文模型**：
  ```swift
  public nonisolated struct MediaSourceSecret: Codable, Sendable {
    public var accessToken: String
    public var userID: String?
    public var username: String?
    public var password: String?
    public var customHeaders: [String: String]
  }
  ```
- **加解密流程**：
  1. **主密钥管理（`MasterKeyStore`）**：
     - 首次启动生成 32 字节随机 `SymmetricKey(size: .bits256)`。
     - 写入 macOS **Data Protection Keychain**（`kSecUseDataProtectionKeychain: true`，`kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，Service = `com.irisbrige.OlyTheater.vault.masterkey`）。
     - 同一签名 App 读写静默无弹窗；后续 V1.5 若开启 iCloud 同步，可迁移至 `kSecAttrSynchronizable: true`。
  2. **凭据加密（`CredentialVault`）**：
     - 将 `MediaSourceSecret` JSON 编码后，调用 `AES.GCM.seal(plaintext, using: masterKey)` 生成含 `12B Nonce + Ciphertext + 16B GCM Tag` 的 `combined: Data`。
     - 头部附加 `1B` 版本号（`0x01`）便于未来密钥轮换，存入 SwiftData `MediaSourceRecord.encryptedSecretBlob`（`@Attribute(.externalStorage)` 或二进制字段）。
  3. **解密与脱敏**：
     - 仅在 `EmbySourceProvider` 发起请求前于内存解密，不缓存明文到磁盘或 `ViewModel` 属性；
     - 为 `MediaSourceSecret` 实现 `CustomStringConvertible` / `CustomDebugStringConvertible`，统一输出 `"<redacted>"`，防止误打入 `OSLog` 或崩溃日志。

---

## 8. SwiftData 持久化 Schema 设计

```swift
@Model
final class MediaSourceRecord {
  @Attribute(.unique) var id: UUID
  var kindRaw: String                  // MediaSourceKind.rawValue
  var displayName: String
  var baseURLString: String
  var isEnabled: Bool
  var priority: Int
  var syncWatchProgress: Bool
  var enablePlayableIndex: Bool
  var includedLibraryIDsJSON: String   // JSON encoded [String]
  var encryptedSecretBlob: Data        // CredentialVault AES-256-GCM 密文
  var createdAt: Date
  var lastConnectedAt: Date?
}

@Model
final class WatchProgressRecord {
  /// 电影："tmdb:movie:693134"；剧集单集："tmdb:tv:1399:s1:e4"
  @Attribute(.unique) var progressKey: String
  var canonicalKey: String             // "tmdb:movie:693134" 或 "tmdb:tv:1399"
  var mediaKindRaw: String
  var tmdbID: Int
  var seasonNumber: Int?
  var episodeNumber: Int?
  var positionSeconds: TimeInterval
  var durationSeconds: TimeInterval
  var isWatched: Bool
  var lastSourceID: UUID?              // 记忆上次成功播放的源，供下次自动优先
  var lastPlayedAt: Date
  var updatedAt: Date
}

@Model
final class WatchlistRecord {
  @Attribute(.unique) var canonicalKey: String
  var mediaKindRaw: String
  var tmdbID: Int
  var titleSnapshot: String
  var posterPathSnapshot: String?
  var isFavorite: Bool
  var isInWatchlist: Bool
  var preferredSourceID: UUID?         // 本片/本剧手动锁定的偏好源
  var updatedAt: Date
}

@Model
final class SourcePlayableIndexRecord {
  /// "\(sourceID.uuidString):\(canonicalKey)"
  @Attribute(.unique) var compositeKey: String
  var sourceID: UUID
  var canonicalKey: String
  var updatedAt: Date
}
```

---

## 9. `OlyTheater` 工程接入 `OlyPlaybackCore` 清单

基于当前 [project.xcproj](../OlyTheater.xcodeproj/project.xcproj) 的现状，正式开工前需完成以下 5 项工程配置调整：

1. **Swift 语言与部署目标对齐**：
   - 将 `SWIFT_VERSION` 从模板默认的 `5.0` 升级为 **`6.0`**（与 `OlyPlaybackCore` / `OlyPlayer` 保持一致）。
   - `MACOSX_DEPLOYMENT_TARGET` 对齐为 `26.0`（或与本机 SDK 一致），保持 `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` 与 `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`。
2. **添加本地 SwiftPM 包依赖 `../OlyPlaybackCore`**：
   - 在 `OlyTheater` target 中同时链接 **`OlyPlaybackCore`** 与 **`OlyPlaybackModel`** 两个产品（因开启了 `MemberImportVisibility`，访问模型成员的源文件需显式 `import OlyPlaybackModel`）。
3. **配置 Entitlements（Hardened Runtime 必备）**：
   - `com.apple.security.app-sandbox = true`
   - `com.apple.security.network.client = true`（访问 TMDB 与 Emby）
   - `com.apple.security.files.user-selected.read-write = true`（导入本地字幕、保存截图）
   - `com.apple.security.cs.allow-jit = true`（`MPVKit` LuaJIT Release 必备）
   - `com.apple.security.cs.allow-unsigned-executable-memory = true`（`MPVKit` LuaJIT Release 必备）
4. **单元测试配置**：
   - SwiftData 测试统一使用独立名称内存配置 + `@Suite(.serialized)`；
   - `CredentialVault`、`SourceAggregator`、`EmbySourceProvider`、`RelayCatalogProvider` 均通过注入 `URLProtocol` / Mock Provider 实现离线可重复单元测试。

---

## 10. 建议研发里程碑（V1.0 迭代拆分）

| 里程碑 | 交付内容 | 验收标准 |
| --- | --- | --- |
| **M1：工程基座与安全/依赖接入** | 升级 Swift 6、接入 `../OlyPlaybackCore`、配置 Entitlements、搭建 SwiftData Schema 与 `CredentialVault`（AES-256-GCM 单元测试） | `xcodebuild` Debug/Release 绿灯；凭据加解密与防篡改测试全通过 |
| **M2：Relay 完整影视库** | 实现 `RelayConfiguration`、`RelayRequestSigner`、`RelayCatalogClient`、`RelayCatalogProvider` 与图片下采样缓存；完成发现首页、电影库、剧集库、多维筛选、详情页、人物页与全局搜索 | 零本地 TMDB Key 配置，不依赖任何 Emby 源即可通过 Relay 流畅浏览完整全球电影/剧集库与搜索 |
| **M3：Emby 多源聚合引擎** | 实现 `MediaSourceProvider` 协议、`EmbySourceProvider`、`SourceAggregator`（并发流式解析 + 排序 + 剧集季缓存）与播放源管理页 | 配置 ≥ 2 个 Emby 源后，电影与剧集单集均能 5s 内并发列出所有可用源与画质规格 |
| **M4：影院播放器与无缝切源** | 接入 `OlyPlaybackCore` 实现 `TheaterPlaybackSession`、沉浸播控栏、**播放内切源**、选集抽屉、自动连播下一集、跳过片头、四类字幕与防休眠 | 多源均走 Direct Play 硬解直出，播放中可无缝切换其他 Emby 源续播 |
| **M5：跨源进度与双向同步** | `WatchProgressRecord` 跨源断点续播、首页继续观看合并、Emby 播放状态/进度/已看双向同步、轻量可播索引开关与收尾打磨 | 源 A 看一半切源 B 续播成功；Emby 服务端已看状态双向一致 |
