# Kinelum 弹幕系统设计文档

| 属性 | 内容 |
| --- | --- |
| 产品名称 | **Kinelum**（`com.irisbrige.Kinelum`） |
| 关联文档 | [PRODUCT_DESIGN.md](PRODUCT_DESIGN.md)、[TECHNICAL_DESIGN.md](TECHNICAL_DESIGN.md)、[KinelumRelay API.md](../../KinelumRelay/docs/API.md)、[KinelumRelay CLIENT_INTEGRATION.md](../../KinelumRelay/docs/CLIENT_INTEGRATION.md) |
| 平台与语言 | macOS 首发主力端（预置 iOS / iPadOS / visionOS），Swift `6.0`（`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` + `MemberImportVisibility`） |
| 依赖与框架 | `KineCore` / `KineModel`、`SwiftUI`、`SwiftData`、`CoreText` / `CoreGraphics`、`CryptoKit`、`OSLog` |
| 文档版本 | v1.0（V1 首期基线：`KinelumRelay` 在线拉取 + 高性能渲染 + 播放器面板与全局设置） |

---

## 1. 设计目标、范围划分与架构红线

### 1.1 设计目标

1. **默认关闭、按需加载、记忆状态**：
   - 全局默认关闭弹幕（`DanmakuSettingsDefaults.isEnabled = false`），用户手动打开或关闭后立即持久化至 `UserDefaults`（`Kinelum.danmakuEnabled`），下次播放自动按上次状态处理。
   - **关闭状态下起播不发起任何弹幕网络请求**；用户在播放过程中首次开启弹幕时，才按需触发异步匹配与拉取。
2. **零阻塞影院起播**：
   - 弹幕匹配、拉取、数万条 JSON 解码、过滤与排序全部运行在独立 `actor` 或 `nonisolated` 后台上下文中，超时独立控制（≥ `35s`）。
   - 任何网络错误、上游限流、未匹配或解码失败仅在弹幕面板内弱提示，**绝不阻塞 `KineCore` 起播，也不弹出播放器全局错误层，更不得污染目录层的离线降级状态 `isCatalogOffline`**。
3. **满帧低功耗渲染**：
   - 线上实测热门剧集单集弹幕可达 **42,304 条 / ~4.0 MB JSON**。渲染层采用**亚毫秒时钟锚点插值 + 防碰撞轨道池 + 单条 `CGImage` 精灵缓存**，确保 macOS 4K / 120Hz 与 iOS 上滚动顺滑；暂停、缓冲、关闭或无弹幕时自动停帧（0% CPU）。
4. **安全与缓存隔离**：
   - 所有在线请求统一经由 `KinelumRelay` HMAC-SHA256 防重放签名转发，客户端不接触任何上游 `danmu_api` 域名或 `TOKEN`。
   - 弹幕磁盘缓存与目录缓存彻底隔离，避免单集 4 MB 弹幕挤垮现有 50 MB 目录离线缓存（`CatalogCache`）。

### 1.2 范围划分

| 版本 | 纳入能力 |
| --- | --- |
| **V1（首期实现）** | • 经 `KinelumRelay` 在线拉取弹幕（`match` / `search/anime` / `bangumi/{id}` / `comment/{id}`）<br>• 四级智能匹配流水线（单集记忆 → 同季复用 → 自动匹配 → 搜片兜底）与 SwiftData 绑定持久化<br>• 独立弹幕磁盘缓存（`100 MB` LRU）与 `AppContainer` 统一统计/清理<br>• 模式过滤（滚动/顶部/底部）、彩色过滤、关键词与 `/regex/` 屏蔽<br>• 高性能渲染引擎（时钟锚点 + 防碰撞 + `CGImage` 精灵缓存 + Seek 回溯）<br>• 播放器底部入口、三标签玻璃态弹幕面板、`D` 快捷键、`TheaterCommands` 菜单与全局设置页集成<br>• 全量中英文 `L10n` 本地化与 Swift Testing 离线单测 |
| **V1.1+（预留，不在 V1 实现）** | • 本地 `.xml` / `.json` 弹幕文件导入（复用 `DanmakuParser` 扩展）<br>• 时间窗内重复刷屏弹幕合并（`×N` 聚合角标）<br>• 上游平台热度/点赞后缀（如 `\u200a`、`♡73`）可选清理<br>• 用户自定义直连兼容弹幕源（凭据须走 `CredentialVault` AES-256-GCM 加密）<br>• 发送弹幕 |

### 1.3 架构红线（对齐 `AGENTS.md`）

1. **统一影视身份**：全链路以 `CanonicalMediaID`（`tmdb:movie:<id>` / `tmdb:tv:<id>` + `season`/`episode`）串联弹幕绑定、同季复用与时间偏移记忆；未刮削直览视频使用 `source:<sourceID>:<remoteItemID>` 隔离，避免污染标准目录键。
2. **协议彻底解耦**：`Views/`、`TheaterPlaybackSession` 与 `DanmakuCoordinator` 仅依赖 `DanmakuProvider` 与领域模型，**严禁在视图或播放编排层直接引用上游 `danmu_api` DTO 或 Emby 专有 DTO**。
3. **Swift 6 并发约束**：网络请求、JSON 解码、过滤排序、位图光栅化均声明为 `nonisolated` 或独立 `actor`，跨隔离域传递值严格满足 `Sendable`；使用 2 空格缩进。
4. **凭据与隐私红线**：不调用已下线的 `fongmi/danmaku`；不在日志中输出任何敏感信息；若未来支持用户直连弹幕源，Token 必须存入 `CredentialVault`，禁止写入 SwiftData / UserDefaults / `OSLog`。
5. **本地化约束**：所有新增用户可见文案统一通过 `L10n.t(...)` / `L10n.format(...)` 读取并维护在 [Localizable.xcstrings](../Kinelum/Localization/Localizable.xcstrings)。

---

## 2. 总体分层架构与目录结构

### 2.1 分层架构图

