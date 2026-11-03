import Alamofire
import Kingfisher
import SwiftUI
import UIKit

final class ReplyDetailViewController: UIViewController {
    private let state: ReplyDetailState

    init(reply: Replys.Reply, aid: Int) {
        state = ReplyDetailState(reply: reply, aid: aid)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(named: "mainBgColor") ?? .black
        let host = UIHostingController(rootView: ReplyDetailScreen(state: state) { [weak self] bvid in
            guard let self else { return }
            VideoDetailViewController.create(aid: Int(BvidConvertor.bv2av(bvid: bvid)), cid: nil).present(from: self)
        })
        addChild(host)
        view.addSubview(host.view)
        host.view.makeConstraintsToBindToSuperview()
        host.didMove(toParent: self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent { state.stop() }
    }
}

@MainActor final class ReplyDetailState: ObservableObject {
    let reply: Replys.Reply
    private let aid: Int
    @Published private(set) var replies: [Replys.Reply]
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var hasMore = true
    private var page = 1
    private var generation = 0

    init(reply: Replys.Reply, aid: Int) {
        self.reply = reply
        self.aid = aid
        replies = reply.replies ?? []
    }

    func loadMore() {
        guard let root = reply.rpid, hasMore, !loading else { return }
        loading = true
        failed = false
        let current = generation
        WebRequest.requestChildReplies(aid: aid, root: root, page: page) { [weak self] result in
            guard let self, current == self.generation else { return }
            self.loading = false
            guard case let .success(data) = result else { self.failed = true; return }
            let records = data.replies ?? []
            if self.page == 1 { self.replies.removeAll() }
            self.replies.append(contentsOf: records)
            self.hasMore = records.count == 20
            self.page += 1
        }
    }

    func start() { if page == 1 { loadMore() } }

    func stop() {
        generation += 1
        loading = false
    }

    func target(for child: Replys.Reply) -> String? {
        guard !child.content.message.hasPrefix("回复 @") else { return nil }
        return ([reply] + replies).first { $0.rpid == child.parent }?.member.uname
    }
}

struct ReplyDetailScreen: View {
    @ObservedObject var state: ReplyDetailState
    let onJump: (String) -> Void
    @State private var links: [(title: String, bvid: String)] = []
    @FocusState private var focusedReply: String?

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 32) {
                    Text("评论详情").font(.system(size: 60, weight: .bold))
                    FullReplyRow(reply: state.reply, width: geometry.size.width - 200)
                        .focused($focusedReply, equals: "root")
                        .id("root")
                    if let pictures = state.reply.content.pictures, !pictures.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(pictures.indices, id: \.self) { index in
                                CachedRemoteImage(url: URL(string: pictures[index].img_src))
                                    .frame(maxWidth: .infinity).frame(height: 500)
                            }
                        }
                        .padding(.horizontal, 100)
                    }
                    HStack(spacing: 10) {
                        ForEach(links.indices, id: \.self) { index in
                            Button(links[index].title) { onJump(links[index].bvid) }
                        }
                    }
                    LazyVStack(spacing: 8) {
                        ForEach(Array(state.replies.enumerated()), id: \.offset) { index, reply in
                            FullReplyRow(reply: reply, width: geometry.size.width - 270, target: state.target(for: reply))
                                .focused($focusedReply, equals: "child.\(reply.rpid.map(String.init) ?? String(index))")
                                .id("child.\(reply.rpid.map(String.init) ?? String(index))")
                                .onAppear {
                                    if index == state.replies.count - 1 && !state.failed { state.loadMore() }
                                }
                        }
                    }
                    .padding(.leading, 70)
                    if state.loading { ProgressView() }
                    if state.failed { Button("重新加载回复") { state.loadMore() } }
                }
                .padding(.vertical, 20)
                .padding(.bottom, 40)
            }
            .scrollViewportFade()
            .onChange(of: focusedReply) { _, reply in
                guard let reply else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(reply, anchor: .center)
                }
            }
            .task {
                state.start()
                links.removeAll()
                for (url, jump) in state.reply.content.jump_url ?? [:] {
                    guard !Task.isCancelled else { return }
                    if let bvid = await ReplyUrlBVParser.parser(url: url), !Task.isCancelled {
                        links.append((jump.title, bvid))
                    }
                }
            }
            }
        }
        .background(Color(uiColor: UIColor(named: "mainBgColor") ?? .black))
    }
}

