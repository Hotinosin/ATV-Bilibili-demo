import SwiftUI
import UIKit

final class FollowingDynamicsViewController: UIViewController, BLTabBarContentVCProtocol {
    private let state: FollowingDynamicsState

    init(source: FollowingDynamicSource) {
        state = FollowingDynamicsState(source: source)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        state.reloadIfNeeded()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: FollowingDynamicsScreen(state: state) { [weak self] in self?.open($0) })
        addChild(host)
        view.addSubview(host.view)
        host.view.backgroundColor = .clear
        host.view.makeConstraintsToBindToSuperview()
        host.didMove(toParent: self)
        NotificationCenter.default.addObserver(self, selector: #selector(didBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    func reloadData() { state.load(refreshing: true, reportsRefresh: true) }

    @objc private func didBecomeActive() {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        state.reloadIfNeeded()
    }

    func requestListFocus() { state.focusRequest += 1 }

    func returnToContentTopIfNeeded() -> Bool {
        guard state.scrolled else { return false }
        state.topRequest += 1
        return true
    }

    private func open(_ post: FollowingDynamicPost) {
        if let video = post.content.video {
            openVideo(video)
            return
        }
        if post.content.live != nil {
            openLive(post.content)
            return
        }
        let host = UIHostingController(rootView: FollowingDynamicDetailScreen(post: post, onVideo: { [weak self] in
            self?.openVideo($0)
        }, onLive: { [weak self] in
            self?.openLive($0)
        }, onClose: { [weak self] in self?.dismiss(animated: true) }))
        host.modalPresentationStyle = .fullScreen
        present(host, animated: true)
    }

    private func openVideo(_ video: FollowingDynamicPost.Video) {
        let detail = VideoDetailViewController.create(aid: video.aid, cid: 0, epid: video.episodeID)
        detail.present(from: presentedViewController ?? self, direatlyEnterVideo: false)
    }

    private func openLive(_ content: FollowingDynamicPost.Content) {
        guard let live = content.live else { return }
        let player = LivePlayerViewController()
        player.room = LiveRoom(title: live.title, room_id: live.roomID, uname: content.author,
                               keyframe: live.cover?.absoluteString, face: content.avatar, cover_from_user: nil)
        (presentedViewController ?? self).present(player, animated: true)
    }
}

@MainActor private final class FollowingDynamicsState: ObservableObject {
    enum RefreshFeedback { case refreshing, updated, failed }

    @Published private(set) var timeline = FollowingDynamicTimeline()
    @Published private(set) var hasLoaded = false
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published var refreshFeedback: RefreshFeedback?
    @Published var focusRequest = 0
    @Published var topRequest = 0
    var lastFocusedID: String?
    var scrolled = false

    private var failedRefresh = false
    private var page = 0
    private var task: Task<Void, Never>?
    private let source: FollowingDynamicSource
    private var sourceGeneration: Int?

    init(source: FollowingDynamicSource) { self.source = source }

    deinit { task?.cancel() }

    func reloadIfNeeded() {
        guard !loading else { return }
        if !hasLoaded || source.firstPageExpired { load(refreshing: true) }
        else { reloadIfSourceChanged() }
    }

    @discardableResult
    func reloadIfSourceChanged() -> Bool {
        guard hasLoaded, sourceGeneration != source.paginationGeneration else { return false }
        load(refreshing: true)
        return true
    }

    func load(refreshing: Bool, reportsRefresh: Bool = false) {
        if reportsRefresh && refreshFeedback == .refreshing { return }
        if !refreshing, !loading, reloadIfSourceChanged() { return }
        if refreshing { cancel() }
        else if loading || timeline.nextOffset == nil { return }
        let offset = refreshing ? nil : timeline.nextOffset
        let nextPage = refreshing ? 1 : page + 1
        loading = true
        failed = false
        if reportsRefresh { refreshFeedback = .refreshing }
        task = Task { [weak self, source] in
            guard !Task.isCancelled else { return }
            if !refreshing, self?.reloadIfSourceChanged() == true { return }
            do {
                let refreshSource = refreshing && (reportsRefresh || source.firstPageExpired)
                let response = try await source.page(offset: offset, page: nextPage, refreshing: refreshSource)
                guard !Task.isCancelled, let self else { return }
                if !refreshing, reloadIfSourceChanged() { return }
                timeline.apply(response, refreshing: refreshing)
                hasLoaded = true
                page = nextPage
                if refreshing { sourceGeneration = source.paginationGeneration }
                if reportsRefresh { refreshFeedback = .updated }
            } catch {
                guard !Task.isCancelled, let self else { return }
                if !refreshing, reloadIfSourceChanged() { return }
                failed = true
                failedRefresh = refreshing
                if reportsRefresh { refreshFeedback = .failed }
            }
            self?.loading = false
            self?.task = nil
        }
    }