```text
┌─────────────────────────────────────────────────────────────────────────┐
│ Views/Player & Views/Settings (@MainActor)                              │
│  ├── TheaterDanmakuOverlayView (TimelineView + Canvas, hitTesting=off)  │
│  ├── TheaterDanmakuMenuPanel   (开关 / 匹配搜片 / 外观偏移 / 屏蔽过滤)      │
│  └── SettingsWindowView        (默认弹幕外观 / Relay弹幕健康 / 独立缓存统计) │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │ 读取轻量状态 & 时钟锚点（不高频推数组）
┌───────────────────────────────▼─────────────────────────────────────────┐
│ Playback & Render Orchestration (@MainActor)                            │
│  ├── TheaterPlaybackSession    (生命周期 / 切源保留 / 切集重匹配 / 快捷键 D) │
│  ├── DanmakuSessionController  (@Observable 弹幕会话状态与异步任务收口)     │
│  └── DanmakuRenderEngine       (时钟锚点插值 + 防碰撞轨道 + CGImage精灵池)  │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │ async / Sendable 快照
┌───────────────────────────────▼─────────────────────────────────────────┐
│ Danmaku Domain & Pipeline (Kinelum/Danmaku/, nonisolated / actor)       │
│  ├── DanmakuModels.swift       (Comment, Timeline, Series, Episode...)  │
│  ├── DanmakuProvider.swift     (协议抽象，屏蔽上游/未来本地或直连差异)      │
│  ├── DanmakuDTOs.swift         (danmu_api 响应解码模型，含双外壳兼容)       │
│  ├── DanmakuParser.swift       (JSON 规范化 / 假匹配过滤 / 集号解析)       │
│  ├── RelayDanmakuProvider.swift(基于 KinelumRelay 的在线实现)             │
│  ├── DanmakuDiskCache.swift    (actor：Caches/Kinelum/DanmakuCache LRU) │
│  ├── DanmakuCoordinator.swift  (actor：4级匹配策略 + 并发去重 + 请求取消)   │
│  └── DanmakuFilterEngine.swift (模式过滤 / 彩色过滤 / 关键词与正则屏蔽)     │
└───────────────┬───────────────────────────────────┬─────────────────────┘
                │                                   │
┌───────────────▼──────────────────┐   ┌────────────▼─────────────────────┐
│ Network & Source Metadata        │   │ Persistence & Settings           │
│  ├── RelayCatalogClient (扩展)    │   │  ├── DanmakuBindingRecord (新增)  │
│  │   ├── GET / POST 签名请求      │   │  │   (单集/季级绑定 + 偏移记忆)    │
│  │   ├── RelayDanmuStatus (/health)  │  └── DanmakuAppearanceStore      │
│  │   └── 35s 超时 + 错误分类      │   │      (默认关闭与外观/屏蔽词)       │
│  └── ResolvedStream.fileName     │   └──────────────────────────────────┘
└──────────────────────────────────┘
```

### 2.2 新增与改造文件规划

**新增文件（利用 `.xcproj` folder 自动同步，无需手改工程索引）：**

```text
Kinelum/
├── Danmaku/
│   ├── DanmakuModels.swift              # 领域模型（nonisolated + Sendable）
│   ├── DanmakuProvider.swift            # 弹幕源协议抽象
│   ├── DanmakuDTOs.swift                # danmu_api JSON 解码 DTO（仅在 Danmaku/ 内使用）
│   ├── DanmakuParser.swift              # 双外壳解析、假匹配过滤、集号解析
│   ├── RelayDanmakuProvider.swift       # KinelumRelay 在线实现
│   ├── DanmakuDiskCache.swift           # actor：独立 100 MB LRU 磁盘缓存
│   ├── DanmakuCoordinator.swift         # actor：四级匹配流水线与并发去重
│   ├── DanmakuFilterEngine.swift        # 模式/彩色/关键词与正则过滤
│   ├── DanmakuSpriteCache.swift         # CTLine -> CGImage 一次性光栅化缓存
│   ├── DanmakuRenderEngine.swift        # 时钟锚点插值、防碰撞轨道池、Seek 回溯
│   └── DanmakuSessionController.swift   # @Observable @MainActor 弹幕会话控制器
├── Persistence/
│   └── DanmakuBindingRecord.swift       # SwiftData @Model（单集/季级绑定与偏移）
├── System/
│   └── DanmakuAppearanceSettings.swift  # DanmakuSettingsKey / Defaults / Store
└── Views/Player/
    ├── TheaterDanmakuOverlayView.swift  # TimelineView + Canvas 渲染浮层
    └── TheaterDanmakuMenuPanel.swift    # 三标签玻璃态弹幕控制面板
```

**最小增量改造的既有文件：**

| 文件 | 改动内容 |
| --- | --- |
| [RelayCatalogClient.swift](../Kinelum/Catalog/Relay/RelayCatalogClient.swift) | 泛化 `performSignedRequest` 支持 `POST` JSON 与自定义超时（`35s`）；扩展 `RelayHealthStatus.danmu` 与 `RelayClientError`；新增 `getDanmuData` / `postDanmuJSON`（不污染 `isServingOfflineStaleCache`） |
| [SourceModels.swift](../Kinelum/Domain/SourceModels.swift) | `ResolvedStream` 增加可选字段 `fileName: String? = nil` |
| [EmbySourceProvider.swift](../Kinelum/Sources/Emby/EmbySourceProvider.swift) | 从 `ms.path` 提取文件名并填入 `ResolvedStream.fileName` |
| [PersistenceStore.swift](../Kinelum/Persistence/PersistenceStore.swift) | `Schema` 注册 `DanmakuBindingRecord.self` |
| [TheaterStore.swift](../Kinelum/Persistence/TheaterStore.swift) | 增加 `danmakuBinding` 增删查方法 |
| [AppContainer.swift](../Kinelum/App/AppContainer.swift) | 注入 `danmakuDiskCache`、`danmakuProvider`、`danmakuCoordinator`；将 `danmakuDiskCache` 纳入 `totalDiskCacheBytes()` 与 `clearAllDiskCaches()` |
| [TheaterPlaybackSession.swift](../Kinelum/Playback/TheaterPlaybackSession.swift) | 持有 `danmaku` 控制器；在起播/播放状态/倍速/Seek/切源保留/切集重匹配/关闭销毁与菜单互斥状态处联动 |
| [TheaterPlayerView.swift](../Kinelum/Views/Player/TheaterPlayerView.swift) | 在 `ZStack` 视频之上、字幕之下挂载 `TheaterDanmakuOverlayView`；挂载 `TheaterDanmakuMenuPanel`；绑定 `D` 快捷键（输入框聚焦时保护） |
| [TheaterPlayerChromeView.swift](../Kinelum/Views/Player/TheaterPlayerChromeView.swift) | `bottomRightControls` 字幕按钮左侧增加弹幕按钮 |
| [TheaterCommands.swift](../Kinelum/System/TheaterCommands.swift) | Playback 菜单增加「弹幕」切换项 |
| [SettingsWindowView.swift](../Kinelum/Views/Settings/SettingsWindowView.swift) | `Playback` 分类新增弹幕默认设置区；`Network & Cache` 展示 Relay 弹幕健康状态 |
| [Localizable.xcstrings](../Kinelum/Localization/Localizable.xcstrings) | 补齐新增中英文文案 |

