#if os(macOS)
import AppKit
import KineModel
import SwiftUI

/// macOS 右上角自定义玻璃态悬停菜单（光标移入自动展开，移出平滑收起）
struct MacPlayerHoverMenu: View {
  @Environment(\.theaterAccent) private var theaterAccent
  let session: TheaterPlaybackSession
  @Binding var isExpanded: Bool
  @Binding var showEpisodeSidebar: Bool
  @Binding var showVideoInfo: Bool
  @Binding var showSubtitleSettings: Bool
  let chromeTopPadding: CGFloat
  let chromeHorizontalPadding: CGFloat
  let episodeSidebarWidth: CGFloat

  @State private var isSourceListExpanded = false
  @State private var isHoveringTrigger = false
  @State private var isHoveringPanel = false
  @State private var closeTask: Task<Void, Never>?

  var body: some View {
    VStack {
      HStack {
        Spacer(minLength: 0)
        VStack(alignment: .trailing, spacing: 0) {
          Button {
            if isExpanded {
              collapseImmediately()
            } else {
              expand()
            }
          } label: {
            Image(systemName: "ellipsis")
              .font(.system(size: 14, weight: .bold))
              .foregroundStyle(isExpanded ? theaterAccent : .white)
              .rotationEffect(.degrees(isExpanded ? 90 : 0))
              .frame(width: 34, height: 34)
              .background {
                ZStack {
                  Circle().fill(.ultraThinMaterial)
                  if isExpanded {
                    Circle().fill(Color.white.opacity(0.12))
                  }
                }
              }
              .overlay(
                Circle().strokeBorder(
                  isExpanded ? theaterAccent.opacity(0.7) : Color.white.opacity(0.22),
                  lineWidth: 0.9
                )
              )
              .shadow(color: .black.opacity(isExpanded ? 0.42 : 0.25), radius: 10, y: 4)
              .animation(.spring(response: 0.26, dampingFraction: 0.8), value: isExpanded)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(L10n.t("More Options"))
          .onHover { hovering in
            isHoveringTrigger = hovering
            updateHoverState()
          }

          if isExpanded {
            VStack(spacing: 0) {
              // 透明过渡桥接区，避免光标从按钮滑向菜单面板时意外断开悬停
              Color.clear
                .frame(width: 232, height: 8)
                .contentShape(Rectangle())

              menuPanel
            }
            .onHover { hovering in
              guard isExpanded || !hovering else { return }
              isHoveringPanel = hovering
              updateHoverState()
            }
            .transition(
              .asymmetric(
                insertion: .scale(scale: 0.90, anchor: .topTrailing)
                  .combined(with: .opacity)
                  .combined(with: .offset(y: -6)),
                removal: .scale(scale: 0.93, anchor: .topTrailing)
                  .combined(with: .opacity)
                  .combined(with: .offset(y: -4))
              )
            )
          }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.top, chromeTopPadding)
    .padding(.trailing, chromeHorizontalPadding + (showEpisodeSidebar ? episodeSidebarWidth + 10 : 0))
    .ignoresSafeArea(edges: .top)
    .onChange(of: isExpanded) { _, expanded in
      if !expanded {
        closeTask?.cancel()
        closeTask = nil
        isHoveringTrigger = false
        isHoveringPanel = false
        isSourceListExpanded = false
      }
    }
    .onDisappear {
      closeTask?.cancel()
      closeTask = nil
    }
  }

  private var menuPanel: some View {
    VStack(alignment: .leading, spacing: 3) {
      if !session.seasonEpisodes.isEmpty || !session.availableSeasons.isEmpty {
        MacHoverMenuRow(
          title: L10n.t("Episodes"),
          systemImage: "list.bullet.rectangle",
          isActive: showEpisodeSidebar,
          accent: theaterAccent
        ) {
          collapseImmediately()
          withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            showVideoInfo = false
            showSubtitleSettings = false
            showEpisodeSidebar.toggle()
          }
        }
      }

      if session.availableStreams.count > 1 {
        MacHoverMenuRow(
          title: L10n.t("Switch Source"),
          systemImage: "server.rack",
          isActive: isSourceListExpanded,
          trailingIcon: "chevron.right",
          trailingRotation: isSourceListExpanded ? 90 : 0,
          accent: theaterAccent
        ) {
          withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            isSourceListExpanded.toggle()
          }
        }

        if isSourceListExpanded {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(session.availableStreams) { stream in
              let isCurrent = stream.id == session.activeStream.id
              let spec = [stream.resolutionBadge, stream.hdrFormat, stream.videoCodec]
                .compactMap { $0 }
                .joined(separator: " · ")
              MacHoverSourceOptionRow(
                sourceName: stream.sourceName,
                specSummary: spec.isEmpty ? nil : spec,
                isSelected: isCurrent,
                accent: theaterAccent
              ) {
                collapseImmediately()
                Task { await session.switchStream(to: stream) }
              }
            }
          }
          .padding(.leading, 10)
          .padding(.vertical, 2)
          .transition(.opacity.combined(with: .move(edge: .top)))
        }
      }

      if !session.seasonEpisodes.isEmpty || !session.availableSeasons.isEmpty || session.availableStreams.count > 1 {
        Divider()
          .overlay(Color.white.opacity(0.12))
          .padding(.vertical, 3)
          .padding(.horizontal, 6)
      }

      MacHoverMenuRow(
        title: session.fillsContainer ? L10n.t("Fit to Window") : L10n.t("Fill Screen"),
        systemImage: session.fillsContainer ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
        isActive: session.fillsContainer,
        accent: theaterAccent
      ) {
        session.toggleFillMode()
      }

      MacHoverMenuRow(
        title: session.rotation == .degrees0 ? L10n.t("Rotate Clockwise 90°") : session.rotation.localizedLabel,
        systemImage: "rotate.right",
        isActive: session.rotation != .degrees0,
        accent: theaterAccent
      ) {
        session.rotateClockwise()
      }

      MacHoverMenuRow(
        title: L10n.t("Horizontal Mirror"),
        systemImage: session.isHorizontallyMirrored
          ? "arrow.left.and.right.righttriangle.left.righttriangle.right.fill"
          : "arrow.left.and.right.righttriangle.left.righttriangle.right",
        isActive: session.isHorizontallyMirrored,
        accent: theaterAccent
      ) {
        session.toggleHorizontalMirror()
      }

      if session.isPictureInPictureSupported {
        MacHoverMenuRow(
          title: session.isPictureInPictureActive ? L10n.t("Exit Picture in Picture") : L10n.t("Picture in Picture"),
          systemImage: session.isPictureInPictureActive ? "pip.exit" : "pip.enter",
          isActive: session.isPictureInPictureActive,
          accent: theaterAccent
        ) {
          collapseImmediately()
          session.togglePictureInPicture()
        }
      }

      Divider()
        .overlay(Color.white.opacity(0.12))
        .padding(.vertical, 3)
        .padding(.horizontal, 6)

      MacHoverMenuRow(
        title: L10n.t("Capture Screenshot"),
        systemImage: "camera",
        accent: theaterAccent
      ) {
        collapseImmediately()
        Task { await session.captureScreenshot(copyToClipboard: false) }
      }

      MacHoverMenuRow(
        title: L10n.t("Copy Screenshot"),
        systemImage: "doc.on.clipboard",
        accent: theaterAccent
      ) {
        collapseImmediately()
        Task { await session.captureScreenshot(copyToClipboard: true) }
      }

      Divider()
        .overlay(Color.white.opacity(0.12))
        .padding(.vertical, 3)
        .padding(.horizontal, 6)

      MacHoverMenuRow(
        title: L10n.t("Subtitle Appearance"),
        systemImage: "textformat.size",
        isActive: showSubtitleSettings,
        accent: theaterAccent
      ) {
        collapseImmediately()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
          showEpisodeSidebar = false
          showVideoInfo = false
          showSubtitleSettings.toggle()
        }
      }

      MacHoverMenuRow(
        title: L10n.t("Video Info"),
        systemImage: "info.circle",
        isActive: showVideoInfo,
        accent: theaterAccent
      ) {
        session.refreshDecodingInfo()
        collapseImmediately()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
          showEpisodeSidebar = false
          showSubtitleSettings = false
          showVideoInfo.toggle()
        }
      }
    }
    .padding(6)
    .frame(width: 232, alignment: .leading)
    .background {
      ZStack {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial)
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.48))
      }
      .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .onTapGesture {}
    }
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.85)
    )
    .shadow(color: .black.opacity(0.5), radius: 22, y: 10)
  }

  private func expand() {
    closeTask?.cancel()
    closeTask = nil
    session.setControlsHovering(true)
    guard !isExpanded else { return }
    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
      isExpanded = true
    }
  }

  private func collapseImmediately() {
    closeTask?.cancel()
    closeTask = nil
    isHoveringTrigger = false
    isHoveringPanel = false
    withAnimation(.spring(response: 0.22, dampingFraction: 0.92)) {
      isExpanded = false
      isSourceListExpanded = false
    }
    session.setControlsHovering(false)
  }

  private func updateHoverState() {
    if isHoveringTrigger || isHoveringPanel {
      expand()
    } else {
      closeTask?.cancel()
      closeTask = Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        guard !isHoveringTrigger, !isHoveringPanel else { return }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.92)) {
          isExpanded = false
          isSourceListExpanded = false
        }
        session.setControlsHovering(false)
      }
    }
  }
}

