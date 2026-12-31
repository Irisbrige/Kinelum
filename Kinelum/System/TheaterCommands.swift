#if os(macOS)
import KineModel
import SwiftUI

struct TheaterBrowseActions {
  let selectSection: (SidebarSection) -> Void
  let focusSearch: () -> Void
  let openAddSource: () -> Void
  let refreshCurrentView: () -> Void
}

extension FocusedValues {
  @Entry var theaterBrowseActions: TheaterBrowseActions?
}

struct TheaterCommands: Commands {
  let container: AppContainer
  @FocusedValue(\.theaterBrowseActions) private var browseActions
  @AppStorage(TheaterSettingsKey.skipIntervalSeconds) private var skipIntervalSeconds = TheaterSettingsDefaults.skipIntervalSeconds
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage

  private var session: TheaterPlaybackSession? {
    container.activePlaybackSession
  }

  var body: some Commands {
    let _ = appLanguageRaw
    let _ = container.playbackCommandsRevision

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
        container.activePlaybackSession?.togglePlayPause()
      }
      .disabled(session == nil)

      Divider()

      Button(L10n.t("Previous Episode")) {
        guard let active = container.activePlaybackSession else { return }
        Task { await active.playPreviousEpisode() }
      }
      .keyboardShortcut(.leftArrow, modifiers: .command)
      .disabled(session?.previousEpisode == nil)

      Button(L10n.t("Next Episode")) {
        guard let active = container.activePlaybackSession else { return }
        Task { await active.playNextEpisode() }
      }
      .keyboardShortcut(.rightArrow, modifiers: .command)
      .disabled(session?.nextEpisode == nil)

      if session?.activeSkipIntroTarget != nil {
        Button(L10n.t("Skip Intro")) {
          guard let active = container.activePlaybackSession else { return }
          Task { await active.skipIntro() }
        }
      }

      Divider()

      Button(L10n.t("Skip Forward")) {
        guard let active = container.activePlaybackSession else { return }
        Task { await active.skip(by: skipIntervalSeconds) }
      }
      .disabled(session == nil)

      Button(L10n.t("Skip Backward")) {
        guard let active = container.activePlaybackSession else { return }
        Task { await active.skip(by: -skipIntervalSeconds) }
      }
      .disabled(session == nil)

      Button(L10n.t("Next Frame")) {
        container.activePlaybackSession?.stepFrame(forward: true)
      }
      .disabled(session == nil)

      Button(L10n.t("Previous Frame")) {
        container.activePlaybackSession?.stepFrame(forward: false)
      }
      .disabled(session == nil)

      Divider()

      Button(L10n.t("Increase Speed")) {
        container.activePlaybackSession?.adjustRate(by: 0.25)
      }
      .disabled(session == nil)

      Button(L10n.t("Decrease Speed")) {
        container.activePlaybackSession?.adjustRate(by: -0.25)
      }
      .disabled(session == nil)

      Button(L10n.t("Reset Speed (1.0x)")) {
        container.activePlaybackSession?.resetRate()
      }
      .disabled(session == nil)

      Divider()