---

## 3. `KinelumRelay` 弹幕接口契约与线上实测避坑

以下信息基于 `KinelumRelay` 已上线版本与文档（[API.md](../../KinelumRelay/docs/API.md)、[CLIENT_INTEGRATION.md](../../KinelumRelay/docs/CLIENT_INTEGRATION.md)）整理。

### 3.1 通用传输约定

- **鉴权与签名**：沿用 5 个 `X-Kinelum-*` 请求头（`Key-Id`、`Timestamp`、`Nonce`、`Client-Id`、`Signature`），与 `/v1/tmdb/*` 完全一致；全部 `/v1/danmu/*` 路由均校验 Nonce 一次性。
- **方法与签名体**：`HTTP_METHOD` 取实际方法（`GET` 或 `POST`）；`POST` 请求体**不参与**签名计算，体上限 `1 MiB`（超限返回 `400 ERR_BAD_REQUEST`）；上游响应体上限 `16 MiB`（超限返回 `502 ERR_UPSTREAM_UNAVAILABLE`）。
- **限流与超时**：共用 API 限流器（默认 120 次 / 60 秒）；Relay 单次上游超时默认 `30s`（主备切换总预算覆盖全部上游），**客户端对 `/v1/danmu/*` 统一设置 `35s` 请求超时**。
- **健康检查**：`GET /health` 已返回可选字段 `"danmu": { "enabled": true, "upstreams": 1 }`；未配置上游时接口返回 `503 ERR_DANMU_UNAVAILABLE`（`Retry-After: 60`）。
- **已下线路由**：`GET/POST /v1/danmu/api/v2/fongmi/danmaku` 因上游响应会泄露真实域名与 `token`，已在 Relay 下线（调用返回 `403 ERR_PATH_NOT_ALLOWED`），客户端严禁调用。

### 3.2 可用路由白名单（5 GET + 2 POST）

路径参数 `{animeId}` 与 `{commentId}` 约束为 `^\d{1,12}$`。

| 方法与路由 | 允许 Query | 必填 | Relay 缓存（Fresh / Stale / 落盘） | 客户端用途 |
| --- | --- | --- | --- | --- |
| `GET /v1/danmu/api/v2/search/anime` | `keyword` | `keyword` | 15m / 25m / 否 | Level 3 兜底与面板搜片 |
| `GET /v1/danmu/api/v2/search/episodes` | `keyword`, `anime` | 至少其一 | 15m / 25m / 否 | 预留（按需查询） |
| `GET /v1/danmu/api/v2/bangumi/{animeId}` | 无 | — | 12h / 3d / 是 | Level 1 季级复用与面板选集 |
| `GET /v1/danmu/api/v2/comment/{commentId}` | `format`, `duration`, `segmentflag` | — | 6h / 1d / 是 | 主弹幕拉取（固定传 `format=json&duration=true`） |
| `GET /v1/danmu/api/v2/comment` | `url`, `format`, `duration`, `segmentflag` | `url` | 6h / 1d / 是 | 预留（按视频 URL 拉取） |
| `POST /v1/danmu/api/v2/match` | 无 | — | `BYPASS`（不缓存） | Level 2 自动匹配 |
| `POST /v1/danmu/api/v2/segmentcomment` | `format` | — | `BYPASS`（不缓存） | 预留（常规剧集未启用分片） |

### 3.3 线上实测 5 大避坑点（解码器必须覆盖）

1. **`comment/{id}` 与 `comment?url=` JSON 外壳不一致**：
   - `GET /v1/danmu/api/v2/comment/{id}?format=json&duration=true` **不含** `errorCode` / `success` / `errorMessage`，仅返回 `{ "videoDuration": 2730, "count": 42304, "comments": [...] }`；
   - `GET /v1/danmu/api/v2/comment?url=...` **包含** `{ "errorCode": 0, "success": true, "errorMessage": "", "count": ..., "comments": [...] }`；
   - `DanmakuDTOs` 必须将外壳字段声明为可选，避免跨接口解码失败。
2. **`comments[].t` 混合整数与浮点数**：
   - 实测同一条弹幕列表中 `t` 同时出现 `int`（如 `0`、`11`）和 `float`（如 `11.5`），Swift 解码必须使用 `Double?`（缺失时回退解析 `p[0]`）。
3. **`bangumi.episodes[].episodeNumber` 为字符串**：
   - 实测返回 `"1"` 而非 `1`，必须以 `String?` 解码再提取集号数字，避免类型不匹配导致整个分集列表解码失败。
4. **`POST /api/v2/match` 假匹配陷阱**：
   - 实测传入不存在的文件名时，上游**仍可能返回 `isMatched: true`**，且 `matches[0]` 为占位项（`animeId: 0`、`typeDescription: "链接解析"`、`episodeTitle: "【unknown】 ..."`、`url: "<原 fileName>"`）。
   - 解析层必须强过滤：`animeId > 0 && typeDescription != "链接解析"`。
5. **Query 白名单与响应体积**：
   - 常见弹弹play 官方参数 `withRelated`、`chConvert`、`from` **不在 Relay 白名单内**，会被静默丢弃，客户端无需传递；
   - `duration` / `segmentflag` 仅接受字符串 `"true"` 或 `"false"`；
   - 热门剧集单集实测可达 **42,304 条 / ~4.0 MB JSON**（`m` 可能包含 `\u200a` 细空格与点赞热度后缀如 `♡73`），解码与过滤必须完全离主线程执行。

---

## 4. 领域模型与 `DanmakuProvider` 协议

