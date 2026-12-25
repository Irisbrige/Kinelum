import SwiftUI

/// 右侧非模态选集侧边栏（支持多季切换与跨季点播）
struct TheaterEpisodeSidebar: View {
  @Environment(\.theaterAccent) private var theaterAccent
  let session: TheaterPlaybackSession
  let width: CGFloat
  let onClose: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      #if os(iOS)
      Color.black.opacity(0.001)
        .contentShape(Rectangle())
        .onTapGesture {
          onClose()
        }
      #else
      Spacer(minLength: 0)
      #endif

      VStack(spacing: 0) {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(L10n.t("Episodes"))
              .font(.system(size: 16, weight: .bold, design: TheaterTheme.fontDesign))
              .foregroundStyle(.white)
            if let s = session.displayedSeasonNumber ?? session.currentSeasonNumber {
              Text(L10n.format("Season %lld · %lld episodes", s, session.displayedSeasonEpisodes.count))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
            }
          }
          Spacer()
          Button {
            onClose()
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(.white.opacity(0.9))
              .frame(width: 28, height: 28)
              .background(Color.white.opacity(0.12), in: Circle())
          }
          .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)

        if session.availableSeasons.count > 1 {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              ForEach(session.availableSeasons) { season in
                let isSelected = (session.displayedSeasonNumber ?? session.currentSeasonNumber) == season.seasonNumber
                Button {
                  Task { await session.switchDisplayedSeason(to: season.seasonNumber) }
                } label: {
                  Text(season.name)
                    .font(.system(size: 11.5, weight: .semibold, design: TheaterTheme.fontDesign))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.72))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                      Capsule()
                        .fill(isSelected ? theaterAccent : Color.white.opacity(0.1))
                    )
                }
                .buttonStyle(.plain)
              }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
          }
        }

        Divider()
          .overlay(Color.white.opacity(0.12))

        if session.isLoadingSeason {
          ProgressView()
            .tint(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ScrollViewReader { proxy in
            ScrollView {
              LazyVStack(spacing: 10) {
                ForEach(session.displayedSeasonEpisodes) { ep in
                  let isCurrent = ep.seasonNumber == session.currentSeasonNumber && ep.episodeNumber == session.currentEpisodeNumber
                  Button {
                    guard !isCurrent else { return }
                    Task { await session.switchEpisode(to: ep) }
                  } label: {
                    HStack(spacing: 10) {
                      ZStack(alignment: .bottomTrailing) {
                        RelayImageView(path: ep.stillPath, size: .w780, placeholderSymbol: "play.rectangle")
                          .frame(width: 96, height: 54)
                          .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                        if isCurrent {
                          Image(systemName: "waveform")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(theaterAccent, in: Circle())
                            .padding(4)
                        }
                      }

                      VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                          Text("E\(ep.episodeNumber)")
                            .font(.system(size: 11, weight: .bold, design: TheaterTheme.fontDesign).monospacedDigit())
                            .foregroundStyle(isCurrent ? theaterAccent : .white.opacity(0.65))
                          if let runtime = ep.runtimeMinutes, runtime > 0 {
                            Text("· \(runtime)m")
                              .font(.caption2.monospacedDigit())
                              .foregroundStyle(.white.opacity(0.45))
                          }
                        }
                        Text(ep.name)
                          .font(.system(size: 13, weight: .semibold, design: TheaterTheme.fontDesign))
                          .foregroundStyle(.white)
                          .lineLimit(2)
                          .multilineTextAlignment(.leading)
                        if let overview = ep.overview, !overview.isEmpty {
                          Text(overview)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        }
                      }
                      Spacer(minLength: 0)
                    }
                    .padding(9)
                    .background(
                      RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isCurrent ? theaterAccent.opacity(0.18) : Color.white.opacity(0.06))
                        .overlay(
                          RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(isCurrent ? theaterAccent.opacity(0.6) : Color.white.opacity(0.1), lineWidth: 0.9)
                        )
                    )
                  }
                  .buttonStyle(.plain)
                  .id(ep.id)
                }
              }
              .padding(14)
            }
            .onAppear {
              if let current = session.displayedSeasonEpisodes.first(where: {
                $0.seasonNumber == session.currentSeasonNumber && $0.episodeNumber == session.currentEpisodeNumber
              }) {
                proxy.scrollTo(current.id, anchor: .center)
              }
            }
          }
        }
      }
      .frame(width: width)
      .frame(maxHeight: .infinity)
      .background {
        ZStack {
          Rectangle().fill(.ultraThinMaterial)
          Color.black.opacity(0.55)
        }
        .ignoresSafeArea(edges: .vertical)
      }
      .overlay(alignment: .leading) {
        Rectangle()
          .fill(Color.white.opacity(0.14))
          .frame(width: 0.8)
          .ignoresSafeArea(edges: .vertical)
      }
      .shadow(color: .black.opacity(0.55), radius: 24, x: -8)
      .onHover { hovering in
        session.setControlsHovering(hovering)
      }
    }
  }
}
