import SwiftUI

struct NoteCard: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                RemoteImage(url: note.coverURL, maxPixel: 540)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(note.aspectRatio, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

                if note.isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.35), in: Circle())
                        .padding(6)
                }
            }

            Text(note.title)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(Theme.Color.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.top, 6)

            HStack(spacing: 6) {
                if let avatar = note.authorAvatarURL {
                    RemoteImage(url: avatar, maxPixel: 96, showsProgress: false)
                        .frame(width: 20, height: 20)
                        .clipShape(Circle())
                } else {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.Color.secondaryText)
                        .frame(width: 20, height: 20)
                }
                Text(note.authorName)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "heart")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.Color.secondaryText)
                Text(NoteCard.likeText(note.likeCount))
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
            .padding(.top, 4)
        }
        .contentShape(Rectangle())
    }

    static func likeText(_ count: Int) -> String {
        if count >= 10_000 { return String(format: "%.1fw", Double(count) / 10_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return String(count)
    }
}