以下类型全部声明为 `nonisolated` 并符合 `Sendable`（位于 `Kinelum/Danmaku/DanmakuModels.swift` 与 `DanmakuProvider.swift`）：

### 4.1 核心值类型

- **`DanmakuMode`**（`Int, Codable, Hashable, Sendable`）：
  - `case scroll = 1`（兼容 `1`、`2`、`3`）
  - `case bottom = 4`
  - `case top = 5`
  - `case reverseScroll = 6`（渲染时按滚动模式处理或单独映射）
- **`DanmakuComment`**（紧凑值类型，控制 4 万条内存占用）：
  - `let id: Int64`（来自 `cid`）
  - `let timeSeconds: Double`（优先取 `t`，缺省解析 `p[0]`）
  - `let mode: DanmakuMode`（来自 `p[1]`，未知值回退 `.scroll`）
  - `let colorRGB: UInt32`（来自 `p[2]`，默认 `0xFFFFFF`）
  - `let text: String`（来自 `m`，换行符规范化为空格）
  - `let sourceTag: String?`（来自 `p[3]`，如 `"[qq]"`）
- **`DanmakuTimeline`**（过滤后按 `timeSeconds` 升序排列的不可变快照）：
  - `let comments: [DanmakuComment]`
  - `let videoDurationSeconds: Int?`
  - `let sourceLabel: String`
  - `func lowerBound(for time: TimeInterval) -> Int`（`O(log N)` 二分查找首条 `timeSeconds >= time` 的下标）
- **`DanmakuLookupContext`**（匹配的完整输入上下文）：
  - `let canonicalID: CanonicalMediaID?`（未刮削直览视频为 `nil`）
  - `let sourceItemKey: String`（格式 `"source:\(sourceID.uuidString):\(remoteItemID)"`）
  - `let title: String`
  - `let originalTitle: String?`
  - `let releaseYear: Int?`
  - `let seasonNumber: Int?`
  - `let episodeNumber: Int?`
  - `let episodeTitle: String?`
  - `let fileName: String?`
  - `let fileSizeBytes: Int64?`
  - `let durationSeconds: TimeInterval?`
  - `var isCatalogBacked: Bool { canonicalID != nil }`
- **作品/分集/候选/弹幕包模型**：
  - `DanmakuSeries`：`animeID: Int`、`title: String`、`typeDescription: String?`、`sourceTag: String?`、`releaseYear: Int?`、`episodeCount: Int?`、`imageURLString: String?`
  - `DanmakuEpisode`：`episodeID: Int`、`title: String`、`episodeNumberRaw: String`、`parsedEpisodeNumber: Int?`、`seasonID: String?`
  - `DanmakuSeriesDetail`：`animeID: Int`、`title: String`、`typeDescription: String?`、`sourceTag: String?`、`episodes: [DanmakuEpisode]`
  - `DanmakuMatchCandidate`：`episodeID: Int`、`animeID: Int`、`animeTitle: String`、`episodeTitle: String`、`typeDescription: String?`、`sourceTag: String?`、`shiftSeconds: Double`
  - `DanmakuCommentPackage`：`commentID: Int`、`animeID: Int?`、`animeTitle: String?`、`episodeTitle: String?`、`sourceTag: String?`、`videoDurationSeconds: Int?`、`comments: [DanmakuComment]`
  - `DanmakuBindingScope`：`enum { case episode, series }`

### 4.2 `DanmakuProvider` 协议

```swift
nonisolated protocol DanmakuProvider: Sendable {
  func match(fileName: String, fileSizeBytes: Int64?, durationSeconds: TimeInterval?) async throws -> [DanmakuMatchCandidate]
  func searchSeries(keyword: String) async throws -> [DanmakuSeries]
  func fetchSeriesDetail(animeID: Int) async throws -> DanmakuSeriesDetail
  func fetchComments(commentID: Int, animeID: Int?, animeTitle: String?, episodeTitle: String?, sourceTag: String?) async throws -> DanmakuCommentPackage
}
```

### 4.3 `DanmakuParser` 规范

- **`parseCommentsJSON(_ data: Data, fallbackMeta: ...)`**：同时支持无外壳与带 `errorCode`/`success`/`errorMessage` 外壳的 JSON，解析 `p` 字符串（容错空串/缺段）、`t`（`Double?`），丢弃空文本或负数时间（钳位至 `>= 0`）。
- **`parseMatchJSON(_ data: Data)`**：过滤 `animeId <= 0 || typeDescription == "链接解析"` 的假匹配，提取 `sourceTag`（如标题尾部的 `from tencent` 或 `episodeTitle` 前缀 `【qq】`）。
- **`parseEpisodeNumber(from raw: String, fallbackTitle: String)`**：优先解析纯数字或 `"01"`；次选从标题正则提取 `第(\d+)集` / `第(\d+)话` / `EP?(\d+)`；识别 `SP` / `PV` / `预告` / `花絮` / `彩蛋` 时返回 `nil` 防止特辑误配正片。
- **V1.1 扩展位**：预留 `parseCommentsXML(_ data: Data)`（B 站 8 段 `p` 属性格式）供后续本地文件导入复用。

---

## 5. 基础设施扩展

### 5.1 `RelayCatalogClient` 增量扩展

在 [RelayCatalogClient.swift](../Kinelum/Catalog/Relay/RelayCatalogClient.swift) 保持目录请求行为完全不变的前提下：

1. **健康状态模型**：
   ```swift
   nonisolated struct RelayDanmuStatus: Decodable, Equatable, Sendable {
     let enabled: Bool
     let upstreams: Int
   }
   ```
   在 `RelayHealthStatus` 增加 `let danmu: RelayDanmuStatus?`（兼容未升级的老版本 Relay）。
2. **错误枚举扩展**：
   - `case danmuUnavailable(retryAfterSeconds: Int?)`（对应 `503 ERR_DANMU_UNAVAILABLE`）
   - `case badRequest(String)`（对应 `400 ERR_BAD_REQUEST`）