    func retry() { load(refreshing: failedRefresh) }

    func cancel() {
        task?.cancel()
        task = nil
        loading = false
        refreshFeedback = nil
    }
}

private struct FollowingDynamicsScreen: View {
    private enum Focus: Hashable { case post(String), footer }
    @ObservedObject var state: FollowingDynamicsState
    let onSelect: (FollowingDynamicPost) -> Void
    @FocusState private var focused: Focus?
    @State private var position = ScrollPosition(idType: String.self)

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(spacing: 18) {
                    ForEach(state.timeline.posts) { post in
                        Button { onSelect(post) } label: {
                            FollowingDynamicCard(post: post)
                        }
                        .buttonStyle(FollowingDynamicCardStyle())
                        .focused($focused, equals: .post(post.id))
                        .accessibilityIdentifier("following.dynamic.\(post.id)")
                        .id(post.id)
                    }
                    footer
                }
                .scrollTargetLayout()
                .frame(maxWidth: 1240)
                .padding(.horizontal, commentListHorizontalInset(for: geometry.size.width))
                .padding(.top, 12)
                .padding(.bottom, max(28, geometry.safeAreaInsets.bottom))
                .frame(maxWidth: .infinity)
            }
            .scrollPosition($position)
            .scrollViewportFade(reservesVerticalSpace: false, fadeLength: 12)
            .padding(.top, SegmentViewController.contentTopInset)
            .ignoresSafeArea(.container, edges: .bottom)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 100
            } action: { _, scrolled in state.scrolled = scrolled }
            .onChange(of: focused) { _, focus in
                guard case let .post(id) = focus else { return }
                state.lastFocusedID = id
                if id == state.timeline.posts.last?.id && !state.failed { state.load(refreshing: false) }
            }
            .onChange(of: state.focusRequest) { _, _ in
                let id = state.lastFocusedID.flatMap { id in state.timeline.posts.contains { $0.id == id } ? id : nil }
                if let id { position.scrollTo(id: id, anchor: .center) }
                focused = (id ?? state.timeline.posts.first?.id).map(Focus.post) ?? .footer
            }
            .onChange(of: state.topRequest) { _, _ in
                withAnimation(.easeInOut(duration: 0.3)) { position.scrollTo(edge: .top) }
                focused = state.timeline.posts.first.map { .post($0.id) } ?? .footer
            }
        }
        .overlay(alignment: .topTrailing) { refreshIndicator }
        .accessibilityIdentifier("following.dynamics")
        .task { state.reloadIfNeeded() }
        .onChange(of: state.timeline.posts.map(\.id)) { _, ids in
            guard let id = state.lastFocusedID, !ids.contains(id) else { return }
            state.lastFocusedID = nil
            position.scrollTo(edge: .top)
            if case .post = focused {
                focused = state.timeline.posts.first.map { .post($0.id) } ?? .footer
            }
        }
        .task(id: state.refreshFeedback) {
            guard let feedback = state.refreshFeedback, feedback != .refreshing else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, state.refreshFeedback == feedback else { return }
            state.refreshFeedback = nil
        }
        .onDisappear { state.cancel() }
    }

    @ViewBuilder private var refreshIndicator: some View {
        if let feedback = state.refreshFeedback {
            HStack(spacing: 8) {
                switch feedback {
                case .refreshing:
                    ProgressView().controlSize(.small)
                    Text("正在刷新")
                case .updated:
                    Label("已刷新", systemImage: "checkmark")
                case .failed:
                    Label("刷新失败", systemImage: "exclamationmark.circle")
                }
            }
            .font(.system(size: 22, weight: .medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.85), in: Capsule())
            .padding(.top, SegmentViewController.contentTopInset + 12)
            .padding(.trailing, 60)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var footer: some View {
        if state.loading {
            if state.refreshFeedback != .refreshing { ProgressView().padding(24) }
        }
        else if state.failed {
            Button("动态加载失败，重试", action: state.retry).focused($focused, equals: .footer)
        } else if state.timeline.nextOffset != nil {
            Button("加载更多动态") { state.load(refreshing: false) }.focused($focused, equals: .footer)
        } else if state.hasLoaded && state.timeline.posts.isEmpty {
            Button("暂无动态，刷新") { state.load(refreshing: true) }.focused($focused, equals: .footer)
        }
    }
}

private struct FollowingDynamicCardStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        let scale: CGFloat = focused ? prominentFocusScale : 1
        FollowingDynamicCardLayout(scale: scale) {
            configuration.label
                .scaleEffect(scale)
                .shadow(color: .black.opacity(focused ? 0.2 : 0), radius: 9, y: 4)
        }
        .animation(.easeOut(duration: 0.18), value: focused)
    }
}

