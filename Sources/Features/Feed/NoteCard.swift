import SwiftUI

struct NoteCard: View {
    let note: Note
    var loadsImagesWhenVisible = false
    @Environment(AppEnvironment.self) private var environment
    @State private var isVisible = false

    private var loadsImages: Bool { !loadsImagesWhenVisible || isVisible }

    var body: some View {
        let state = environment.likes[note.id]
        let liked = state?.active ?? note.isLiked
        VStack(alignment: .leading, spacing: 0) {
            // 封面下载前先固定高度，避免图片陆续到达时整列跳动。
            Color.primary.opacity(0.045)
                .aspectRatio(min(1.8, max(0.64, note.aspectRatio)), contentMode: .fit)
                .overlay {
                    if loadsImages { RemoteImage(url: note.coverURL, maxPixel: 660) }
                }
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if note.isVideo {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 25, height: 25)
                            .background(.black.opacity(0.4), in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1))
                            .padding(8)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if !note.poiName.isEmpty {
                        Label(note.poiName + (note.poiDistance.isEmpty ? "" : " · " + note.poiDistance),
                              systemImage: "mappin.and.ellipse")
                            .font(.caption2)
                            .lineLimit(1)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(.black.opacity(0.45), in: Capsule())
                            .padding(6)
                    }
                }

            VStack(alignment: .leading, spacing: 8) {
                if !note.title.isEmpty {
                    Text(note.title)
                        .font(Theme.Typography.scaled(14, weight: .medium, relativeTo: .subheadline))
                        .foregroundStyle(Theme.Color.primaryText)
                        .lineSpacing(2).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 4) {
                    if loadsImages, let avatar = note.authorAvatarURL {
                        RemoteImage(url: avatar, maxPixel: 96, showsProgress: false)
                            .frame(width: 20, height: 20).clipShape(Circle())
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 19))
                            .foregroundStyle(.tertiary)
                    }
                    Text(note.authorName).lineLimit(1)
                    Spacer(minLength: 0)
                    HStack(spacing: 3) {
                        Image(systemName: liked ? "heart.fill" : "heart").font(.system(size: 14))
                        Text(Self.likeText(state?.count ?? note.likeCount)).monospacedDigit()
                    }
                    .foregroundStyle(liked ? Theme.Color.accent : Theme.Color.secondaryText)
                    .fixedSize()
                }
                .font(.caption)
                .foregroundStyle(Theme.Color.secondaryText)
            }
            .padding(.horizontal, 9)
            .padding(.top, 8).padding(.bottom, 10)
        }
        .background(Theme.Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onScrollVisibilityChange(threshold: 0.02) { visible in
            if loadsImagesWhenVisible { isVisible = visible }
        }
    }

    static func likeText(_ count: Int) -> String {
        if count >= 100_000_000 { return String(format: "%.1f亿", Double(count) / 100_000_000) }
        if count >= 10_000 { return String(format: "%.1f万", Double(count) / 10_000) }
        return String(count)
    }
}