3. **泛化签名请求方法**：
   - 将 `performSignedRequest(...)` 扩展为支持 `method: String = "GET"`、`body: Data? = nil`、`contentType: String? = nil`、`timeoutInterval: TimeInterval = 15`；
   - `POST` 时仅在 `body != nil` 时设置 `Content-Type: application/json` 与 `httpBody`（请求体不参与 `RelayRequestSigner.sign` 签名）；
   - 保留 `401 ERR_TIMESTAMP_EXPIRED` 自动校准时钟并用新 Nonce 重试 1 次的逻辑；
   - 新增两个弹幕专用入口（固定 `timeoutInterval = 35`，且**绝不调用 `updateOfflineState(...)`**）：
     - `func getDanmuData(path: String, queryItems: [URLQueryItem] = []) async throws -> Data`
     - `func postDanmuJSON<Body: Encodable & Sendable>(path: String, queryItems: [URLQueryItem] = [], body: Body) async throws -> Data`
4. **URL 校验约束**：
   - `path` 必须以 `/v1/danmu/` 开头，禁止拼接非法路径或白名单外 Query。

### 5.2 独立弹幕磁盘缓存（`actor DanmakuDiskCache`）

存放于 `Caches/Kinelum/DanmakuCache`（独立目录，与 `CatalogCache` 完全隔离）：

- **容量上限**：`100 MB`（按 4 MB/集估算可缓存约 25 集热门大弹幕），超出后按 `contentModificationDate` LRU 淘汰至 `80 MB`；单条缓存上限 `16 MB`（与 Relay 一致）。
- **缓存键**：`SHA256(normalizedKey)`，如 `"bangumi:\(animeID)"`、`"comment:\(commentID)"`。
- **TTL 策略（对齐 Relay）**：
  - `bangumi/{id}`：Fresh `12 小时` / 弱网 Stale 回退上限 `7 天`；
  - `comment/{id}`：Fresh `6 小时` / 弱网 Stale 回退上限 `7 天`；
  - `search/anime`：仅内存缓存 `15 分钟`（不落盘）；
  - `match`：不缓存。
- **单元测试隔离**：检测到 `XCTestConfigurationFilePath` 且未显式传入 `directory` 时禁用全局磁盘目录，避免跨测试污染。
- **统一清理**：接入 [AppContainer.swift](../Kinelum/App/AppContainer.swift) 的 `totalDiskCacheBytes()` 与 `clearAllDiskCaches()`。

### 5.3 播放源文件名透传

- [SourceModels.swift](../Kinelum/Domain/SourceModels.swift)：`ResolvedStream` 新增 `let fileName: String?`（默认参数 `= nil`，兼容全部既有构造调用与测试）。
- [EmbySourceProvider.swift](../Kinelum/Sources/Emby/EmbySourceProvider.swift)：在构造 `ResolvedStream` 时从 `ms.path` 提取文件名（忽略 `http://`/`https://` URL 或空串），去除路径前缀后赋值。

---

## 6. SwiftData 持久化（`DanmakuBindingRecord`）

在 [PersistenceStore.swift](../Kinelum/Persistence/PersistenceStore.swift) 的 `Schema` 中新增一张表（SwiftData 自动轻量迁移，零破坏）：

| 字段 | 类型 | 约束 / 说明 |
| --- | --- | --- |
| `bindingKey` | `String` | `@Attribute(.unique)`；单集键：`tmdb:tv:1399:s1:e4` / `tmdb:movie:693134` / `source:<uuid>:<itemID>`；季级键：`series:tmdb:tv:1399:s1` |
| `scopeRaw` | `String` | `"episode"` 或 `"series"` |
| `canonicalKey` | `String?` | `tmdb:tv:1399` / `tmdb:movie:693134`（便于按作品批量管理/清理） |
| `animeID` | `Int` | 弹幕库作品 ID |
| `animeTitle` | `String` | 作品名快照（UI 展示） |
| `episodeID` | `Int?` | 弹幕 `commentId`（季级记录为 `nil`） |
| `episodeTitle` | `String?` | 分集名快照 |
| `sourceTag` | `String?` | 平台来源标签（如 `tencent`、`bilibili`） |
| `timeOffsetSeconds` | `Double` | 时间轴偏移（秒）；单集优先，缺省继承季级 |
| `episodeNumberOffset` | `Int` | 季级集号偏移（解决续季集号差，默认 `0`） |
| `isManualOverride` | `Bool` | 是否为用户手动绑定（优先于自动匹配结果） |
| `updatedAt` | `Date` | 最后更新时间 |

`TheaterStore` 补充方法：
- `danmakuBinding(forKey key: String) throws -> DanmakuBinding?`
- `upsertDanmakuBinding(_ binding: DanmakuBinding) throws`
- `updateDanmakuTimeOffset(forKey key: String, offsetSeconds: Double) throws`
- `deleteDanmakuBinding(forKey key: String) throws`
- `deleteDanmakuBindings(forCanonicalKey key: String) throws`

> 注：`DanmakuBinding` 为 `nonisolated struct`（`Sendable`），与现有 `WatchProgressRecord` / `WatchProgress` 模式保持一致。

---

## 7. 四级智能匹配流水线（`actor DanmakuCoordinator`）

### 7.1 触发与冷却规则

- 仅当 `DanmakuAppearanceStore.isEnabled == true` 时启动；起播时若处于关闭状态则**零网络请求**。
- 当 Relay 返回 `503 ERR_DANMU_UNAVAILABLE` 时，协调器记录冷却截止时间（按 `Retry-After`，默认 `60s`），冷却期内不重复发起请求，并在弹幕面板提示“中继未启用弹幕服务”。
- 同一播放会话切换集数时，通过保存 `generation` / `Task` 句柄立即取消旧集请求，确保乱序返回不会覆盖当前集弹幕。

### 7.2 四级匹配优先级

1. **Level 0 — 单集精准记忆**
   - 计算 `episodeKey = context.canonicalID?.progressKey(season: s, episode: e) ?? context.sourceItemKey`；
   - 查询 `DanmakuBindingRecord(bindingKey: episodeKey)`，命中且 `episodeID != nil` 时直接调用 `fetchComments(commentID:)`，并应用保存的 `timeOffsetSeconds`。
