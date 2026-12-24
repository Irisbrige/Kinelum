import SwiftUI

struct GlobalSearchView: View {
  @Environment(AppContainer.self) private var container
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var query = ""
  @State private var results: [MediaSummary] = []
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

  var body: some View {
    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(spacing: 14) {
              Image(systemName: "magnifyingglass.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(TheaterTheme.accentBlue.opacity(0.8))
              Text("Explore the Global Catalog")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
              Text("Search movies and TV shows across TMDB, then stream from any of your Emby servers.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            }
            .frame(maxWidth: .infinity, minHeight: 360)
          } else if isSearching && results.isEmpty {
            ProgressView("Searching...")
              .tint(.white)
              .foregroundStyle(.white.opacity(0.7))
              .frame(maxWidth: .infinity, minHeight: 260)
          } else if let errorMessage {
            VStack(spacing: 10) {
              Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(TheaterTheme.hdrAmber)
              Text(errorMessage)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
                .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
          } else if results.isEmpty {
            ContentUnavailableView.search(text: query)
          } else {
            CinemaSectionHeader(title: "Results", subtitle: "\(results.count) matches")
            LazyVGrid(columns: columns, spacing: 22) {
              ForEach(results) { item in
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
        .padding(20)
      }
    }
    .navigationTitle("Search")
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .searchable(text: $query, prompt: "Search movies, TV shows...")
    .task(id: query) {
      let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else {
        results = []
        errorMessage = nil
        return
      }
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      await performSearch(trimmed)
    }
  }

  private func performSearch(_ text: String) async {
    isSearching = true
    errorMessage = nil
    defer { isSearching = false }
    do {
      let paged = try await container.catalogProvider.search(query: text, page: 1)
      guard !Task.isCancelled else { return }
      results = paged.items
    } catch {
      guard !Task.isCancelled else { return }
      errorMessage = error.localizedDescription
    }
  }
}
