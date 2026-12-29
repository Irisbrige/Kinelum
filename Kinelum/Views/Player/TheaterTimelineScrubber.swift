import CoreGraphics
import KineCore
import KineModel
import SwiftUI

/// 底部极简时间轴进度条与精确拖动条（支持可选缩略图预览与优雅降级）
struct TheaterTimelineScrubber: View {
  let session: TheaterPlaybackSession
  @Binding var isScrubbing: Bool
  @Binding var scrubTime: TimeInterval
  var externalScrubTime: TimeInterval? = nil

  @State private var isTimelineHovering = false
  @State private var timelineHoverFraction: Double?
  @State private var previewImage: CGImage?
  @State private var previewTask: Task<Void, Never>?

  private var displayedTime: TimeInterval {
    if isScrubbing { return scrubTime }
    return externalScrubTime ?? session.currentTime
  }

  private var progressFraction: Double {
    guard session.duration > 0 else { return 0 }
    return min(max(displayedTime / session.duration, 0), 1)
  }

  private var bufferedFraction: Double {
    guard session.duration > 0 else { return 0 }
    return min(max(session.bufferedTime / session.duration, 0), 1)
  }

  private var activePreviewFraction: Double? {
    guard session.duration > 0 else { return nil }
    return isScrubbing ? progressFraction : timelineHoverFraction
  }

  var body: some View {
    HStack(spacing: 10) {
      Text(MediaMetadata.formatTime(displayedTime))
        .font(.system(size: 11.5, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
        .foregroundStyle(.white.opacity(0.95))
        .shadow(color: .black.opacity(0.85), radius: 3, y: 1)
        .frame(width: 50, alignment: .trailing)

      timelineTrack

      Text("-\(MediaMetadata.formatTime(max(session.duration - displayedTime, 0)))")
        .font(.system(size: 11.5, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
        .foregroundStyle(.white.opacity(0.84))
        .shadow(color: .black.opacity(0.85), radius: 3, y: 1)
        .frame(width: 54, alignment: .leading)
    }
    .padding(.vertical, 2)
    .onHover { hovering in
      session.setControlsHovering(hovering)
    }
    .onDisappear {
      cancelPreview()
    }
  }

  private var timelineTrack: some View {
    GeometryReader { geo in
      let width = max(geo.size.width, 1)
      let isActive = isScrubbing || isTimelineHovering
      let trackHeight: CGFloat = isActive ? 6 : 4
      let knobSize: CGFloat = isActive ? 13 : 9
      let knobOffset = min(max(width * progressFraction - knobSize * 0.5, 0), max(width - knobSize, 0))

      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.white.opacity(0.22))
          .frame(height: trackHeight)

        Capsule()
          .fill(Color.white.opacity(0.36))
          .frame(width: width * bufferedFraction, height: trackHeight)

        Capsule()
          .fill(Color.white)
          .frame(width: width * progressFraction, height: trackHeight)

        if let hoverFrac = timelineHoverFraction, !isScrubbing {
          Rectangle()
            .fill(Color.white.opacity(0.75))
            .frame(width: 1.5, height: 10)
            .offset(x: min(max(width * hoverFrac - 0.75, 0), max(width - 1.5, 0)))
        }

        Circle()
          .fill(Color.white)
          .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
          .frame(width: knobSize, height: knobSize)
          .offset(x: knobOffset)

        if let bubbleFrac = activePreviewFraction {
          let bubbleTime = bubbleFrac * session.duration
          previewBubble(time: bubbleTime)
            .fixedSize()
            .position(
              x: previewCenterX(for: bubbleFrac, trackWidth: width),
              y: previewImage != nil ? -64 : -14
            )
            .allowsHitTesting(false)
        }
      }
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .onContinuousHover { phase in
        switch phase {
        case let .active(location):
          isTimelineHovering = true
          let frac = min(max(location.x / width, 0), 1)
          timelineHoverFraction = frac
          session.notifyUserActivity()
          requestThumbnailIfSupported(at: frac * session.duration)
        case .ended:
          isTimelineHovering = false
          timelineHoverFraction = nil
          if !isScrubbing {
            cancelPreview()
          }
        }
      }
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            guard session.duration > 0 else { return }
            if !isScrubbing {
              isScrubbing = true
              session.setInteractingWithControls(true)
            }
            let frac = min(max(value.location.x / width, 0), 1)
            scrubTime = frac * session.duration
            requestThumbnailIfSupported(at: scrubTime)
          }
          .onEnded { value in
            guard session.duration > 0 else {
              isScrubbing = false
              session.setInteractingWithControls(false)
              cancelPreview()
              return
            }
            let frac = min(max(value.location.x / width, 0), 1)
            let target = frac * session.duration
            scrubTime = target
            isScrubbing = false
            session.setInteractingWithControls(false)
            cancelPreview()
            Task { await session.seek(to: target, precise: true) }
          }
      )
      .animation(.easeOut(duration: 0.12), value: isActive)
    }
    .frame(height: 22)
  }

  private func previewCenterX(for fraction: Double, trackWidth: CGFloat) -> CGFloat {
    let halfWidth: CGFloat = previewImage != nil ? 86 : 30
    return min(max(trackWidth * fraction, halfWidth), max(trackWidth - halfWidth, halfWidth))
  }

  @ViewBuilder
  private func previewBubble(time: TimeInterval) -> some View {
    VStack(spacing: 5) {
      if let previewImage {
        Image(decorative: previewImage, scale: 1.0)
          .resizable()
          .scaledToFill()
          .scaleEffect(x: session.isHorizontallyMirrored ? -1 : 1, y: 1)
          .frame(width: 160, height: 90)
          .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.9)
          )
          .shadow(color: .black.opacity(0.55), radius: 10, y: 4)
      }

      Text(MediaMetadata.formatTime(time))
        .font(.system(size: 10.5, weight: .semibold, design: TheaterTheme.fontDesign).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.black.opacity(0.84), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
    }
  }

  private func requestThumbnailIfSupported(at time: TimeInterval) {
    guard let generator = session.thumbnailGenerator, session.duration > 0 else {
      previewImage = nil
      return
    }
    let rotation = session.rotation
    previewTask?.cancel()
    previewTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(70))
      guard !Task.isCancelled else { return }
      let img = await generator.thumbnail(at: time, rotation: rotation)
      guard !Task.isCancelled else { return }
      if let img {
        previewImage = img
      }
    }
  }

  private func cancelPreview() {
    previewTask?.cancel()
    previewTask = nil
    previewImage = nil
    if let generator = session.thumbnailGenerator {
      Task {
        await generator.cancelAll()
      }
    }
  }
}
