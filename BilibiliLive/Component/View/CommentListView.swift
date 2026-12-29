import Kingfisher
import SwiftUI

extension View {
    func scrollViewportFade(reservesVerticalSpace: Bool = true, fadeLength: CGFloat = 24) -> some View {
        contentMargins(.vertical, reservesVerticalSpace ? 32 : 0, for: .scrollContent)
            .mask {
                GeometryReader { geometry in
                    let edge = min(0.1, fadeLength / max(1, geometry.size.height))
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white, location: edge),
                        .init(color: .white, location: 1 - edge),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
            .clipped()
    }
}

@MainActor final class DetailCommentsState: ObservableObject {
    @Published private(set) var replies: [Replys.Reply] = []
    @Published private(set) var version = 0

    var viewportHeight: CGFloat {
        replies.isEmpty ? 0 : 620
    }

    func update(_ response: Replys) {
        var seen = Set<Int>()
        replies = ((response.top_replies ?? response.hots ?? []) + (response.replies ?? []))
            .filter {
                guard let id = $0.rpid else { return true }
                return seen.insert(id).inserted
            }
        version += 1
    }
}

func commentListHorizontalInset(for width: CGFloat) -> CGFloat {
    max(68, width * (1 - 1 / prominentFocusScale) / 2 + 12)
}

struct CommentListView: View {
    let replies: [Replys.Reply]
    let onSelect: (Replys.Reply) -> Void
    var identifierPrefix = "comment"
    var compact = false
    @FocusState private var focusedIndex: Int?

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(Array(replies.enumerated()), id: \.offset) { index, reply in
                        CommentRow(reply: reply) { onSelect(reply) }
                            .focused($focusedIndex, equals: index)
                            .id(index)
                            .accessibilityIdentifier("\(identifierPrefix).\(reply.rpid.map(String.init) ?? "anonymous")")
                    }
                }
                .padding(.horizontal, commentListHorizontalInset(for: geometry.size.width))
                .padding(.vertical, compact ? 24 : max(12, geometry.size.height * 0.1 + 8))
            }
            .scrollViewportFade(reservesVerticalSpace: false)
            .onChange(of: focusedIndex) { _, index in
                guard let index else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
            }
        }
    }
}

struct DetailCommentsView: View {
    @ObservedObject var state: DetailCommentsState
    let onSelect: (Replys.Reply) -> Void

    var body: some View {
        CommentListView(replies: state.replies, onSelect: onSelect,
                        identifierPrefix: "detail.comment")
            .padding(.horizontal, 88)
            .id(state.version)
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
            .commentCardFocus(focused)
    }
}

struct CommentCard: View {
    let reply: Replys.Reply
    let focused: Bool
    var fullText = false
    var replyTarget: String?

    var body: some View {
        HStack(spacing: 0) {
            CachedRemoteImage(url: URL(string: reply.member.avatar),
                              downsampleSize: CGSize(width: 52, height: 52), contentMode: .scaleAspectFill)
                .frame(width: fullText ? 52 : 40, height: fullText ? 52 : 40)
                .clipShape(Circle())
            Text(reply.member.uname)
                .font(.system(size: 24, weight: .semibold)).lineLimit(1)
                .frame(width: 210, alignment: .leading)
                .padding(.leading, 12)
            CommentRichText(reply: reply, fullText: fullText, replyTarget: replyTarget)
                .fixedSize(horizontal: false, vertical: fullText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 28).padding(.trailing, 24)
            HStack(spacing: 12) {
                if fullText, let timestamp = DateFormatter.stringFor(timestamp: reply.ctime) {
                    Text(timestamp)
                }
                Label(String(reply.like ?? 0), systemImage: "hand.thumbsup")
                Label(String(reply.rcount ?? 0), systemImage: "bubble.right")
            }
            .font(.system(size: 19))
            .foregroundStyle(.white.opacity(focused ? 0.7 : 0.75))
            .frame(width: fullText ? 420 : 220, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .padding(.leading, 20).padding(.trailing, 24)
        .padding(.vertical, fullText ? 16 : 0)
        .frame(minHeight: fullText ? 124 : 72)
        .background { CommentCardBackground(focused: focused) }
        .padding(.vertical, 4)
        .allowsHitTesting(false)
    }

}

extension View {
    func commentCardFocus(_ focused: Bool) -> some View {
        scaleEffect(focused ? prominentFocusScale : 1)
            .shadow(color: .black.opacity(focused ? 0.2 : 0), radius: 9, y: 4)
            .animation(.easeOut(duration: 0.18), value: focused)
    }
}

struct CommentCardBackground: View {
    let focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: normailSornerRadius)
        if #available(tvOS 26.0, *) {
            shape.fill(.clear).glassEffect(.clear, in: shape)
                .overlay(shape.fill(.white.opacity(focused ? 0.18 : 0)))
                .overlay(shape.strokeBorder(.white.opacity(focused ? 0 : 0.18), lineWidth: 1))
        } else {
            shape.fill(.regularMaterial).environment(\.colorScheme, .dark)
                .overlay(shape.fill(.white.opacity(focused ? 0.18 : 0)))
                .overlay(shape.strokeBorder(.white.opacity(focused ? 0 : 0.18), lineWidth: 1))
        }
    }
}

// Keep only the existing attachment renderer at the UIKit boundary.
struct CommentRichText: UIViewRepresentable {
    let reply: Replys.Reply
    var fullText = false
    var replyTarget: String?

    final class Coordinator {
        var renderedReply: Replys.Reply?
        var renderedTarget: String?
        var renderedFullText = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.font = .systemFont(ofSize: 24)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.isUserInteractionEnabled = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        if context.coordinator.renderedReply != reply || context.coordinator.renderedTarget != replyTarget || context.coordinator.renderedFullText != fullText {
            Self.cancelAttachments(in: label)
            label.numberOfLines = fullText ? 0 : 1
            let text = NSMutableAttributedString()
            if let replyTarget {
                text.append(NSAttributedString(string: "回复 @\(replyTarget)：", attributes: [.font: UIFont.systemFont(ofSize: 23, weight: .medium)]))
            }
            let body = NSMutableAttributedString(attributedString: reply.createAttributedString(displayView: label) ?? NSAttributedString(string: reply.content.message))
            body.enumerateAttribute(.font, in: NSRange(location: 0, length: body.length)) { value, range, _ in
                if value == nil { body.addAttribute(.font, value: label.font!, range: range) }
            }
            // Reserve attachment geometry before the asynchronous image arrives.
            body.enumerateAttribute(.attachment, in: NSRange(location: 0, length: body.length)) { value, _, _ in
                (value as? NSTextAttachment)?.bounds = CGRect(x: 0, y: label.font.descender, width: 36, height: 36)
            }
            text.append(body)
            text.addAttribute(.foregroundColor, value: UIColor.white, range: NSRange(location: 0, length: text.length))
            label.attributedText = text
            context.coordinator.renderedReply = reply
            context.coordinator.renderedTarget = replyTarget
            context.coordinator.renderedFullText = fullText
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView label: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }

    static func dismantleUIView(_ label: UILabel, coordinator: Coordinator) {
        cancelAttachments(in: label)
        label.attributedText = nil
        coordinator.renderedReply = nil
    }

    private static func cancelAttachments(in label: UILabel) {
        guard let text = label.attributedText else { return }
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            (value as? NSTextAttachment)?.kf.cancelDownloadTask()
        }
    }
}
