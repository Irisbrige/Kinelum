import SwiftUI

struct DiscoverGridView: View {
  @Environment(AppContainer.self) private var container
  let kind: MediaKind
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var genres: [MediaGenre] = []
  @State private var selectedGenreID: Int?
  @State private var sortBy: String = "popularity.desc"
  @State private var items: [MediaSummary] = []
  @State private var currentPage = 1
  @State private var totalPages = 1
  @State private var isLoading = false
  @State private var errorMessage: String?

  private let columns = [GridItem(.adaptive(minimum: 156, maximum: 180), spacing: 18)]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        filterBar

        if let errorMessage, items.isEmpty {
          VStack(spacing: 12) {
            Text(errorMessage)
              .font(.callout)
              .foregroundStyle(.secondary)
            Button("Retry") {
              Task { await reload() }
            }
            .buttonStyle(.borderedProminent)
          }
          .frame(maxWidth: .infinity, minHeight: 240)
        } else {
          LazyVGrid(columns: columns, spacing: 22) {
            ForEach(items) { item in
              Button {
                onSelectMedia(item.canonicalID)
              } label: {
                PosterCardView(item: item)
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
              .frame(maxWidth: .infinity)
              .padding(.vertical, 20)
          }
        }
      }
      .padding(24)
    }
    .navigationTitle(kind == .movie ? "Movies" : "TV Shows")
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
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Picker("Sort", selection: $sortBy) {
          Text("Popular").tag("popularity.desc")
          Text("Top Rated").tag("vote_average.desc")
          Text("Newest").tag(kind == .movie ? "primary_release_date.desc" : "first_air_date.desc")
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 320)

        Spacer()
      }

      if !genres.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            genreChip(title: "All", genreID: nil)
            ForEach(genres) { genre in
              genreChip(title: genre.name, genreID: genre.id)
            }
          }
        }
      }
    }
  }

  private func genreChip(title: String, genreID: Int?) -> some View {
    let isSelected = selectedGenreID == genreID
    return Button {
      selectedGenreID = genreID
    } label: {
      Text(title)
        .font(.caption.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
          isSelected ? Color.accentColor : Color.secondary.opacity(0.15),
          in: Capsule()
        )
        .foregroundStyle(isSelected ? .white : .primary)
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
