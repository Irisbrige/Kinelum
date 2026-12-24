import SwiftUI

struct GlobalSearchView: View {
  @Environment(AppContainer.self) private var container
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var query = ""
  @State private var results: [MediaSummary] = []
  @State private var isSearching = false
  @State private var errorMessage: String?

  private let columns = [GridItem(.adaptive(minimum: 156, maximum: 180), spacing: 18)]

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          ContentUnavailableView(
            "Search Movies & TV Shows",
            systemImage: "magnifyingglass",
            description: Text("Browse the complete global catalog via OlyTheaterRelay.")
          )
          .frame(maxWidth: .infinity, minHeight: 320)
        } else if isSearching && results.isEmpty {
          ProgressView("Searching...")
            .frame(maxWidth: .infinity, minHeight: 240)
        } else if let errorMessage {
          ContentUnavailableView(
            "Search Failed",
            systemImage: "exclamationmark.triangle",
            description: Text(errorMessage)
          )
        } else if results.isEmpty {
          ContentUnavailableView.search(text: query)
        } else {
          LazyVGrid(columns: columns, spacing: 22) {
            ForEach(results) { item in
              Button {
                onSelectMedia(item.canonicalID)
              } label: {
                PosterCardView(item: item)
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
      .padding(24)
    }
    .navigationTitle("Search")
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
