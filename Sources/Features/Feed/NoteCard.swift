import SwiftUI

struct NoteCard: View {
    let note: Note
    var loadsImagesWhenVisible = false
    @State private var isVisible = false

    private var loadsImages: Bool { !loadsImagesWhenVisible || isVisible }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if loadsImages {
                        RemoteImage(url: note.coverURL, maxPixel: 540)
                    } else {
                        Theme.Color.surface
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(note.aspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))

                // 地点标签：官方卡片左下角那个胶囊
                if !note.poiName.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.system(size: 9))
                        Text(note.poiName)
                            .font(Theme.Typography.meta)
                            .lineLimit(1)
                        if !note.poiDistance.isEmpty {
                            Text(note.poiDistance)
                                .font(Theme.Typography.meta)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.38), in: Capsule())
                    .padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                // 视频角标在右上角
                if note.isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(.black.opacity(0.35), in: Circle())
                        .padding(8)
                }
            }

            Text(note.title)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(Theme.Color.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.top, 6)

            HStack(spacing: 6) {
                if loadsImages, let avatar = note.authorAvatarURL {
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
        .onScrollVisibilityChange(threshold: 0.02) { visible in
            if loadsImagesWhenVisible { isVisible = visible }
        }
    }

    static func likeText(_ count: Int) -> String {
        if count >= 10_000 { return String(format: "%.1fw", Double(count) / 10_000) }
        if count >= 1_000 { return String(format: "%.1fk", Double(count) / 1_000) }
        return String(count)
    }
}
