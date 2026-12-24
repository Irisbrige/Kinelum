import SwiftUI

struct PersonDetailView: View {
  @Environment(AppContainer.self) private var container
  let personID: Int
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var person: PersonDetail?
  @State private var isLoading = false

  private var cardWidth: CGFloat {
    #if os(iOS)
    112
    #else
    152
    #endif
  }

  private var columns: [GridItem] {
    #if os(iOS)
    [GridItem(.adaptive(minimum: 108, maximum: 132), spacing: 14)]
    #else
    [GridItem(.adaptive(minimum: 150, maximum: 176), spacing: 18)]
    #endif
  }

  var body: some View {
    ZStack {
      TheaterCanvasBackground()

      ScrollView {
        if let person {
          VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .top, spacing: 20) {
              RelayImageView(path: person.profilePath, size: .w342, placeholderSymbol: "person.fill")
                .frame(width: 128, height: 192)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)

              VStack(alignment: .leading, spacing: 8) {
                Text(person.name)
                  .font(.system(size: 28, weight: .heavy, design: .rounded))
                  .foregroundStyle(.white)
                if let birthday = person.birthday {
                  Text(birthday + (person.placeOfBirth.map { " · \($0)" } ?? ""))
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.60))
                }
                if let bio = person.biography {
                  Text(bio)
                    .font(.system(size: 13.5))
                    .lineSpacing(3)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(6)
                }
              }
            }
            .padding(18)
            .background(TheaterTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(TheaterTheme.borderSubtle, lineWidth: 0.8))

            if !person.credits.isEmpty {
              VStack(alignment: .leading, spacing: 14) {
                CinemaSectionHeader(title: "Known For", subtitle: "\(person.credits.count) titles")
                LazyVGrid(columns: columns, spacing: 22) {
                  ForEach(person.credits) { item in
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
          .padding(20)
        } else if isLoading {
          ProgressView("Loading profile...")
            .tint(.white)
            .foregroundStyle(.white.opacity(0.65))
            .frame(maxWidth: .infinity, minHeight: 300)
        }
      }
    }
    .navigationTitle(person?.name ?? "Person")
    #if os(iOS)
    .navigationBarTitleDisplayMode(.inline)
    #endif
    .task(id: personID) {
      isLoading = true
      defer { isLoading = false }
      person = try? await container.catalogProvider.fetchPersonDetail(personID: personID)
    }
  }
}
