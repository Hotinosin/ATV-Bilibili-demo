import SwiftUI

struct CommentListView: View {
    let replies: [Replys.Reply]
    let onSelect: (Replys.Reply) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(replies.enumerated()), id: \.offset) { _, reply in
                    CommentRow(reply: reply) { onSelect(reply) }
                }
            }
            .padding(.horizontal, 68)
            .padding(.vertical, 12)
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                     .init(color: .white, location: 0.1),
                                     .init(color: .white, location: 0.9),
                                     .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }
}

private struct CommentRow: View {
    let reply: Replys.Reply
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(reply.content.message)
        }
        .buttonStyle(CommentRowButtonStyle(reply: reply))
        .accessibilityLabel("\(reply.member.uname)：\(reply.content.message)")
        .accessibilityValue("点赞 \(reply.like ?? 0)，回复 \(reply.rcount ?? 0)")
    }
}

private struct CommentRowButtonStyle: ButtonStyle {
    let reply: Replys.Reply
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        CommentCard(reply: reply, focused: focused)
            .frame(height: 80)
            .scaleEffect(focused ? prominentFocusScale : 1)
            .shadow(color: .black.opacity(focused ? 0.2 : 0), radius: 9, y: 4)
            .animation(.easeOut(duration: 0.18), value: focused)
    }
}

// Preserve the existing rich-text/emoji renderer and Kingfisher cache rather
// than refetching images or reparsing the comment whenever focus changes.
private struct CommentCard: UIViewRepresentable {
    let reply: Replys.Reply
    let focused: Bool

    final class Coordinator {
        var renderedReply: Replys.Reply?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CompactReplyCell {
        let cell = CompactReplyCell(frame: .zero)
        cell.isUserInteractionEnabled = false
        return cell
    }

    func updateUIView(_ cell: CompactReplyCell, context: Context) {
        if context.coordinator.renderedReply != reply {
            cell.config(replay: reply)
            context.coordinator.renderedReply = reply
        }
        cell.presentationFocused = focused
    }
}
