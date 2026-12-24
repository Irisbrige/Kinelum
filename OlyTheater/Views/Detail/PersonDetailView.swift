import SwiftUI

struct PersonDetailView: View {
  @Environment(AppContainer.self) private var container
  let personID: Int
  let onSelectMedia: (CanonicalMediaID) -> Void

  @State private var person: PersonDetail?
  @State private var isLoading = false

  private let columns = [GridItem(.adaptive(minimum: 150, maximum: 175), spacing: 18)]

  var body: some View {
    ScrollView {
      if let person {
        VStack(alignment: .leading, spacing: 24) {
          HStack(alignment: .top, spacing: 20) {
            RelayImageView(path: person.profilePath, size: .w342, placeholderSymbol: "person.fill")
              .frame(width: 140, height: 210)
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
              Text(person.name)
                .font(.largeTitle.weight(.bold))
              if let birthday = person.birthday {
                Text(birthday + (person.placeOfBirth.map { " · \($0)" } ?? ""))
                  .font(.callout)
                  .foregroundStyle(.secondary)
              }
              if let bio = person.biography {
                Text(bio)
                  .font(.body)
                  .foregroundStyle(.secondary)
                  .lineLimit(6)
              }
            }
          }

          if !person.credits.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
              Text("Known For")
                .font(.title3.weight(.semibold))
              LazyVGrid(columns: columns, spacing: 22) {
                ForEach(person.credits) { item in
                  Button {
                    onSelectMedia(item.canonicalID)
                  } label: {
                    PosterCardView(item: item, width: 150)
                  }
                  .buttonStyle(.plain)
                }
              }
            }
          }
        }
        .padding(24)
      } else if isLoading {
        ProgressView("Loading profile...")
          .frame(maxWidth: .infinity, minHeight: 280)
      }
    }
    .navigationTitle(person?.name ?? "Person")
    .task(id: personID) {
      isLoading = true
      defer { isLoading = false }
      person = try? await container.catalogProvider.fetchPersonDetail(personID: personID)
    }
  }
}