2. **Level 1 — 同剧同季系列复用（追剧零干预）**
   - 仅当 `canonicalID?.kind == .tv` 且 `seasonNumber` 存在时查询 `seriesKey = "series:\(canonicalID.storageKey):s\(season)"`；
   - 命中后拉取 `fetchSeriesDetail(animeID:)`（命中 12h 本地/Relay 缓存，近 0ms），以 `targetEpisode = currentEpisode + episodeNumberOffset` 匹配 `parsedEpisodeNumber == targetEpisode` 的分集；
   - 避免追剧过程中第 1 集用腾讯、第 2 集跳到其他平台导致弹幕风格和时间轴断裂。
3. **Level 2 — `POST /v1/danmu/api/v2/match` 自动匹配**
   - 文件名构造策略：
     - **标准目录片源**（`isCatalogBacked == true`）：优先构造规范中文名——剧集 `"\(title) S\(String(format: "%02d", s))E\(String(format: "%02d", e)).mkv"`，电影 `"\(title) (\(year)).mkv"`（无年份则 `"\(title).mkv"`）；若过滤假匹配后为空且 `context.fileName` 与合成名不同，再用真实 `context.fileName` 补试一次；
     - **未刮削直览视频**（`isCatalogBacked == false`）：直接使用 `context.fileName ?? context.title`。
   - 传入 `fileSizeBytes` 与 `durationSeconds`（存在时），过滤假匹配（`animeId == 0` / `"链接解析"`）后，按季号/年份/标题相似度排序取 Top 1，并保留其余有效候选供用户在面板一键切换。
4. **Level 3 — `GET /v1/danmu/api/v2/search/anime` 兜底**
   - Level 2 无有效命中时，用 `title`（无结果再试 `originalTitle`）搜索作品；
   - 综合打分维度：标题规范化相似度（主权重）、年份差（`startDate`）、季号词匹配（“第N季”/“Season N”）、类型一致性（电影 vs 剧集）；
   - 仅当最高分超过置信阈值（如 `>= 0.70`）且能唯一匹配到对应正片分集时才自动加载；低置信度时**宁缺毋滥**，保持屏幕清爽，将候选列表展示在弹幕面板供用户一键点选。

### 7.3 手动绑定与联动记忆

用户在弹幕面板手动选择作品与分集后：
- 写入 **Level 0 单集绑定**（`isManualOverride = true`）；
- 若为标准目录剧集且所选分集含有效 `parsedEpisodeNumber`，同步写入 **Level 1 季级绑定**，并自动反推：
  `episodeNumberOffset = selected.parsedEpisodeNumber - currentEpisodeNumber`；
- 下一集起自动沿用同作品与偏移，实现全季精准跟随；若用户点击「清除绑定 / 重新匹配」，删除对应单集（及可选季级）记录后重跑 Level 2 → Level 3。

---

## 8. 过滤与高性能渲染引擎

### 8.1 过滤引擎（`DanmakuFilterEngine`，后台 `nonisolated`）

每次加载新弹幕包或用户修改过滤选项（模式/彩色/屏蔽词）时，在后台重算并发布新的不可变 `DanmakuTimeline`：

- **模式过滤**：按 `showScroll` / `showTop` / `showBottom` 开关筛选（`.reverseScroll` 归入滚动开关）。
- **彩色过滤**：当 `showColored == false` 时将所有弹幕颜色统一覆盖为 `0xFFFFFF`。
- **屏蔽词与正则**：
  - 以 `/pattern/` 包裹且合法的条目按大小写不敏感 `Regex` 预编译匹配（非法正则安全忽略，不崩溃）；
  - 普通条目按去除首尾空白后的大小写不敏感子串匹配。
- **V1.1 扩展位**：保留可选合并管线（5s 滑动窗去重合并为 `×N`）与平台热度后缀清理开关位置。

### 8.2 时钟锚点插值（平滑滚动）

`TheaterPlaybackSession.currentTime` 回调频率通常不足以驱动 60/120Hz 滚动动画。`DanmakuRenderEngine` 维护只读时间锚点：

- `anchorMediaTime: TimeInterval`
- `anchorHostTime: CFTimeInterval`（来自 `CACurrentMediaTime()`）
- `playbackRate: Double`
- `isPlaying: Bool`

同步规则：
- `play` / `pause` / `loading` / `buffering` / `rate` 变化 / `seek` 时**立即更新锚点**；
- 正常播放期间，仅当 `|session.currentTime - interpolatedTime| > 0.08` 时平滑重锚，避免回调抖动引起画面回跳；
- 任一帧弹幕时间：
  ```swift
  let baseTime = isPlaying
    ? anchorMediaTime + (CACurrentMediaTime() - anchorHostTime) * playbackRate
    : anchorMediaTime
  let danmakuTime = baseTime + timeOffsetSeconds
  ```

### 8.3 双校验防碰撞轨道分配器

1. **滚动弹幕**：
   - 可用高度 `areaHeight = max(containerSize.height - topSafeMargin, 0) * displayAreaFraction`；当 `displayAreaFraction >= 0.99` 时底部预留字幕避让高度（参考 `TheaterPlayerOverlays`）；
   - 行高 `rowHeight = scaledFontSize * 1.32`，最大轨道数 `trackCount = max(Int(areaHeight / rowHeight), 1)`；
   - 基准滚屏时长 `scrollDuration = 8.0 / speedMultiplier`（宽屏可按宽度比例轻微自适应，限定合理范围 `5.0...14.0s`），速度 `v = (width + spriteWidth) / scrollDuration`（长弹幕自然略快）；
   - 轨道 `k` 允许发射新弹幕需**同时满足**两条无追尾条件（`prev` 为该轨道最后发射的弹幕，`minGap = max(scaledFontSize * 1.2, 24)`）：
     1. **进屏间距**：`prev` 的尾部在 `now` 时刻已离开右边界至少 `minGap`；
     2. **防追尾**：新弹幕左边缘到达画布左边界的时刻 `>= prev` 右边缘离开左边界的时刻；
   - 若所有轨道均冲突且 `allowOverlap == false`，跳过该条；若在屏数量已达 `maxOnScreenCount`（`> 0`），跳过该条。
2. **顶部 / 底部固定弹幕**：
   - 独立轨道池，默认停留时长 `4.0s`（不随滚屏速度过快消失）；
   - 顶部轨道从安全顶边向下分配；底部轨道从字幕区上方（避让 `effectiveBottomPadding`）向上逆向分配，绝不压盖字幕。

### 8.4 `CGImage` 精灵缓存（`DanmakuSpriteCache`）

