# AGENTS.md

面向 AI 编码代理与协作开发者的 `OlyTheater` 仓库工作指南。

## 项目概览

- **名称与标识**：OlyTheater（`com.irisbrige.OlyTheater`）——面向 Apple 生态的全球影视目录驱动、多播放源聚合影院客户端（类 Rex / Reflix 形态）。
- **生态分工**：
  - **`../OlyPlaybackCore`**：共享播放核心 Swift Package（三层引擎：`AVFoundation` / `DirectSampleBuffer` / `libmpv` + MoltenVK、字幕、截图、缩略图）。
  - **`../OlyTheaterRelay`**：官方 Cloudflare Workers 影视目录中转与边缘缓存服务（负责隐藏 TMDB Key、多级缓存与防重放）。
  - **`OlyTheater`（本仓库）**：完整电影/剧集库浏览、多 Emby 播放源并发聚合与选源、跨源统一进度、影院级播放壳层与 App 内凭据加密保险库。
- **平台与语言**：macOS 首发主力端（工程已预置 iOS / iPadOS / visionOS 多端目标），目标升级至 Swift `6.0`（开启 `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` 与 `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES`）。
- **工程格式**：`OlyTheater.xcodeproj/project.xcproj`（现代 JSON 格式 `.xcproj`，`OlyTheater/`、`OlyTheaterTests/`、`OlyTheaterUITests/` 均使用 `"kind": "folder"` 自动同步，**增删 Swift 文件无需手改工程索引**）。
- **设计文档**：
  - [docs/PRODUCT_DESIGN.md](docs/PRODUCT_DESIGN.md)：完整产品规格、页面交互与 V1.0 验收标准。
  - [docs/TECHNICAL_DESIGN.md](docs/TECHNICAL_DESIGN.md)：四层架构、协议定义、`OlyTheaterRelay` 对接、多源聚合引擎、Emby REST 对接、`CredentialVault` 加密保险库与 SwiftData Schema。

## 构建与测试

```bash
# Debug / Release 构建（macOS）
xcodebuild -project OlyTheater.xcodeproj -scheme OlyTheater -destination 'platform=macOS' -configuration Debug build
xcodebuild -project OlyTheater.xcodeproj -scheme OlyTheater -destination 'platform=macOS' -configuration Release build

# 运行全部单元测试
xcodebuild -project OlyTheater.xcodeproj -scheme OlyTheater -destination 'platform=macOS' -only-testing:OlyTheaterTests test

# 运行单个测试套件
xcodebuild -project OlyTheater.xcodeproj -scheme OlyTheater -destination 'platform=macOS' -only-testing:OlyTheaterTests/<SuiteName> test
```

测试约定：
- 单元测试使用 **Swift Testing**（`import Testing`、`@Test`、`#expect`、`@Suite(.serialized)`）。
- SwiftData 测试必须使用独立名称的内存配置并配合 `@Suite(.serialized)`：
  `ModelConfiguration("...-\(UUID().uuidString)", schema: schema, isStoredInMemoryOnly: true)`。
- 网络层测试（`RelayCatalogClient`、`RelayRequestSigner`、`EmbySourceProvider`、`SourceAggregator`）须通过注入 Mock `URLProtocol` 或 Mock `MediaSourceProvider` 保持离线可重复执行。

## Git 提交约定

- 除非用户明确指定其他分支或流程，创建 git 提交时直接在当前分支提交，不新建分支。

## 核心架构红线（严禁违反）

1. **目录层与播放源彻底解耦**：
   - 全系统以 `CanonicalMediaID`（`tmdb:movie:<id>` / `tmdb:tv:<id>`）为唯一影视身份，串联目录展示、多源解析、观看进度与收藏。
   - `Views/`、`Catalog/` 与 `SourceAggregator` 只能依赖 `MediaSourceProvider`、`ResolvedStream`、`PlaybackTicket` 抽象，**禁止直接引用 Emby 专有 DTO**，确保未来平滑扩展 Jellyfin / Plex / WebDAV / SMB。
2. **多源并发不阻塞**：
   - `SourceAggregator` 通过 `AsyncStream` 增量推送多 Emby 源解析结果，单源超时独立控制（默认 5s），任一源离线或慢响应绝不能阻塞其他在线源展示与起播。
3. **凭据 App 内加密储存**：
   - 所有 Emby 凭据（Token / 密码 / 自定义头）必须通过 `CredentialVault`（`CryptoKit` AES-256-GCM）加密后落盘；256-bit 主密钥由 `LocalSandboxMasterKeyStore` 存于应用沙盒（`Application Support/OlyTheater/.vault-master-v1.key`，权限 `0600` + `HKDF<SHA256>` 派生），不依赖系统 Keychain。
   - **严禁在客户端存储或请求任何 TMDB API Key**（目录访问统一走已部署的 `OlyTheaterRelay`），且严禁将明文 Emby Token/密码写入 SwiftData、UserDefaults 或 `OSLog` 日志。
4. **复用 `OlyPlaybackCore` 规范**：
   - 链接 `../OlyPlaybackCore` 时同时链接 `OlyPlaybackCore` 与 `OlyPlaybackModel`；访问 `OlyPlaybackModel` 类型成员的源文件必须显式 `import OlyPlaybackModel`（受 `MemberImportVisibility` 约束）。
   - 视频宿主交互一律通过 `PlaybackInteractiveView` 协议绑定；向 `OlyPlaybackCore` 传递带鉴权头的流时统一使用 `PlaybackSource(url:httpHeaders:preferredBackend:)`。
   - Hardened Runtime 下必须配置 `com.apple.security.cs.allow-jit`、`com.apple.security.cs.allow-unsigned-executable-memory` 与 `com.apple.security.network.client`（`MPVKit` LuaJIT 必备）。
5. **Swift 6 并发与代码风格**：
   - 重计算、网络请求、JSON 解码、图片下采样、AES-GCM 加解密必须声明在 `nonisolated` 或独立 `actor` 中，并满足 `Sendable`。
   - 统一使用 **2 空格缩进**；用户可见文案统一通过本地化封装读取，禁止硬编码界面文本。