/// macOS 悬停展开菜单单行操作项
struct MacHoverMenuRow: View {
  let title: String
  let systemImage: String
  var isActive: Bool = false
  var trailingIcon: String? = nil
  var trailingRotation: Double = 0
  let accent: Color
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        Image(systemName: systemImage)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(isActive ? accent : .white.opacity(0.88))
          .frame(width: 18, alignment: .center)

        Text(title)
          .font(.system(size: 12.5, weight: .medium, design: TheaterTheme.fontDesign))
          .foregroundStyle(.white.opacity(0.95))
          .lineLimit(1)

        Spacer(minLength: 8)

        if let trailingIcon {
          Image(systemName: trailingIcon)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.white.opacity(0.6))
            .rotationEffect(.degrees(trailingRotation))
        } else if isActive {
          Image(systemName: "checkmark")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(accent)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .fill(isHovered ? Color.white.opacity(0.14) : Color.clear)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
  }
}

/// macOS 悬停展开菜单内嵌切源选项行
struct MacHoverSourceOptionRow: View {
  let sourceName: String
  let specSummary: String?
  let isSelected: Bool
  let accent: Color
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 1.5) {
          Text(sourceName)
            .font(.system(size: 12, weight: isSelected ? .semibold : .medium, design: TheaterTheme.fontDesign))
            .foregroundStyle(isSelected ? accent : .white.opacity(0.92))
            .lineLimit(1)

          if let specSummary {
            Text(specSummary)
              .font(.system(size: 10, weight: .medium, design: TheaterTheme.fontDesign))
              .foregroundStyle(.white.opacity(0.55))
              .lineLimit(1)
          }
        }

        Spacer(minLength: 6)

        if isSelected {
          Image(systemName: "checkmark")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(accent)
        }
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 5.5)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(isHovered ? Color.white.opacity(0.12) : (isSelected ? accent.opacity(0.12) : Color.clear))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.12)) {
        isHovered = hovering
      }
    }
  }
}

