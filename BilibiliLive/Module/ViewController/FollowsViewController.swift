import SwiftUI
import UIKit

final class FollowsViewController: StandardVideoCollectionViewController<FollowingVideoPost> {
    private enum VideoID: Hashable { case archive(Int), episode(Int) }
    private static let scanLimit = 6
    private let source: FollowingDynamicSource
    private var nextOffset: String?
    private var sourcePage = 1
    private var seenOffsets: Set<String> = []
    private var seenVideos: Set<VideoID> = []
    private var sourceGeneration: Int?
    private var sourceAccount: UUID?
    private var scheduledRefreshAccount: UUID?
    private var refreshOnNextRequest = false

    var hasEmptyContinueAction: Bool {
        collectionVC.showHeader && collectionVC.displayDatas.isEmpty
    }

    private var sourceIsCurrent: Bool {
        sourceAccount == VideoActionAccount.sessionGeneration && sourceGeneration == source.paginationGeneration
    }

    init(source: FollowingDynamicSource) {
        self.source = source
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func setupCollectionView() {
        super.setupCollectionView()
        // The grid can auto-chain on short appends and cannot paginate with no cards.
        let loadMore = collectionVC.loadMore
        collectionVC.loadMore = nil
        collectionVC.setHeader(Button("继续加载投稿") { [weak self] in
            guard let self else { return }
            if sourceIsCurrent { loadMore?() }
            else { reloadData() }
        }.accessibilityIdentifier("following.submissions.continue"))
        collectionVC.showHeader = false
        collectionVC.loadViewIfNeeded()
        collectionVC.contentInset.top = SegmentViewController.contentTopInset
    }

    override func autoReloadIfNeed() {
        guard isViewLoaded, view.window != nil else { return }
        guard !hasPendingRefresh || scheduledRefreshAccount != VideoActionAccount.sessionGeneration else { return }
        guard !sourceIsCurrent || source.firstPageExpired else { return }
        scheduleRefresh(refreshing: false)
    }

    override func reloadData() {
        scheduleRefresh(refreshing: true)
    }

    private func scheduleRefresh(refreshing: Bool) {
        let account = VideoActionAccount.sessionGeneration
        scheduledRefreshAccount = account
        refreshOnNextRequest = refreshing && sourceAccount == account
        super.reloadData()
    }

    override func supportPullToLoad() -> Bool { nextOffset != nil && sourceIsCurrent }

    override func request(page: Int) async throws -> [FollowingVideoPost] {
        let first = page == 1
        let account = VideoActionAccount.sessionGeneration
        guard first || supportPullToLoad() else { throw CancellationError() }
        var offset = first ? nil : nextOffset
        var number = first ? 1 : sourcePage
        var offsets = first ? [] : seenOffsets
        var videoIDs = first ? [] : seenVideos
        var generation = first ? nil : sourceGeneration
        var videos: [FollowingVideoPost] = []
        let refreshing = first && (refreshOnNextRequest || source.firstPageExpired)
        if first { refreshOnNextRequest = false }

        for _ in 0..<Self.scanLimit {
            try Task.checkCancellation()
            let result = try await source.page(offset: offset, page: number, refreshing: refreshing && number == 1)
            try Task.checkCancellation()
            guard account == VideoActionAccount.sessionGeneration,
                  generation == nil || generation == source.paginationGeneration else { throw CancellationError() }
            generation = source.paginationGeneration
            videos = result.posts.compactMap(FollowingVideoPost.init(post:)).filter { post in
                let id = post.video.episodeID.map(VideoID.episode) ?? .archive(post.aid)
                return videoIDs.insert(id).inserted
            }
            offset = result.nextOffset.flatMap { !$0.isEmpty && offsets.insert($0).inserted ? $0 : nil }
            number += 1
            if !videos.isEmpty || offset == nil { break }
        }

        // A capped batch is successful; a failed or cancelled batch leaves its start intact.
        nextOffset = offset
        sourcePage = number
        seenOffsets = offsets
        seenVideos = videoIDs
        sourceGeneration = generation
        sourceAccount = account
        collectionVC.showHeader = offset != nil
        return videos
    }

    override func goDetail(with feed: FollowingVideoPost) {
        let detailVC = VideoDetailViewController.create(aid: feed.aid, cid: feed.cid, epid: feed.video.episodeID)
        if feed.video.episodeID == nil { configurePrefetch(for: detailVC, record: feed) }
        detailVC.present(from: self)
    }
}

struct FollowingVideoPost: PlayableData {
    let video: FollowingDynamicPost.Video
    let ownerName: String
    let avatar: URL?
    let date: String?

    init?(post: FollowingDynamicPost) {
        guard let video = post.content.video else { return nil }
        self.video = video
        ownerName = post.content.author
        avatar = post.content.avatar
        date = post.content.time
    }

    var aid: Int { video.aid }
    var cid: Int { 0 }
    var title: String { video.title }
    var pic: URL? { video.cover }

    var overlay: DisplayOverlay? {
        var stats: [DisplayOverlay.DisplayOverlayItem] = []
        if let plays = video.plays {
            stats.append(.init(icon: "play.rectangle", text: plays == "0" ? "-" : plays))
        }
        if let danmaku = video.danmaku {
            stats.append(.init(icon: "list.bullet.rectangle", text: danmaku == "0" ? "-" : danmaku))
        }
        return DisplayOverlay(leftItems: stats, rightItems: video.duration.map { [.init(icon: nil, text: $0)] } ?? [])
    }
}