      Button(L10n.t(session?.danmaku.isEnabled == true ? "Hide Danmaku" : "Show Danmaku")) {
        container.activePlaybackSession?.toggleDanmaku()
      }
      .disabled(session == nil)
    }

    CommandMenu(L10n.t("Audio")) {
      Button(L10n.t("Increase Volume")) {
        container.activePlaybackSession?.adjustVolume(by: 0.05)
      }
      .disabled(session == nil)

      Button(L10n.t("Decrease Volume")) {
        container.activePlaybackSession?.adjustVolume(by: -0.05)
      }
      .disabled(session == nil)

      Button(L10n.t(session?.isMuted == true ? "Unmute" : "Mute")) {
        container.activePlaybackSession?.toggleMute()
      }
      .disabled(session == nil)

      if let currentSession = session, !currentSession.audioTracks.isEmpty {
        Divider()
        ForEach(currentSession.audioTracks) { track in
          Button {
            container.activePlaybackSession?.selectAudioTrack(id: track.id)
          } label: {
            if container.activePlaybackSession?.selectedAudioTrackID == track.id {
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
          container.activePlaybackSession?.rotateClockwise()
        }
        .keyboardShortcut("r", modifiers: .command)
      } else {
        Button(L10n.t("Rotate Clockwise 90°")) {}
          .disabled(true)
      }

      Button(L10n.t("Rotate Counterclockwise 90°")) {
        container.activePlaybackSession?.rotateCounterClockwise()
      }
      .keyboardShortcut("r", modifiers: [.command, .shift])
      .disabled(session == nil)

      Button(L10n.t("Reset Rotation (0°)")) {
        container.activePlaybackSession?.resetRotation()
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
        container.activePlaybackSession?.toggleHorizontalMirror()
      }
      .keyboardShortcut("m", modifiers: [.command, .shift])
      .disabled(session == nil)

      Divider()

      Button(L10n.t(session?.fillsContainer == true ? "Fit to Window" : "Fill Screen")) {
        container.activePlaybackSession?.toggleFillMode()
      }
      .disabled(session == nil)

      if session != nil {
        Button(L10n.t(session?.isWindowFullScreen == true ? "Exit Full Screen" : "Enter Full Screen")) {
          container.activePlaybackSession?.requestToggleFullScreen()
        }
        .keyboardShortcut("f", modifiers: .command)
        .disabled(session == nil)
      } else {
        Button(L10n.t("Enter Full Screen")) {}
          .disabled(true)
      }

      Divider()

      Button(L10n.t("Capture Screenshot")) {
        guard let active = container.activePlaybackSession else { return }
        Task { await active.captureScreenshot(copyToClipboard: false) }
      }
      .keyboardShortcut("s", modifiers: .command)
      .disabled(session == nil)

      Button(L10n.t("Copy Screenshot")) {
        guard let active = container.activePlaybackSession else { return }
        Task { await active.captureScreenshot(copyToClipboard: true) }
      }
      .keyboardShortcut("s", modifiers: [.command, .shift])
      .disabled(session == nil)

      Button(L10n.t(session?.isPictureInPictureActive == true ? "Exit Picture in Picture" : "Picture in Picture")) {
        container.activePlaybackSession?.togglePictureInPicture()
      }
      .keyboardShortcut("p", modifiers: .command)
      .disabled(session == nil || session?.isPictureInPictureSupported != true)
    }

    CommandMenu(L10n.t("Subtitles")) {
      Button(L10n.t(session?.hasAnyActiveSubtitle == true ? "Hide Subtitles" : "Show Subtitles")) {
        container.activePlaybackSession?.toggleSubtitles()
      }
      .disabled(session == nil)

      Button(L10n.t("Load External Subtitle…")) {
        container.activePlaybackSession?.requestPresentSubtitleImporter()
      }
      .disabled(session == nil)

      Button(L10n.t("Subtitle Appearance")) {
        container.activePlaybackSession?.requestToggleSubtitleSettings()
      }
      .disabled(session == nil)

      Divider()

      Button(L10n.t("Earlier (-0.1s)")) {
        container.activePlaybackSession?.adjustSubtitleOffset(by: -0.1)
      }
      .disabled(session?.isExternalSubtitleSelected != true)

      Button(L10n.t("Later (+0.1s)")) {
        container.activePlaybackSession?.adjustSubtitleOffset(by: 0.1)
      }
      .disabled(session?.isExternalSubtitleSelected != true)

      Button(L10n.t("Reset Subtitle Offset")) {
        container.activePlaybackSession?.resetSubtitleOffset()
      }
      .disabled(session?.isExternalSubtitleSelected != true || abs(session?.subtitleOffsetSeconds ?? 0) < 0.05)

      if let currentSession = session,
         (!currentSession.embeddedSubtitleTracks.isEmpty || !currentSession.externalSubtitles.isEmpty)
      {
        Divider()

        Section(L10n.t("Primary Subtitle")) {
          Toggle(
            L10n.t("Off"),
            isOn: Binding(
              get: {
                guard let active = container.activePlaybackSession else { return true }
                return !active.isSubtitleVisible
                  || (active.selectedEmbeddedSubtitleTrackID == nil && active.selectedExternalSubtitleID == nil)
              },
              set: {
                if $0 {
                  container.activePlaybackSession?.disableSubtitles(persistPreference: true)
                }
              }
            )
          )

          ForEach(currentSession.embeddedSubtitleTracks) { track in
            Toggle(
              track.title,
              isOn: Binding(
                get: {
                  guard let active = container.activePlaybackSession else { return false }
                  return active.isSubtitleVisible && active.selectedEmbeddedSubtitleTrackID == track.id
                },
                set: { _ in
                  container.activePlaybackSession?.selectEmbeddedSubtitle(id: track.id)
                }
              )
            )
          }

          ForEach(currentSession.externalSubtitles) { sub in
            Toggle(
              sub.title,
              isOn: Binding(
                get: {
                  guard let active = container.activePlaybackSession else { return false }
                  return active.isSubtitleVisible && active.selectedExternalSubtitleID == sub.id
                },
                set: { _ in
                  guard let active = container.activePlaybackSession else { return }
                  Task { await active.selectExternalSubtitle(sub) }
                }
              )
            )
          }
        }

        if currentSession.hasSelectableSecondarySubtitles {
          Divider()

          Menu(L10n.t("Secondary Subtitle")) {
            Toggle(
              L10n.t("Off"),
              isOn: Binding(
                get: {
                  guard let active = container.activePlaybackSession else { return true }
                  return !active.hasAnyActiveSecondarySubtitle
                },
                set: {
                  if $0 {
                    container.activePlaybackSession?.disableSecondarySubtitles()
                  }
                }
              )
            )

            if currentSession.canSelectSecondaryEmbeddedSubtitle {
              ForEach(currentSession.availableSecondaryEmbeddedTracks) { track in
                Toggle(
                  track.title,
                  isOn: Binding(
                    get: {
                      guard let active = container.activePlaybackSession else { return false }
                      return active.isSubtitleVisible && active.selectedSecondaryEmbeddedSubtitleTrackID == track.id
                    },
                    set: { _ in
                      container.activePlaybackSession?.selectSecondaryEmbeddedSubtitle(id: track.id)
                    }
                  )
                )
              }
            }

            ForEach(currentSession.availableSecondaryServerSubtitles + currentSession.availableSecondaryLocalSubtitles) { sub in
              Toggle(
                sub.title,
                isOn: Binding(
                  get: {
                    guard let active = container.activePlaybackSession else { return false }
                    return active.isSubtitleVisible && active.selectedSecondaryExternalSubtitleID == sub.id
                  },
                  set: { _ in
                    guard let active = container.activePlaybackSession else { return }
                    Task { await active.selectSecondaryExternalSubtitle(sub) }
                  }
                )
              )
            }
          }
        }
      }
    }

    CommandGroup(after: .windowArrangement) {
      Button(L10n.t("Video Info")) {
        container.activePlaybackSession?.requestToggleVideoInfo()
      }
      .keyboardShortcut("i", modifiers: .command)
      .disabled(session == nil)

      Button(L10n.t("Episodes")) {
        container.activePlaybackSession?.requestToggleEpisodeSidebar()
      }
      .keyboardShortcut("l", modifiers: .command)
      .disabled(
        session == nil
          || ((session?.seasonEpisodes.isEmpty ?? true) && (session?.availableSeasons.isEmpty ?? true))
      )
    }
  }
}
#endif