- 弹幕入屏时**一次性**使用 `CoreText`（`CTLineCreateWithAttributedString`）+ `CoreGraphics` 位图上下文光栅化（白色/彩色填充 + 黑色细描边或阴影，保证亮暗场景清晰可读），像素尺寸按当前屏幕 `displayScale` 缩放；
- 滚动与固定停留整个生命周期内，SwiftUI `Canvas` 仅执行 `context.draw(Image(decorative: sprite, scale: displayScale), ...)` 与全局透明度合成，**零重复排版与描边计算**；
- 弹幕离屏、Seek、切集、变更字号/字重、窗口 `displayScale` 变化或播放器关闭时立即清空/释放对应 `CGImage`，常驻内存稳定在数 MB。

### 8.5 帧驱动与边界场景

- 视图采用 `TimelineView(.animation(paused: !shouldAnimate))` 包裹 `Canvas`，其中 `shouldAnimate = isEnabled && isPlaying && hasComments`；暂停/缓冲/关闭/空弹幕时自动停止帧回调。
- **Seek 回溯预填充**：检测到时间跳变 `> 1.0s` 时清空在屏活跃集合，利用 `timeline.lowerBound(for: targetTime - maxScrollDuration)` 回溯至 `targetTime` 补齐当前理应在屏的弹幕，确保拖动进度条松手即有画面。
- **窗口尺寸变化**：`containerSize` 变化时按相对进度重新定位或温和重建轨道，避免弹幕截断或错位。

---

## 9. 外观配置、播放器 UI 与交互设计

### 9.1 全局配置（`Kinelum/System/DanmakuAppearanceSettings.swift`）

对齐 [SubtitleAppearanceSettings.swift](../Kinelum/System/SubtitleAppearanceSettings.swift) 的 `@Observable @MainActor` Store 模式，新增 `DanmakuSettingsKey`、`DanmakuSettingsDefaults`、`DanmakuAppearanceStore.shared`：

| 配置项 | Key | 默认值 | 说明 / 取值范围 |
| --- | --- | --- | --- |
| 开关状态 | `Kinelum.danmakuEnabled` | **`false`** | **默认关闭**；切换后持久化，下次播放沿用 |
| 不透明度 | `Kinelum.danmakuOpacity` | `0.85` | `0.20 ... 1.00` |
| 字号 | `Kinelum.danmakuFontSizePoints` | `20.0` | `14 ... 32`（平台缩放：macOS `1.0` / iPad `0.88` / iPhone `0.72`） |
| 字重 | `Kinelum.danmakuFontWeight` | `"semibold"` | 复用 `SubtitleFontWeightOption` |
| 滚动速度 | `Kinelum.danmakuSpeedMultiplier` | `1.0` | `0.5 ... 2.0` |
| 显示区域 | `Kinelum.danmakuDisplayAreaPercent` | `50` | `25`（顶部四分之一）/ `50`（上半屏）/ `75` / `100` |
| 同屏上限 | `Kinelum.danmakuMaxOnScreenCount` | `60` | `20`（精简）/ `60`（标准）/ `120`（密集）/ `0`（不限） |
| 允许重叠 | `Kinelum.danmakuAllowOverlap` | `false` | 默认防重叠 |
| 显示滚动 | `Kinelum.danmakuShowScroll` | `true` | 开关 |
| 显示顶部 | `Kinelum.danmakuShowTop` | `true` | 开关 |
| 显示底部 | `Kinelum.danmakuShowBottom` | `true` | 开关 |
| 显示彩色 | `Kinelum.danmakuShowColored` | `true` | 关闭时统一渲染为白色 |
| 屏蔽词 | `Kinelum.danmakuBlockedKeywords` | `[]` | JSON 数组字符串持久化；支持普通词与 `/regex/` |

### 9.2 播放器层级与控制栏集成

- **`TheaterPlayerView` ZStack 层级**（从底到顶）：
  1. `Color.black`
  2. `TheaterVideoSurface`
  3. **`TheaterDanmakuOverlayView`**（`allowsHitTesting(false)`，仅在 `isEnabled` 且有弹幕时渲染）
  4. `TheaterPlayerOverlays.subtitleOverlay`（字幕始终在弹幕之上）
  5. Loading / Error / Skip Intro / Up Next / Chrome / 各类浮动面板
- **`TheaterPlayerChromeView` 按钮**：
  - 在 `bottomRightControls` 字幕按钮左侧新增弹幕按钮（图标 `text.bubble` / `text.bubble.fill`，开启或面板展开时使用 `theaterAccent` 高亮）；
  - 点击切换 `showDanmakuMenu`，并互斥收起 `showEpisodeSidebar`、`showVideoInfo`、`showSubtitleMenu`、`showSubtitleSettings`；
  - 面板打开期间调用 `session.setDanmakuMenuOpen(true)` 暂停控制栏自动隐藏。

### 9.3 浮动弹幕面板（`TheaterDanmakuMenuPanel`）

完全复用 [TheaterSubtitleMenuPanel.swift](../Kinelum/Views/Player/TheaterSubtitleMenuPanel.swift) 的玻璃态卡片视觉规范与尺寸适配：

- **顶部栏**：图标 + 标题「弹幕」+ 一键总开关 `Toggle` + 当前状态/条数摘要（如「已关闭」「匹配中…」「42,304 条」「未匹配」「Relay 未启用」）+ 关闭按钮。
- **Tab 1 — 匹配与源**：
  - 当前绑定卡片（作品名、集名、来源标签、条数、重新匹配 / 清除绑定按钮）；
  - **时长差异提示条**：若上游 `videoDurationSeconds` 与当前片源 `duration` 偏差 `≥ 15s`，温和提示差值并提供一键应用时间偏移；
  - 自动匹配候选列表（方便一键切换不同平台来源，如腾讯 / B 站 / 爱奇艺）；
  - 内嵌关键词搜索框（提交调用 `search/anime`）→ 点击作品展开 `bangumi/{id}` 分集列表 → 选择即加载并同步保存单集 + 季级绑定。
- **Tab 2 — 外观与时间**：
  - 显示区域分段选择（25% / 50% / 75% / 全屏）；
  - 不透明度、字号、速度滑块；同屏密度预设与「允许重叠」开关；
  - 时间偏移栏（`-1.0s` / `-0.5s` / 当前偏移值按钮点击归零 / `+0.5s` / `+1.0s`），调整立即生效并持久化至当前集 `DanmakuBindingRecord`。
