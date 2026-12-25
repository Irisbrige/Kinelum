import SwiftUI

struct PersonDetailView: View {
  @Environment(AppContainer.self) private var container
  @Environment(\.theaterAccent) private var theaterAccent
  @AppStorage(TheaterSettingsKey.appLanguage) private var appLanguageRaw = TheaterSettingsDefaults.appLanguage
  let personID: Int
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var person: PersonDetail?
  @State private var creditFilter: PersonCreditFilter = .all
  @State private var sortField: PersonCreditSortField = .relevance
  @State private var sortDirection: SortDirection = .descending
  @State private var isBioExpanded = false
  @State private var isLoading = false
  @State private var errorMessage: String?

  private var cardWidth: CGFloat {
    #if os(iOS)
    112
    #else
    178
    #endif
  }

  private var columns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 176, maximum: 204), spacing: 24)]
    #endif
  }

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    36
    #endif
  }

  private var displayedCredits: [PersonCreditItem] {
    person?.filteredAndSortedCredits(
      filter: creditFilter,
      sortField: sortField,
      direction: sortDirection
    ) ?? []
  }

  var body: some View {
    let _ = appLanguageRaw

    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        if let person {
          VStack(alignment: .leading, spacing: 30) {
            profileHeader(person)

            if !person.creditItems.isEmpty {
              filmographySection(person)
            }
          }
          .padding(.horizontal, horizontalPadding)
          #if os(macOS)
          .padding(.top, 58)
          .padding(.bottom, 48)
          #else
          .padding(.vertical, 20)
          #endif
        } else if isLoading {
          ProgressView(L10n.t("Loading profile..."))
            .foregroundStyle(TheaterTheme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 300)
        } else if let errorMessage {
          VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
              .font(.system(size: 28, weight: .light))
              .foregroundStyle(TheaterTheme.hdrAmber)
            Text(errorMessage)
              .font(.callout)
              .foregroundStyle(TheaterTheme.textSecondary)
              .multilineTextAlignment(.center)
              .textSelection(.enabled)
            Button(L10n.t("Retry")) {
              Task { await loadPerson() }
            }
            .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
          }
          .frame(maxWidth: .infinity, minHeight: 280)
          .padding(24)
        }
      }
    }
    .navigationTitle(person?.name ?? L10n.t("Person"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: "\(personID)-\(appLanguageRaw)") {
      await loadPerson()
    }
  }

  private func profileHeader(_ person: PersonDetail) -> some View {
    HStack(alignment: .top, spacing: 24) {
      RelayImageView(path: person.profilePath, size: .w342, placeholderSymbol: "person.fill")
        .frame(width: 104, height: 156)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.6))
        .shadow(color: TheaterTheme.shadowColor, radius: 14, y: 6)

      VStack(alignment: .leading, spacing: 8) {
        Text(person.name)
          .font(.system(size: 28, weight: .light))
          .tracking(-0.4)
          .foregroundStyle(TheaterTheme.textPrimary)

        if let birthday = person.birthday {
          Text(birthday + (person.placeOfBirth.map { " · \($0)" } ?? ""))
            .font(.system(size: 12.5))
            .foregroundStyle(TheaterTheme.textTertiary)
        }

        if let bio = person.biography, !bio.isEmpty {
          Text(bio)
            .font(.system(size: 13.5))
            .lineSpacing(5)
            .foregroundStyle(TheaterTheme.textSecondary)
            .frame(maxWidth: 640, alignment: .leading)
            .lineLimit(isBioExpanded ? nil : 4)
            .onTapGesture {
              withAnimation(.easeInOut(duration: 0.2)) {
                isBioExpanded.toggle()
              }
            }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(20)
    .gallerySculptedSurface(cornerRadius: 16)
  }

  private func filmographySection(_ person: PersonDetail) -> some View {
    let credits = displayedCredits

    return VStack(alignment: .leading, spacing: 18) {
      #if os(macOS)
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .lastTextBaseline, spacing: 18) {
          CinemaSectionHeader(
            title: L10n.t("Movies & TV Shows"),
            subtitle: L10n.format("%lld titles", credits.count)
          )

          HStack(spacing: 14) {
            ForEach(PersonCreditFilter.allCases) { option in
              GalleryTextTabButton(
                title: filterTitle(for: option),
                count: countForFilter(option, in: person),
                isActive: creditFilter == option
              ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                  creditFilter = option
                }
              }
            }
          }

          Rectangle()
            .fill(TheaterTheme.borderSubtle)
            .frame(width: 0.5, height: 13)

          HStack(spacing: 14) {
            macSortTab(for: .relevance)
            macSortTab(for: .releaseDate)
            macSortTab(for: .rating)
          }
        }
        GalleryHairline()
      }
      #else
      CinemaSectionHeader(
        title: L10n.t("Movies & TV Shows"),
        subtitle: L10n.format("%lld titles", credits.count)
      )

      VStack(alignment: .leading, spacing: 10) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(PersonCreditFilter.allCases) { option in
              let isSelected = creditFilter == option
              let count = countForFilter(option, in: person)
              Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                  creditFilter = option
                }
              } label: {
                HStack(spacing: 5) {
                  Text(filterTitle(for: option))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                  Text("\(count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    .opacity(isSelected ? 0.9 : 0.65)
                }
                .foregroundStyle(isSelected ? .white : TheaterTheme.textSecondary)
                .padding(.horizontal, 12)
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
          }
        }

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            iosSortPill(for: .relevance)
            iosSortPill(for: .releaseDate)
            iosSortPill(for: .rating)
          }
        }
      }
      #endif

      if credits.isEmpty {
        Text(L10n.t("No matching titles in this category."))
          .font(.callout)
          .foregroundStyle(TheaterTheme.textSecondary)
          .frame(maxWidth: .infinity, minHeight: 140)
      } else {
        LazyVGrid(columns: columns, spacing: 28) {
          ForEach(credits) { credit in
            Button {
              onSelectMedia(credit.media.canonicalID)
            } label: {
              PosterCardView(
                item: credit.media,
                width: cardWidth,
                isPlayable: container.isMediaPlayable(credit.media.canonicalID)
              )
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
  }

  #if os(macOS)
  private func macSortTab(for field: PersonCreditSortField) -> some View {
    let isActive = sortField == field
    return Button {
      withAnimation(.easeInOut(duration: 0.16)) {
        if sortField == field {
          if field != .relevance {
            sortDirection.toggle()
          }
        } else {
          sortField = field
          sortDirection = .descending
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(sortTitle(for: field))
          .font(.system(size: 12.5, weight: isActive ? .medium : .regular))
        if isActive, field != .relevance {
          Image(systemName: sortDirection == .descending ? "arrow.down" : "arrow.up")
            .font(.system(size: 9.5, weight: .medium))
        }
      }
      .foregroundStyle(isActive ? TheaterTheme.textPrimary : TheaterTheme.textTertiary)
      .padding(.vertical, 4)
    }
    .buttonStyle(.plain)
  }
  #else
  private func iosSortPill(for field: PersonCreditSortField) -> some View {
    let isActive = sortField == field
    return Button {
      withAnimation(.easeInOut(duration: 0.16)) {
        if sortField == field {
          if field != .relevance {
            sortDirection.toggle()
          }
        } else {
          sortField = field
          sortDirection = .descending
        }
      }
    } label: {
      HStack(spacing: 5) {
        Text(sortTitle(for: field))
          .font(.system(size: 12, weight: .semibold, design: .rounded))
        if isActive, field != .relevance {
          Image(systemName: sortDirection == .descending ? "arrow.down" : "arrow.up")
            .font(.system(size: 10, weight: .bold))
        }
      }
      .foregroundStyle(isActive ? TheaterTheme.canvasTop : TheaterTheme.textPrimary.opacity(0.84))
      .padding(.horizontal, 11)
      .padding(.vertical, 5.5)
      .background(
        Capsule()
          .fill(isActive ? TheaterTheme.textPrimary : TheaterTheme.surfaceCard)
          .overlay(
            Capsule()
              .strokeBorder(isActive ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
          )
      )
    }
    .buttonStyle(.plain)
  }
  #endif

  private func countForFilter(_ filter: PersonCreditFilter, in person: PersonDetail) -> Int {
    switch filter {
    case .all: person.creditItems.count
    case .movie: person.creditItems.filter { $0.category == .movie }.count
    case .tv: person.creditItems.filter { $0.category == .tv }.count
    case .other: person.creditItems.filter { $0.category == .other }.count
    }
  }

  private func filterTitle(for filter: PersonCreditFilter) -> String {
    switch filter {
    case .all: L10n.t("All")
    case .movie: L10n.t("Movies")
    case .tv: L10n.t("TV Shows")
    case .other: L10n.t("Other")
    }
  }

  private func sortTitle(for field: PersonCreditSortField) -> String {
    switch field {
    case .relevance: L10n.t("Default")
    case .releaseDate: L10n.t("Release Date")
    case .rating: L10n.t("Rating")
    }
  }

  private func loadPerson() async {
    isLoading = true
    errorMessage = nil
    creditFilter = .all
    sortField = .relevance
    sortDirection = .descending
    defer { isLoading = false }
    do {
      person = try await container.catalogProvider.fetchPersonDetail(personID: personID)
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
