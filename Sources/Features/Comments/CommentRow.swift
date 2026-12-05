import SwiftUI

struct CommentRow: View {
    let comment: Comment
    var isLiked: Bool = false
    var onLike: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            RemoteImage(url: comment.author.avatarURL, maxPixel: 96, showsProgress: false)
                .frame(width: 28, height: 28)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(comment.author.name)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.Color.secondaryText)
                Text(comment.text)
                    .font(Theme.Typography.cardTitle)
                    .foregroundStyle(Theme.Color.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.Spacing.m) {
                    Text(comment.createdAt)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                    if comment.subCommentCount > 0 {
                        Text("回复 \(comment.subCommentCount)")
                            .font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Color.secondaryText)
                    }
                }
            }

            Spacer(minLength: 0)

            Button {
                onLike?()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 12))
                    Text(NoteCard.likeText(comment.likeCount))
                        .font(Theme.Typography.meta)
                }
                .foregroundStyle(isLiked ? Theme.Color.accent : Theme.Color.secondaryText)
            }
            .buttonStyle(.plain)
            .disabled(onLike == nil)
            .accessibilityLabel(isLiked ? "取消点赞评论" : "点赞评论")
        }
        .padding(.vertical, 6)
    }
}
