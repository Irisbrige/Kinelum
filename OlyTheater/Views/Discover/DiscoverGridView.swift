import SwiftUI

struct DiscoverGridView: View {
  @Environment(AppContainer.self) private var container
  let kind: MediaKind
  var kindBinding: Binding<MediaKind>? = nil
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var genres: [MediaGenre] = []
  @State private var selectedGenreID: Int?
  @State private var sortBy: String = "popularity.desc"
  @State private var items: [MediaSummary] = []
  @State private var currentPage = 1
  @State private var totalPages = 1
  @State private var isLoading = false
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

  private var horizontalPadding: CGFloat {
    #if os(iOS)
    16
    #else
    28
    #endif
  }

  var body: some View {
    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          filterBar

          if let errorMessage, items.isEmpty {
            VStack(spacing: 12) {
              Text(errorMessage)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
                .textSelection(.enabled)
              Button("Retry") {
                Task { await reload() }
              }
              .buttonStyle(CinemaPrimaryButtonStyle(compact: true))
            }
            .frame(maxWidth: .infinity, minHeight: 260)
          } else {
            LazyVGrid(columns: columns, spacing: 22) {
              ForEach(items) { item in
                Button {
                  onSelectMedia(item.canonicalID)
                } label: {
                  PosterCardView(item: item, width: cardWidth)
                }
                .buttonStyle(.plain)
                .onAppear {
                  if item.id == items.last?.id, currentPage < totalPages, !isLoading {
                    Task { await loadNextPage() }
                  }
                }
              }
            }

            if isLoading {
              ProgressView()
                .tint(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
          }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 18)
      }
    }
    .navigationTitle(kindBinding != nil ? "Catalog" : (kind == .movie ? "Movies" : "TV Shows"))
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: kind) {
      await loadGenresAndInitial()
    }
    .onChange(of: selectedGenreID) {
      Task { await reload() }
    }
    .onChange(of: sortBy) {
      Task { await reload() }
    }
  }

  private var filterBar: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 12) {
        if let kindBinding {
          HStack(spacing: 4) {
            mediaKindPill(title: "Movies", target: .movie, binding: kindBinding)
            mediaKindPill(title: "TV Shows", target: .tv, binding: kindBinding)
          }
          .padding(3)
          .background(TheaterTheme.surfaceCard, in: Capsule())
          .overlay(Capsule().strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))
        }

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            sortPill(title: "Popular", value: "popularity.desc")
            sortPill(title: "Top Rated", value: "vote_average.desc")
            sortPill(
              title: "Newest",
              value: kind == .movie ? "primary_release_date.desc" : "first_air_date.desc"
            )
          }
        }
      }

      if !genres.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            genreChip(title: "All Genres", genreID: nil)
            ForEach(genres) { genre in
              genreChip(title: genre.name, genreID: genre.id)
            }
          }
        }
      }
    }
  }

  private func mediaKindPill(title: String, target: MediaKind, binding: Binding<MediaKind>) -> some View {
    let active = binding.wrappedValue == target
    return Button {
      withAnimation(.easeInOut(duration: 0.18)) {
        binding.wrappedValue = target
      }
    } label: {
      Text(title)
        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
        .foregroundStyle(active ? Color.black : .white.opacity(0.78))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(active ? Color.white : .clear, in: Capsule())
    }
    .buttonStyle(.plain)
  }

  private func sortPill(title: String, value: String) -> some View {
    let active = sortBy == value
    return Button {
      sortBy = value
    } label: {
      Text(title)
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(active ? .white : .white.opacity(0.65))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
          Capsule()
            .fill(active ? TheaterTheme.accentBlue.opacity(0.85) : TheaterTheme.surfaceCard)
            .overlay(
              Capsule()
                .strokeBorder(active ? Color.white.opacity(0.3) : TheaterTheme.borderSubtle, lineWidth: 0.8)
            )
        )
    }
    .buttonStyle(.plain)
  }

  private func genreChip(title: String, genreID: Int?) -> some View {
    let isSelected = selectedGenreID == genreID
    return Button {
      selectedGenreID = genreID
    } label: {
      Text(title)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .padding(.horizontal, 11)
        .padding(.vertical, 5.5)
        .background(
          Capsule()
            .fill(isSelected ? Color.white : TheaterTheme.surfaceCard)
            .overlay(
              Capsule()
                .strokeBorder(isSelected ? .clear : TheaterTheme.borderSubtle, lineWidth: 0.8)
            )
        )
        .foregroundStyle(isSelected ? Color.black : .white.opacity(0.82))
    }
    .buttonStyle(.plain)
  }

  private func loadGenresAndInitial() async {
    selectedGenreID = nil
    sortBy = "popularity.desc"
    if let loadedGenres = try? await container.catalogProvider.fetchGenres(kind: kind) {
      genres = loadedGenres
    }
    await reload()
  }

  private func reload() async {
    currentPage = 1
    totalPages = 1
    items = []
    await fetchPage(1, append: false)
  }

  private func loadNextPage() async {
    await fetchPage(currentPage + 1, append: true)
  }

  private func fetchPage(_ page: Int, append: Bool) async {
    isLoading = true
    errorMessage = nil
    defer { isLoading = false }

    let filter = DiscoverFilter(
      kind: kind,
      sortBy: sortBy,
      genreIDs: selectedGenreID.map { [$0] } ?? [],
      minVoteAverage: sortBy == "vote_average.desc" ? 6.5 : nil,
      page: page
    )
    do {
      let result = try await container.catalogProvider.discover(filter)
      currentPage = result.page
      totalPages = result.totalPages
      if append {
        var existing = Set(items.map(\.id))
        let fresh = result.items.filter { existing.insert($0.id).inserted }
        items.append(contentsOf: fresh)
      } else {
        items = result.items
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }
}