- **Tab 3 — 屏蔽与过滤**：
  - 滚动 / 顶部 / 底部 / 彩色四个快速开关；
  - 屏蔽词输入框（支持普通关键词与 `/regex/`）+ 已添加标签列表（点击删除），变更后立即在后台重算过滤时间轴。

### 9.4 播放生命周期与快捷键

| 事件 | 弹幕行为 |
| --- | --- |
| 首次起播（弹幕关闭） | 不发起任何网络请求，保持零开销 |
| 首次起播（记忆为开启） | 与 `KineCore` 起播并行异步执行四级匹配 |
| 播放中切换开启 | 立即触发匹配与加载（若本集已加载过且仅临时隐藏则零网络直接恢复显示） |
| 播放中切换关闭 | 立即暂停渲染与释放精灵，保留已加载数据以便再次打开时秒恢复 |
| 同集切源（`switchStream`） | **保留当前弹幕与时间偏移**，不重新拉取 |
| 切集（`switchEpisode`） | 取消上一集在途请求、清屏释放精灵；若开关开启则按新集号重跑匹配（命中 Level 1 秒衔接） |
| 窗口关闭（`close()`） | 取消任务、释放弹幕数组与 `CGImage` 精灵缓存 |
| 快捷键 **`D`**（macOS） | 切换弹幕开关并弹出 OSD 提示（同 `C` 切换字幕），同时加入 `TheaterCommands` Playback 菜单 |
| 输入框聚焦保护 | 当弹幕面板搜索框或屏蔽词输入框处于焦点时，忽略 `D` / `C` / `M` / 空格 / 方向键等播放热键，仅保留 `Esc` 关闭面板 |

### 9.5 全局设置页（`SettingsWindowView`）

- **`Playback` 分类**：新增「弹幕」配置区（默认开关、不透明度、字号、速度、显示区域、密度、防重叠、模式/彩色过滤），与播放器内面板共享 `DanmakuAppearanceStore.shared` 实时双向同步。
- **`Network & Cache` 分类**：Relay 健康检测结果增加 `danmu.enabled` 与上游数量展示；总磁盘缓存占用与「清空缓存」自动包含 `DanmakuDiskCache`。

---

## 10. 测试策略与验证标准

遵循仓库约定：全部单元测试使用 **Swift Testing**（`import Testing`、`@Test`、`#expect`、`@Suite(.serialized)`）；SwiftData 使用独立内存配置；网络测试通过 Mock `URLProtocol` 保持完全离线可重复。

| 测试套件 | 核心覆盖用例 |
| --- | --- |
| `DanmakuParserTests` | 无外壳 `comment/{id}` 与带外壳 `comment?url=` 双格式解析；`t` 混合 `Int`/`Double`；`p` 缺段/非法颜色回退；`episodeNumber` 字符串与 `SP`/`PV` 排除；`match` 假匹配（`animeId: 0` / `"链接解析"`）强过滤 |
| `RelayDanmakuClientTests` | `GET`/`POST` HMAC-SHA256 签名（确认 POST Body 不参与签名）；`401` 时钟校准重试；`503 ERR_DANMU_UNAVAILABLE`；`400 ERR_BAD_REQUEST`；`35s` 超时配置；弹幕错误不污染目录 `isCatalogOffline`；`/health` 兼容旧版缺省 `danmu` 字段 |
| `DanmakuDiskCacheTests` | 写入/读取/过期判断/Weak-network Stale 回退；LRU 容量淘汰；单条超限拒绝 |
| `DanmakuCoordinatorTests` | 关闭状态零请求；Level 0 单集记忆优先；Level 1 季级复用 + `episodeNumberOffset`；Level 2 合成中文名 → 真实 `fileName` 回退；Level 3 置信度阈值（低分不误播）；`ERR_DANMU_UNAVAILABLE` 冷却退避；切集取消防乱序覆盖 |
| `DanmakuFilterAndRenderTests` | 模式/彩色过滤；关键词大小写不敏感与合法/非法 `/regex/` 过滤；`lowerBound` 二分查找边界；防碰撞双校验（进屏间距 + 防追尾）；顶部/底部轨道避让字幕高度；时钟锚点插值与 Seek 回溯预填充 |
| `DanmakuBindingStoreTests` | 内存 SwiftData CRUD、单集/季级键隔离、偏移量更新与按 `canonicalKey` 清理 |

**性能验收基准（macOS Release 构建，实测 42,304 条单集样本）：**
- 后台 JSON 解码 + 排序 + 过滤总耗时不阻塞主线程 UI 响应；
- 弹幕关闭/视频暂停/缓冲期间，渲染层 CPU 占用趋近 `0%`；
- 60Hz / 120Hz 滚动播放无明显掉帧，切集/关窗后精灵缓存内存完整释放。

---

## 11. 分阶段实施路线

- **M1 — 基础设施 + 领域解析 + 持久化**：`RelayCatalogClient` 扩展、`ResolvedStream.fileName`、`DanmakuModels` / `Provider` / `DTOs` / `Parser` / `RelayDanmakuProvider` / `DanmakuDiskCache` / `DanmakuBindingRecord` / `DanmakuCoordinator` 及对应 Swift Testing 套件。
- **M2 — 过滤与高性能渲染引擎**：`DanmakuAppearanceSettings`（默认关闭 + 状态记忆）、`DanmakuFilterEngine`、`DanmakuSpriteCache`、`DanmakuRenderEngine`、`TheaterDanmakuOverlayView` 及单测验证。
- **M3 — 播放器交互与全端 UI**：`DanmakuSessionController`、`TheaterPlaybackSession` 联动、`TheaterPlayerView` / `TheaterPlayerChromeView` / `TheaterDanmakuMenuPanel` / `TheaterCommands` / `SettingsWindowView`、`L10n` 中英文词条，并通过 Debug/Release 构建与全量 `KinelumTests` + 线上 Relay 端到端实测。
- **V1.1+（后续迭代）**：本地 `.xml` / `.json` 导入、重复弹幕合并（`×N`）、平台热度后缀清理、可选直连自定义源与发送弹幕。