/// 监听 macOS 影院播放窗口全屏与退出状态，并禁用 AppKit 窗口恢复以避免退出或崩溃重开后出现空白播放窗
struct MacPlayerWindowObserver: NSViewRepresentable {
  @Binding var isFullScreen: Bool
  var onApplicationWillTerminate: (() -> Void)?
  var onWindowAttached: ((NSWindow) -> Void)?
  var onBecomeKeyWindow: (() -> Void)?

  func makeNSView(context: Context) -> ObserverView {
    let view = ObserverView()
    applyCallbacks(to: view)
    return view
  }

  func updateNSView(_ nsView: ObserverView, context: Context) {
    applyCallbacks(to: nsView)
  }

  static func dismantleNSView(_ nsView: ObserverView, coordinator: ()) {
    nsView.teardown()
  }

  private func applyCallbacks(to view: ObserverView) {
    view.onFullScreenChange = { fullScreen in
      if isFullScreen != fullScreen {
        isFullScreen = fullScreen
      }
    }
    view.onApplicationWillTerminate = onApplicationWillTerminate
    view.onWindowAttached = onWindowAttached
    view.onBecomeKeyWindow = onBecomeKeyWindow
  }

  final class ObserverView: NSView {
    var onFullScreenChange: ((Bool) -> Void)?
    var onApplicationWillTerminate: (() -> Void)?
    var onWindowAttached: ((NSWindow) -> Void)?
    var onBecomeKeyWindow: (() -> Void)?
    private var tokens: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      clearObservers()
      guard let window else { return }
      // 播放窗为临时会话，禁止系统写入或恢复窗口快照（正常退出与崩溃重启均适用）
      window.isRestorable = false
      window.invalidateRestorableState()
      onWindowAttached?(window)
      onFullScreenChange?(window.styleMask.contains(.fullScreen))

      let center = NotificationCenter.default
      tokens.append(
        center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onFullScreenChange?(true) }
        }
      )
      tokens.append(
        center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onFullScreenChange?(true) }
        }
      )
      tokens.append(
        center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onFullScreenChange?(false) }
        }
      )
      tokens.append(
        center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onFullScreenChange?(false) }
        }
      )
      tokens.append(
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onBecomeKeyWindow?() }
        }
      )
      tokens.append(
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.onApplicationWillTerminate?() }
        }
      )
    }

    func teardown() {
      clearObservers()
      onFullScreenChange = nil
      onApplicationWillTerminate = nil
      onWindowAttached = nil
      onBecomeKeyWindow = nil
    }

    private func clearObservers() {
      for token in tokens {
        NotificationCenter.default.removeObserver(token)
      }
      tokens.removeAll()
    }

    isolated deinit {
      teardown()
    }
  }
}
#endif
