import SwiftUI

struct GlobalSearchView: View {
  private enum SearchScope: String, CaseIterable, Identifiable {
    case all
    case media
    case people

    var id: String { rawValue }

    var title: String {
      switch self {
      case .all: L10n.t("All")
      case .media: L10n.t("Movies & TV Shows")
      case .people: L10n.t("People")
      }
    }
  }

  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let onSelectMedia: (CanonicalMediaID) -> Void
  let onSelectPerson: (Int) -> Void

  @State private var query = ""
  @State private var scope: SearchScope = .all
  @State private var mediaResults: [MediaSummary] = []
  @State private var peopleResults: [PersonSummary] = []
  @State private var isSearching = false
  @State private var errorMessage: String?

  private var cardWidth: CGFloat {
    #if os(iOS)
    112
    #else
    160
    #endif
  }

  private var columns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 158, maximum: 184), spacing: 20)]
    #endif
  }

  private var personGridColumns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 156, maximum: 220), spacing: 12)]
    #else
    [GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 14)]
    #endif
  }

  private var hasAnyResult: Bool {
    !mediaResults.isEmpty || !peopleResults.isEmpty
  }

  private var showPeopleSection: Bool {
    !peopleResults.isEmpty && (scope == .all || scope == .people)
  }

  private var showMediaSection: Bool {
    !mediaResults.isEmpty && (scope == .all || scope == .media)
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(spacing: 14) {
              Image(systemName: "magnifyingglass.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(theaterAccent.opacity(0.85))
              Text(L10n.t("Explore the Global Catalog"))
                .font(.title3.weight(.bold))
                .foregroundStyle(TheaterTheme.textPrimary)
              Text(L10n.t("Search movies, TV shows, and people across TMDB, then stream from any of your Emby servers."))
                .font(.callout)
                .foregroundStyle(TheaterTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
            }
            .frame(maxWidth: .infinity, minHeight: 360)
          } else if isSearching && !hasAnyResult {
            ProgressView(L10n.t("Searching..."))
              .foregroundStyle(TheaterTheme.textSecondary)
              .frame(maxWidth: .infinity, minHeight: 260)
          } else if let errorMessage {
            VStack(spacing: 10) {
              Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(TheaterTheme.hdrAmber)
              Text(errorMessage)
                .font(.callout)
                .foregroundStyle(TheaterTheme.textSecondary)
                .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
          } else if !hasAnyResult {
            ContentUnavailableView.search(text: query)
          } else {
            if !peopleResults.isEmpty && !mediaResults.isEmpty {
              scopeFilterBar
            }

            if showPeopleSection {
              VStack(alignment: .leading, spacing: 14) {
                CinemaSectionHeader(
                  title: L10n.t("People"),
                  subtitle: L10n.format("%lld people", peopleResults.count)
                )

                if scope == .people {
                  LazyVGrid(columns: personGridColumns, spacing: 14) {
                    ForEach(peopleResults) { person in
                      personCard(person)
                    }
                  }
                } else {
                  ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                      ForEach(peopleResults) { person in
                        personCard(person)
                          .frame(width: 240)
                      }
                    }
                    .padding(.vertical, 2)
                  }
                }
              }
            }

            if showMediaSection {
              VStack(alignment: .leading, spacing: 14) {
                CinemaSectionHeader(
                  title: peopleResults.isEmpty ? L10n.t("Results") : L10n.t("Movies & TV Shows"),
                  subtitle: L10n.format("%lld matches", mediaResults.count)
                )
                LazyVGrid(columns: columns, spacing: 22) {
                  ForEach(mediaResults) { item in
                    Button {
                      onSelectMedia(item.canonicalID)
                    } label: {
                      PosterCardView(item: item, width: cardWidth)
                    }
                    .buttonStyle(.plain)
                  }
                }
              }
            }
          }
        }
        .padding(20)
      }
    }
    .navigationTitle(L10n.t("Search"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .searchable(text: $query, prompt: L10n.t("Search movies, TV shows, people..."))
    .task(id: "\(query)-\(appLanguageRaw)") {
      let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else {
        mediaResults = []
        peopleResults = []
        errorMessage = nil
        scope = .all
        return
      }
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      await performSearch(trimmed)
    }
  }

  private var scopeFilterBar: some View {
    HStack(spacing: 8) {
      ForEach(SearchScope.allCases) { option in
        let isSelected = scope == option
        Button {
          withAnimation(.easeInOut(duration: 0.16)) {
            scope = option
          }
        } label: {
          Text(option.title)
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(isSelected ? .white : TheaterTheme.textSecondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .background(
              Capsule()
                .fill(isSelected ? theaterAccent : TheaterTheme.surfaceCard)
                .overlay(
                  Capsule()
                    .strokeBorder(isSelected ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
                )
            )
        }
        .buttonStyle(.plain)
      }
      Spacer()
    }
  }

  private func personCard(_ person: PersonSummary) -> some View {
    Button {
      onSelectPerson(person.id)
    } label: {
      HStack(spacing: 12) {
        RelayImageView(path: person.profilePath, size: .w185, placeholderSymbol: "person.fill")
          .frame(width: 58, height: 58)
          .clipShape(Circle())
          .overlay(Circle().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 1))

        VStack(alignment: .leading, spacing: 3) {
          Text(person.name)
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .foregroundStyle(TheaterTheme.textPrimary)
            .lineLimit(1)

          if let dept = person.knownForDepartment {
            Text(dept)
              .font(.system(size: 11, weight: .semibold, design: .rounded))
              .foregroundStyle(theaterAccent)
              .lineLimit(1)
          }

          if !person.knownForTitles.isEmpty {
            Text(person.knownForTitles.joined(separator: " · "))
              .font(.caption2)
              .foregroundStyle(TheaterTheme.textTertiary)
              .lineLimit(1)
          }
        }

        Spacer(minLength: 0)

        Image(systemName: "chevron.right")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(TheaterTheme.textTertiary)
      }
      .padding(11)
      .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.85))
      .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private func performSearch(_ text: String) async {
    isSearching = true
    errorMessage = nil
    defer { isSearching = false }
    do {
      let paged = try await container.catalogProvider.search(query: text, page: 1)
      guard !Task.isCancelled else { return }
      mediaResults = paged.media
      peopleResults = paged.people
      if peopleResults.isEmpty && scope == .people {
        scope = .all
      } else if mediaResults.isEmpty && scope == .media {
        scope = .all
      }
    } catch {
      guard !Task.isCancelled else { return }
      errorMessage = error.localizedDescription
    }
  }
}