private struct FullReplyRow: View {
    let reply: Replys.Reply
    let width: CGFloat
    var target: String?

    var body: some View {
        Button {} label: { Text(reply.content.message) }
            .buttonStyle(FullReplyStyle(reply: reply, target: target))
            .frame(width: width)
            .accessibilityLabel("\(reply.member.uname)：\(reply.content.message)")
            .accessibilityIdentifier("reply.full.\(reply.rpid.map(String.init) ?? "anonymous")")
            .accessibilityValue("\(DateFormatter.stringFor(timestamp: reply.ctime) ?? "")，点赞 \(reply.like ?? 0)，回复 \(reply.rcount ?? 0)")
    }
}

private struct FullReplyStyle: ButtonStyle {
    let reply: Replys.Reply
    let target: String?
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        CommentCard(reply: reply, focused: focused, fullText: true, replyTarget: target)
            .scaleEffect(focused ? prominentFocusScale : 1)
            .shadow(color: .black.opacity(focused ? 0.2 : 0), radius: 9, y: 4)
            .animation(.easeOut(duration: 0.18), value: focused)
    }
}

struct CachedRemoteImage: UIViewRepresentable {
    let url: URL?
    var downsampleSize: CGSize?
    var contentMode: UIView.ContentMode = .scaleAspectFit
    var focusParallax = false
    var fadesIn = false
    var onImageLoaded: ((UIImage, URL) -> Void)?
    final class Coordinator {
        var url: URL?
        var size: CGSize?
        var configured = false
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let image = UIImageView()
        image.contentMode = contentMode
        image.adjustsImageWhenAncestorFocused = focusParallax
        image.clipsToBounds = true
        return image
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        // Decoded image dimensions must not override the SwiftUI card's layout.
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    func updateUIView(_ image: UIImageView, context: Context) {
        image.contentMode = contentMode
        image.adjustsImageWhenAncestorFocused = focusParallax
        let cache = context.coordinator
        guard !cache.configured || cache.url != url || cache.size != downsampleSize else { return }
        cache.configured = true
        cache.url = url
        cache.size = downsampleSize
        image.kf.cancelDownloadTask()
        var options: KingfisherOptionsInfo = downsampleSize.map { [.processor(DownsamplingImageProcessor(size: $0))] } ?? []
        if fadesIn && !UIAccessibility.isReduceMotionEnabled { options.append(.transition(.fade(0.35))) }
        let requestedURL = url
        image.kf.setImage(with: url, options: options) { result in
            guard let requestedURL, cache.url == requestedURL,
                  case let .success(value) = result else { return }
            onImageLoaded?(value.image, requestedURL)
        }
    }

    static func dismantleUIView(_ image: UIImageView, coordinator: Coordinator) { image.kf.cancelDownloadTask() }
}

enum ReplyUrlBVParser {
    static func parser(url: String) async -> String? {
        if url.hasPrefix("BV"), url.count == 12 { return url }
        if url.hasPrefix("https://www.bilibili.com/video/") {
            guard let components = URLComponents(string: url) else { return nil }
            if let bvid = components.path.split(separator: "/").last {
                return await parser(url: String(bvid))
            }
            return nil
        }
        if url.hasPrefix("https://b23.tv/"),
           let realURL = await AF.request(url, method: .head).serializingData().response.response?.url {
            return await parser(url: realURL.absoluteString)
        }
        return nil
    }
}
