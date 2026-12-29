#if os(macOS)
import KineModel
import SwiftUI

struct TheaterPlayerWindowActions {
  let isFullScreen: Bool
  let toggleFullScreen: () -> Void
  let toggleVideoInfo: () -> Void
  let toggleEpisodeSidebar: () -> Void
  let toggleSubtitleSettings: () -> Void
  let presentSubtitleImporter: () -> Void
}

struct TheaterBrowseActions {
  let selectSection: (SidebarSection) -> Void
  let focusSearch: () -> Void
  let openAddSource: () -> Void
  let refreshCurrentView: () -> Void
}

extension FocusedValues {
  @Entry var activeTheaterSession: TheaterPlaybackSession?
  @Entry var theaterPlayerWindowActions: TheaterPlayerWindowActions?
  @Entry var theaterBrowseActions: TheaterBrowseActions?
}

struct TheaterCommands: Commands {
  @FocusedValue(\.activeTheaterSession) private var session
  @FocusedValue(\.theaterPlayerWindowActions) private var playerActions
  @FocusedValue(\.theaterBrowseActions) private var browseActions
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage

  var body: some Commands {
    let _ = appLanguageRaw

    CommandGroup(replacing: .newItem) {
      Button(L10n.t("Add Source")) {
        browseActions?.openAddSource()
      }
      .keyboardShortcut("n", modifiers: .command)
      .disabled(browseActions == nil)
    }

    CommandMenu(L10n.t("Navigate")) {
      Button(L10n.t("Home")) {
        browseActions?.selectSection(.home)
      }
      .keyboardShortcut("1", modifiers: .command)
      .disabled(browseActions == nil)

      Button(L10n.t("Movies")) {
        browseActions?.selectSection(.movies)
      }
      .keyboardShortcut("2", modifiers: .command)
      .disabled(browseActions == nil)

      Button(L10n.t("TV Shows")) {
        browseActions?.selectSection(.tvShows)
      }
      .keyboardShortcut("3", modifiers: .command)
      .disabled(browseActions == nil)

      Button(L10n.t("Watchlist")) {
        browseActions?.selectSection(.lists)
      }
      .keyboardShortcut("4", modifiers: .command)
      .disabled(browseActions == nil)

      Button(L10n.t("Sources")) {
        browseActions?.selectSection(.sources)
      }
      .keyboardShortcut("5", modifiers: .command)
      .disabled(browseActions == nil)

      Divider()

      if session == nil {
        Button(L10n.t("Search")) {
          browseActions?.focusSearch()
        }
        .keyboardShortcut("f", modifiers: .command)
        .disabled(browseActions == nil)

        Button(L10n.t("Refresh")) {
          browseActions?.refreshCurrentView()
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(browseActions == nil)
      } else {
        Button(L10n.t("Search")) {
          browseActions?.focusSearch()
        }
        .disabled(browseActions == nil)

        Button(L10n.t("Refresh")) {
          browseActions?.refreshCurrentView()
        }
        .disabled(browseActions == nil)
      }
    }

    CommandMenu(L10n.t("Playback")) {
      Button(L10n.t(session?.state == .playing ? "Pause" : "Play")) {
        session?.togglePlayPause()
      }
      .disabled(session == nil)

      Divider()

      Button(L10n.t("Previous Episode")) {
        guard let session else { return }
        Task { await session.playPreviousEpisode() }
      }
      .keyboardShortcut(.leftArrow, modifiers: .command)
      .disabled(session?.previousEpisode == nil)

      Button(L10n.t("Next Episode")) {
        guard let session else { return }
        Task { await session.playNextEpisode() }
      }
      .keyboardShortcut(.rightArrow, modifiers: .command)
      .disabled(session?.nextEpisode == nil)

      if session?.activeSkipIntroTarget != nil {
        Button(L10n.t("Skip Intro")) {
          guard let session else { return }
          Task { await session.skipIntro() }
        }
      }

      Divider()

      Button(L10n.t("Skip Forward")) {
        guard let session else { return }
        Task { await session.skip(by: skipIntervalSeconds) }
      }
      .disabled(session == nil)

      Button(L10n.t("Skip Backward")) {
        guard let session else { return }
        Task { await session.skip(by: -skipIntervalSeconds) }
      }
      .disabled(session == nil)

      Button(L10n.t("Next Frame")) {
        session?.stepFrame(forward: true)
      }
      .disabled(session == nil)

      Button(L10n.t("Previous Frame")) {
        session?.stepFrame(forward: false)
      }
      .disabled(session == nil)

      Divider()

      Button(L10n.t("Increase Speed")) {
        session?.adjustRate(by: 0.25)
      }
      .disabled(session == nil)

      Button(L10n.t("Decrease Speed")) {
        session?.adjustRate(by: -0.25)
      }
      .disabled(session == nil)

      Button(L10n.t("Reset Speed (1.0x)")) {
        session?.resetRate()
      }
      .disabled(session == nil)

      Divider()

      Button(L10n.t(session?.danmaku.isEnabled == true ? "Hide Danmaku" : "Show Danmaku")) {
        session?.toggleDanmaku()
      }
      .disabled(session == nil)
    }

    CommandMenu(L10n.t("Audio")) {
      Button(L10n.t("Increase Volume")) {
        session?.adjustVolume(by: 0.05)
      }
      .disabled(session == nil)

      Button(L10n.t("Decrease Volume")) {
        session?.adjustVolume(by: -0.05)
      }
      .disabled(session == nil)

      Button(L10n.t(session?.isMuted == true ? "Unmute" : "Mute")) {
        session?.toggleMute()
      }
      .disabled(session == nil)

      if let session, !session.audioTracks.isEmpty {
        Divider()
        ForEach(session.audioTracks) { track in
          Button {
            session.selectAudioTrack(id: track.id)
          } label: {
            if session.selectedAudioTrackID == track.id {
              Label(track.title, systemImage: "checkmark")
            } else {
              Text(track.title)
            }
          }
        }
      }
    }

    CommandMenu(L10n.t("Video")) {
      if session != nil {
        Button(L10n.t("Rotate Clockwise 90°")) {
          session?.rotateClockwise()
        }
        .keyboardShortcut("r", modifiers: .command)
      } else {
        Button(L10n.t("Rotate Clockwise 90°")) {
          session?.rotateClockwise()
        }
        .disabled(true)
      }

      Button(L10n.t("Rotate Counterclockwise 90°")) {
        session?.rotateCounterClockwise()
      }
      .keyboardShortcut("r", modifiers: [.command, .shift])
      .disabled(session == nil)

      Button(L10n.t("Reset Rotation (0°)")) {
        session?.resetRotation()
      }
      .keyboardShortcut("r", modifiers: [.command, .option])
      .disabled(session == nil)

      Button(
        L10n.t(
          session?.isHorizontallyMirrored == true
            ? "Disable Horizontal Mirror"
            : "Horizontal Mirror"
        )
      ) {
        session?.toggleHorizontalMirror()
      }
      .keyboardShortcut("m", modifiers: [.command, .shift])
      .disabled(session == nil)

      Divider()

      Button(L10n.t(session?.fillsContainer == true ? "Fit to Window" : "Fill Screen")) {
        session?.toggleFillMode()
      }
      .disabled(session == nil)

      if session != nil {
        Button(L10n.t(playerActions?.isFullScreen == true ? "Exit Full Screen" : "Enter Full Screen")) {
          playerActions?.toggleFullScreen()
        }
        .keyboardShortcut("f", modifiers: .command)
        .disabled(playerActions == nil)
      } else {
        Button(L10n.t("Enter Full Screen")) {
          playerActions?.toggleFullScreen()
        }
        .disabled(true)
      }

      Divider()

      Button(L10n.t("Capture Screenshot")) {
        guard let session else { return }
        Task { await session.captureScreenshot(copyToClipboard: false) }
      }
      .keyboardShortcut("s", modifiers: .command)
      .disabled(session == nil)

      Button(L10n.t("Copy Screenshot")) {
        guard let session else { return }
        Task { await session.captureScreenshot(copyToClipboard: true) }
      }
      .keyboardShortcut("s", modifiers: [.command, .shift])
      .disabled(session == nil)

      Button(L10n.t(session?.isPictureInPictureActive == true ? "Exit Picture in Picture" : "Picture in Picture")) {
        session?.togglePictureInPicture()
      }
      .keyboardShortcut("p", modifiers: .command)
      .disabled(session == nil || session?.isPictureInPictureSupported != true)
    }

    CommandMenu(L10n.t("Subtitles")) {
      Button(L10n.t(session?.hasAnyActiveSubtitle == true ? "Hide Subtitles" : "Show Subtitles")) {
        session?.toggleSubtitles()
      }
      .disabled(session == nil)

      Button(L10n.t("Load External Subtitle…")) {
        playerActions?.presentSubtitleImporter()
      }
      .disabled(playerActions == nil)

      Button(L10n.t("Subtitle Appearance")) {
        playerActions?.toggleSubtitleSettings()
      }
      .disabled(playerActions == nil)

      Divider()

      Button(L10n.t("Earlier (-0.1s)")) {
        session?.adjustSubtitleOffset(by: -0.1)
      }
      .disabled(session?.isExternalSubtitleSelected != true)

      Button(L10n.t("Later (+0.1s)")) {
        session?.adjustSubtitleOffset(by: 0.1)
      }
      .disabled(session?.isExternalSubtitleSelected != true)

      Button(L10n.t("Reset Subtitle Offset")) {
        session?.resetSubtitleOffset()
      }
      .disabled(session?.isExternalSubtitleSelected != true || abs(session?.subtitleOffsetSeconds ?? 0) < 0.05)

      if let session, (!session.embeddedSubtitleTracks.isEmpty || !session.externalSubtitles.isEmpty) {
        Divider()

        Section(L10n.t("Primary Subtitle")) {
          Toggle(
            L10n.t("Off"),
            isOn: Binding(
              get: { !session.isSubtitleVisible || (session.selectedEmbeddedSubtitleTrackID == nil && session.selectedExternalSubtitleID == nil) },
              set: { if $0 { session.disableSubtitles(persistPreference: true) } }
            )
          )

          ForEach(session.embeddedSubtitleTracks) { track in
            Toggle(
              track.title,
              isOn: Binding(
                get: { session.isSubtitleVisible && session.selectedEmbeddedSubtitleTrackID == track.id },
                set: { _ in session.selectEmbeddedSubtitle(id: track.id) }
              )
            )
          }

          ForEach(session.externalSubtitles) { sub in
            Toggle(
              sub.title,
              isOn: Binding(
                get: { session.isSubtitleVisible && session.selectedExternalSubtitleID == sub.id },
                set: { _ in Task { await session.selectExternalSubtitle(sub) } }
              )
            )
          }
        }

        if session.hasSelectableSecondarySubtitles {
          Divider()

          Menu(L10n.t("Secondary Subtitle")) {
            Toggle(
              L10n.t("Off"),
              isOn: Binding(
                get: { !session.hasAnyActiveSecondarySubtitle },
                set: { if $0 { session.disableSecondarySubtitles() } }
              )
            )

            if session.canSelectSecondaryEmbeddedSubtitle {
              ForEach(session.availableSecondaryEmbeddedTracks) { track in
                Toggle(
                  track.title,
                  isOn: Binding(
                    get: { session.isSubtitleVisible && session.selectedSecondaryEmbeddedSubtitleTrackID == track.id },
                    set: { _ in session.selectSecondaryEmbeddedSubtitle(id: track.id) }
                  )
                )
              }
            }

            ForEach(session.availableSecondaryServerSubtitles + session.availableSecondaryLocalSubtitles) { sub in
              Toggle(
                sub.title,
                isOn: Binding(
                  get: { session.isSubtitleVisible && session.selectedSecondaryExternalSubtitleID == sub.id },
                  set: { _ in Task { await session.selectSecondaryExternalSubtitle(sub) } }
                )
              )
            }
          }
        }
      }
    }

    CommandGroup(after: .windowArrangement) {
      Button(L10n.t("Video Info")) {
        playerActions?.toggleVideoInfo()
      }
      .keyboardShortcut("i", modifiers: .command)
      .disabled(playerActions == nil)

      Button(L10n.t("Episodes")) {
        playerActions?.toggleEpisodeSidebar()
      }
      .keyboardShortcut("l", modifiers: .command)
      .disabled(
        playerActions == nil
          || ((session?.seasonEpisodes.isEmpty ?? true) && (session?.availableSeasons.isEmpty ?? true))
      )
    }
  }
}
#endif