private struct FollowingDynamicCardLayout: Layout {
    var scale: CGFloat

    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        // Include the animated zoom in the row height, not in the gap between rows.
        return CGSize(width: size.width, height: size.height * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private struct FollowingDynamicCard: View {
    static let mediaWidth: CGFloat = 320
    let post: FollowingDynamicPost
    var fullText = false
    @Environment(\.isFocused) private var focused

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            content(post.content, isOriginal: false)
            if let original = post.original {
                content(original, isOriginal: true)
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .foregroundStyle(.white)
        .background { CommentCardBackground(focused: !fullText && focused) }
    }

    private func content(_ content: FollowingDynamicPost.Content, isOriginal: Bool) -> some View {
        let inline = !content.gallery.isEmpty || content.reservation != nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    metadata(content, isOriginal: isOriginal, inline: inline)
                    if !fullText, let reservation = content.reservation {
                        reservationCard(reservation).padding(.leading, 56)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !fullText, !content.gallery.isEmpty {
                    VStack(alignment: .trailing, spacing: 10) {
                        cover(content)
                        gallery(content.gallery)
                    }
                    .frame(width: Self.mediaWidth, alignment: .trailing)
                } else {
                    cover(content)
                }
            }
            if fullText {
                pictures(content.images).padding(.leading, inline ? 56 : 0)
                if let reservation = content.reservation {
                    reservationCard(reservation).padding(.leading, 56)
                }
            }
        }
    }

    @ViewBuilder private func cover(_ content: FollowingDynamicPost.Content) -> some View {
        if let video = content.video, let cover = video.cover {
            thumbnail(cover, badge: video.duration, contentMode: .scaleAspectFill)
        } else if let live = content.live, let cover = live.cover {
            thumbnail(cover, badge: String(localized: "直播中"), contentMode: .scaleAspectFill)
        } else if !fullText, content.gallery.isEmpty, let picture = content.images.first {
            thumbnail(picture.url, badge: nil, contentMode: .scaleAspectFit)
        }
    }

    private func metadata(_ content: FollowingDynamicPost.Content, isOriginal: Bool, inline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                CachedRemoteImage(url: content.avatar, downsampleSize: CGSize(width: 52, height: 52), contentMode: .scaleAspectFill)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.08))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.author).font(.system(size: 24, weight: .semibold)).lineLimit(1)
                    if let time = content.time, !time.isEmpty {
                        Text(time).font(.system(size: 19)).foregroundStyle(.white.opacity(0.68))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                if let title = content.title {
                    Text(title).font(.system(size: 27, weight: .semibold)).lineLimit(fullText ? nil : 2)
                }
                if let video = content.video {
                    Label {
                        if video.title.isEmpty { Text("视频") } else { Text(video.title) }
                    } icon: {
                        Image(systemName: "play.rectangle")
                    }
                    .font(.system(size: 27, weight: .semibold))
                    .lineLimit(fullText ? nil : 2)
                }
                if let live = content.live {
                    Label {
                        if live.title.isEmpty { Text("直播中") } else { Text(live.title) }
                    } icon: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                    .font(.system(size: 27, weight: .semibold))
                    .lineLimit(fullText ? nil : 2)
                }
                if let text = content.text {
                    Text(text)
                        .font(.system(size: 24))
                        .lineLimit(fullText ? nil : (isOriginal ? 2 : inline ? 6 : 4))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if content.title == nil, content.text == nil, content.video == nil, content.live == nil,
                   content.reservation == nil, content.images.isEmpty, isOriginal || post.original == nil {
                    Text("此动态未提供可预览的内容").font(.system(size: 22)).foregroundStyle(.white.opacity(0.65))
                }
            }
            .padding(.leading, inline ? 56 : 0)
        }
    }

    @ViewBuilder private func gallery(_ images: [FollowingDynamicPost.Picture]) -> some View {
        if images.count == 1, let picture = images.first {
            FollowingDynamicPictureView(picture: picture, layout: .single)
                .id(picture.url)
        } else {
            let columns = images.count == 2 || images.count == 4 ? 2 : 3
            let tileSize = (Self.mediaWidth - CGFloat(columns - 1) * 10) / CGFloat(columns)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(tileSize), spacing: 10), count: columns), spacing: 10) {
                ForEach(images.prefix(9).indices, id: \.self) { index in
                    FollowingDynamicPictureView(picture: images[index], layout: .grid(size: tileSize))
                        .id(images[index].url)
                }
            }
        }
    }

    private func reservationCard(_ reservation: FollowingDynamicPost.Reservation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(reservation.title, systemImage: "calendar.badge.clock")
                .font(.system(size: 23, weight: .semibold))
            if !reservation.details.isEmpty {
                Text(reservation.details.joined(separator: "   "))
                    .font(.system(size: 19))
                    .foregroundStyle(.white.opacity(0.68))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func pictures(_ images: [FollowingDynamicPost.Picture]) -> some View {
        ForEach(images.indices, id: \.self) { index in
            FollowingDynamicPictureView(picture: images[index], layout: .detail)
                .id(images[index].url)
        }
    }

    private func thumbnail(_ url: URL, badge: String?, contentMode: UIView.ContentMode) -> some View {
        CachedRemoteImage(url: url, downsampleSize: CGSize(width: 640, height: 360), contentMode: contentMode)
            .frame(width: Self.mediaWidth, height: 180)
            .background(.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Text(badge).font(.system(size: 18)).padding(6)
                        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 6)).padding(8)
                }
            }
    }
}

private struct FollowingDynamicPictureView: View {
    enum Layout: Equatable { case single, grid(size: CGFloat), detail }
    let picture: FollowingDynamicPost.Picture
    let layout: Layout
    @State private var decodedRatio: CGFloat?

    var body: some View {
        let ratio = max(0.005, min(5, decodedRatio ?? picture.aspectRatio))
        let isLong = ratio < 0.5
        let width: CGFloat = switch layout {
        case .single: isLong ? 204 : min(FollowingDynamicCard.mediaWidth, 340 * ratio)
        case let .grid(size): size
        case .detail: min(isLong ? 560 : 1000, (isLong ? 3800 : 760) * ratio)
        }
        let height: CGFloat = switch layout {
        case .single: min(340, width / ratio)
        case .grid: width
        case .detail: width / ratio
        }
        let imageHeight = isLong && layout != .detail ? width / ratio : height
        let sample: CGFloat = switch layout {
        case .single: 1280
        case .grid: 480
        case .detail: 1920
        }
        CachedRemoteImage(url: picture.url, downsampleSize: CGSize(width: sample, height: sample),
                          contentMode: layout == .detail ? .scaleAspectFit : .scaleAspectFill,
                          onImageLoaded: { image, _ in
            guard image.size.height > 0 else { return }
            let ratio = image.size.width / image.size.height
            Task { @MainActor in decodedRatio = ratio }
        })
        .frame(width: width, height: imageHeight)
        .frame(width: width, height: height, alignment: .top)
        .background(.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .bottomTrailing) {
            if isLong && layout != .detail {
                Text("长图").font(.system(size: 18, weight: .medium))
                    .padding(6).background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 6)).padding(8)
            }
        }
    }
}

private struct FollowingDynamicDetailScreen: View {
    let post: FollowingDynamicPost
    let onVideo: (FollowingDynamicPost.Video) -> Void
    let onLive: (FollowingDynamicPost.Content) -> Void
    let onClose: () -> Void
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat = 0

    var body: some View {
        VStack(spacing: 18) {
            Text("动态详情").font(.system(size: 38, weight: .semibold))
            if let video = post.original?.video {
                Button { onVideo(video) } label: { Label("查看转发的视频", systemImage: "play.rectangle") }
            }
            if let original = post.original, original.live != nil {
                Button { onLive(original) } label: { Label("进入直播间", systemImage: "dot.radiowaves.left.and.right") }
            }
            GeometryReader { geometry in
                ScrollView {
                    FollowingDynamicCard(post: post, fullText: true)
                        .padding(.horizontal, 16)
                }
                .scrollPosition($position)
                .scrollViewportFade()
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    max(0, geometry.contentOffset.y + geometry.contentInsets.top)
                } action: { _, value in offset = value }
                .focusable()
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down else { return }
                    let step = geometry.size.height * 0.75
                    withAnimation(.easeInOut(duration: 0.25)) {
                        position.scrollTo(y: max(0, offset + (direction == .down ? step : -step)))
                    }
                }
            }
        }
        .frame(maxWidth: 1272)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .onExitCommand(perform: onClose)
    }
}
