//
//  VideoDetailViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2021/4/17.
//

import AVKit
import Combine
import Foundation
import UIKit
import SwiftUI



class VideoDetailViewController: UIViewController {
    private let layoutState = DetailLayoutState()
    private let backgroundState = DetailBackgroundState()
    private let coverState = DetailCoverState()
    private let actionsState = DetailActionsState()
    private let synopsisState = DetailSynopsisState()
    private let relatedState = DetailRelatedState()
    private let collectionState = DetailRelatedState()
    private let episodeState = DetailRelatedState()
    private let collectionHeadingState = DetailHeadingState("合集")
    private var screenHost: UIHostingController<DetailScreen>?
    private var initialCoverURL: URL?
    private var transitionCoverImage: UIImage?
    private var epid = 0
    private var seasonId = 0
    private var aid = 0
    private var cid = 0
    private var lastPlayCid: Int?
    private var lastPlayTitle: String?
    private var playTimeInSecond: Int?
    private var historyProgress: (cid: Int?, epid: Int?, seconds: Int)?
    private var directPlayPending = false
    var playbackSourceFrame: CGRect?
    private var playbackCardTransition: PlaybackCardTransition?
    private var directPlayLoadingHost: PlayerLoadingHost?
    private var directPlayPresentationReady = false
    private var directPlayDataReady = false
    private var pendingPlaybackController: VideoPlayerViewController?
    private var subType: Int?
    private var data: VideoDetail?

    private var isBangumi = false
    private var startTime = 0
    private var pages = [VideoPage]()
    private var seasons = [BangumiInfo.Season]()
    private let seasonState = SeasonSelectionState()
    private var episodeCovers = [Int: URL]()
    private let commentsState = DetailCommentsState()
    private var subTitles: [SubtitleData]?

    private var allUgcEpisodes = [VideoDetail.Info.UgcSeason.UgcVideoInfo]()

    private var subscriptions = [AnyCancellable]()
    private var fetchTask: Task<Void, Never>?
    private var fetchGeneration = 0
    private var prefetchCache = PlayContextCache()
    private var prefetchMedia: PlayerMediaWarmupManager?
    private var mediaWarmupTask: Task<Void, Never>?

    func configurePrefetch(cache: PlayContextCache, media: PlayerMediaWarmupManager,
                           title: String, ownerName: String) {
        prefetchCache = cache
        prefetchMedia = media
        synopsisState.title = title
        synopsisState.ownerName = ownerName
    }

    static func create(aid: Int, cid: Int?, epid: Int? = nil, coverURL: URL? = nil) -> VideoDetailViewController {
        let vc = VideoDetailViewController()
        vc.aid = aid
        vc.cid = cid ?? 0
        vc.epid = epid ?? 0
        vc.initialCoverURL = coverURL
        return vc
    }

    static func create(epid: Int) -> VideoDetailViewController {
        let vc = VideoDetailViewController()
        vc.epid = epid
        return vc
    }

    static func create(seasonId: Int, coverURL: URL? = nil) -> VideoDetailViewController {
        let vc = VideoDetailViewController()
        vc.seasonId = seasonId
        vc.initialCoverURL = coverURL
        return vc
    }

    func setHistoryProgress(_ history: HistoryData) {
        guard history.progress > 0,
              history.duration <= 0 || history.duration - history.progress > 5 else { return }
        historyProgress = (history.cid, history.bangumi?.ep_id, history.progress)
        if let historyCid = history.cid, historyCid == cid {
            lastPlayCid = historyCid
            playTimeInSecond = history.progress
        }
    }

    deinit {
        fetchTask?.cancel()
        mediaWarmupTask?.cancel()
        let cache = prefetchCache
        let media = prefetchMedia
        Task { await media?.cancelAll(); await cache.cancelAll() }
        print("🧹 VideoDetailViewController deinitialized")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()

        let host = UIHostingController(rootView: DetailScreen(
            layout: layoutState, background: backgroundState, cover: coverState,
            synopsis: synopsisState, actions: actionsState, seasons: seasonState,
            episodes: episodeState, collection: collectionState, related: relatedState,
            comments: commentsState, collectionHeading: collectionHeadingState,
            onAuthor: { [weak self] in self?.actionShowUpSpace() },
            onFollow: { [weak self] in self?.actionFollow() },
            onSynopsis: { [weak self] text in
                self?.present(ContentDetailViewController.createDesp(content: text), animated: true)
            }, onAction: { [weak self] action in
                guard let self else { return }
                switch action {
                case .play: self.actionPlay()
                case .like: self.actionLike()
                case .coin: self.actionCoin()
                case .favorite: self.actionFavorite()
                case .dislike: self.actionDislike()
                }
            }, onSeason: { [weak self] in self?.selectSeason($0) },
            onEpisode: { [weak self] in self?.playEpisode(at: $0) },
            onRelated: { [weak self] in self?.openRelatedVideo(aid: $0.aid, cid: $0.cid ?? 0) },
            onComment: { [weak self] reply in
                guard let self else { return }
                self.present(ReplyDetailViewController(reply: reply, aid: self.aid), animated: true)
            }, onReady: { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.view.layoutIfNeeded()
                    self.setNeedsFocusUpdate()
                    self.updateFocusIfNeeded()
                }
            }))
        screenHost = host
        host.view.isHidden = directPlayPending
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.view.makeConstraintsToBindToSuperview()
        host.didMove(toParent: self)
        if prefetchMedia == nil { prefetchMedia = PlayerMediaWarmupManager(playContextCache: prefetchCache) }
        NotificationCenter.default.addObserver(self, selector: #selector(clearMediaWarmup),
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(clearMediaWarmup),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(clearMediaWarmup),
            name: AccountManager.didUpdateNotification, object: nil)
        startFetchingData()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !directPlayPending {
            screenHost?.view.isHidden = false
            screenHost?.view.isUserInteractionEnabled = true
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        actionsState.focusRequest += 1
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        directPlayLoadingHost?.remove()
        directPlayLoadingHost = nil
        guard isBeingDismissed || isMovingFromParent || navigationController?.isBeingDismissed == true else { return }
        fetchGeneration += 1
        fetchTask?.cancel()
        fetchTask = nil
        directPlayPending = false
        pendingPlaybackController?.stopPlayback()
        pendingPlaybackController = nil
        clearMediaWarmup()
    }

    @objc private func clearMediaWarmup() {
        mediaWarmupTask?.cancel()
        mediaWarmupTask = nil
        // The cache may already be serving playback before its modal is presented.
        guard fetchTask == nil, pendingPlaybackController == nil, presentedViewController == nil else { return }
        let cache = prefetchCache
        let media = prefetchMedia
        prefetchCache = PlayContextCache()
        prefetchMedia = PlayerMediaWarmupManager(playContextCache: prefetchCache)
        Task { await media?.cancelAll(); await cache.cancelAll() }
    }

    private func startMediaWarmup() {
        mediaWarmupTask?.cancel()
        guard cid > 0, !isBangumi, let media = prefetchMedia else { return }
        let info = PlayInfo(aid: aid, cid: cid, lastPlayCid: lastPlayCid, playTimeInSecond: playTimeInSecond,
                            title: data?.title, coverURL: data?.pic)
        mediaWarmupTask = Task { await media.preload(playInfo: info) }
    }

    private func startFetchingData() {
        mediaWarmupTask?.cancel()
        fetchTask?.cancel()
        fetchGeneration += 1
        let generation = fetchGeneration
        fetchTask = Task { [weak self] in
            await self?.fetchData(generation: generation)
        }
    }

    private func checkFetch(_ generation: Int) throws {
        try Task.checkCancellation()
        guard generation == fetchGeneration else { throw CancellationError() }
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        screenHost.map { [$0] } ?? []
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        if !context.focusHeading.isEmpty,
           context.previouslyFocusedView?.isDescendant(of: view) == true {
            layoutState.allowsScrolling = true
        }
        return super.shouldUpdateFocus(in: context)
    }

    private func updatePlayProgressIfNeeded(progress: BangumiInfo.UserStatus.Progress?, episode: BangumiInfo.Episode) {
        guard let lastEpId = progress?.last_ep_id,
              let lastTime = progress?.last_time,
              lastEpId == episode.id
        else {
            return
        }
        playTimeInSecond = lastTime
        lastPlayCid = episode.cid
        lastPlayTitle = episode.title + " " + episode.long_title
    }

    private func updateSeasonView() {
        seasonState.update(seasons, selected: seasonId)
    }

    private func selectSeason(_ id: Int) {
        guard seasonId != id else { return }
        seasonId = id
        epid = 0
        aid = 0
        cid = 0
        lastPlayCid = nil
        lastPlayTitle = nil
        playTimeInSecond = nil
        updateSeasonView()
        startFetchingData()
    }


    private func setupLoading() {
        if backgroundState.url == nil { backgroundState.setCover(initialCoverURL) }
        backgroundState.isLoading = true
    }

    private func finishLoading() {
        backgroundState.isLoading = false
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    func present(from vc: UIViewController, direatlyEnterVideo: Bool = Settings.direatlyEnterVideo) {
        func selectedFrame(in controller: UIViewController) -> CGRect? {
            if let feed = controller as? FeedCollectionViewController { return feed.selectedThumbnailFrame }
            return controller.children.lazy.compactMap { selectedFrame(in: $0) }.first
        }
        if playbackSourceFrame == nil { playbackSourceFrame = selectedFrame(in: vc) }
        if let frame = playbackSourceFrame, !frame.isEmpty, let window = vc.view.window {
            transitionCoverImage = UIGraphicsImageRenderer(size: frame.size).image { _ in
                window.drawHierarchy(in: window.bounds.offsetBy(dx: -frame.minX, dy: -frame.minY),
                                     afterScreenUpdates: false)
            }
        }
        if let frame = playbackSourceFrame, !frame.isEmpty,
           let snapshot = vc.view.window?.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) {
            let transition = PlaybackCardTransition(snapshot: snapshot, sourceFrame: frame)
            playbackCardTransition = transition
            transitioningDelegate = transition
        }
        if !direatlyEnterVideo {
            modalPresentationStyle = .fullScreen
            vc.present(self, animated: true)
        } else {
            directPlayPending = true
            modalPresentationStyle = .overFullScreen
            view.backgroundColor = .clear
            screenHost?.view.isHidden = true
            directPlayLoadingHost = PlayerLoadingHost(parent: self, overlay: view,
                                                       image: backgroundState.image ?? transitionCoverImage, url: initialCoverURL,
                                                       isExpanded: false)
            playbackCardTransition?.loadingHost = directPlayLoadingHost
            vc.present(self, animated: true) { [weak self] in
                guard let self else { return }
                guard self.directPlayPending, self.view.window != nil else { return }
                self.directPlayPresentationReady = true
                self.startDirectPlaybackIfReady()
            }
        }
    }

    private func startDirectPlaybackIfReady() {
        guard directPlayPending, directPlayDataReady, cid > 0 else { return }
        actionPlay()
    }

    private func exit(with error: Error) {
        directPlayPending = false
        pendingPlaybackController = nil
        directPlayLoadingHost?.remove()
        directPlayLoadingHost = nil
        screenHost?.view.isHidden = false
        Logger.warn(error)
        let alertVC = UIAlertController(title: "获取失败", message: error.localizedDescription, preferredStyle: .alert)
        alertVC.addAction(UIAlertAction(title: "Ok", style: .cancel, handler: { [weak self] _ in
            self?.dismiss(animated: true)
        }))
        present(alertVC, animated: true, completion: nil)
    }

    private func fetchData(generation: Int) async {
        let started = Date()
        guard !Task.isCancelled, generation == fetchGeneration else { return }
        defer {
            if generation == fetchGeneration { fetchTask = nil }
        }
        directPlayDataReady = false
        layoutState.reset()
        setupLoading()
        do {
            if seasonId > 0 {
                isBangumi = true
                let info = try await WebRequest.requestBangumiInfo(seasonID: seasonId)
                try checkFetch(generation)
                episodeCovers = Dictionary(info.episodes.map { ($0.id, $0.cover) }, uniquingKeysWith: { first, _ in first })
                seasons = info.seasons ?? []
                subType = info.type
                if let epi = info.episodes.first(where: { $0.id == info.user_status?.progress?.last_ep_id }) ?? info.episodes.first ?? info.section?.first?.episodes.first {
                    aid = epi.aid
                    cid = epi.cid
                    epid = epi.id
                    updatePlayProgressIfNeeded(progress: info.user_status?.progress, episode: epi)
                }
                pages = info.episodes.map({ VideoPage(cid: $0.cid, page: $0.aid, epid: $0.id, from: "", part: $0.title + " " + $0.long_title) })
            } else if epid > 0 {
                isBangumi = true
                let info = try await WebRequest.requestBangumiInfo(epid: epid)
                try checkFetch(generation)
                episodeCovers = Dictionary(info.episodes.map { ($0.id, $0.cover) }, uniquingKeysWith: { first, _ in first })
                seasons = info.seasons ?? []
                seasonId = info.season_id
                subType = info.type
                if let epi = info.findEpisodeById(epid) ?? info.episodes.first {
                    aid = epi.aid
                    cid = epi.cid
                    updatePlayProgressIfNeeded(progress: info.user_status?.progress, episode: epi)
                } else {
                    throw NSError(domain: "get epi fail", code: -1)
                }
                pages = info.episodes.map({ VideoPage(cid: $0.cid, page: $0.aid, epid: $0.id, from: "", part: $0.title + " " + $0.long_title) })
            }
            let data = try await prefetchCache.detail(aid: aid)
            try checkFetch(generation)
            self.data = data

            if let redirect = data.View.redirect_url?.lastPathComponent, redirect.starts(with: "ep"), let id = Int(redirect.dropFirst(2)), !isBangumi {
                isBangumi = true
                epid = id
                let info = try await WebRequest.requestBangumiInfo(epid: epid)
                try checkFetch(generation)
                episodeCovers = Dictionary(info.episodes.map { ($0.id, $0.cover) }, uniquingKeysWith: { first, _ in first })
                seasons = info.seasons ?? []
                seasonId = info.season_id
                subType = info.type
                pages = info.episodes.map({ VideoPage(cid: $0.cid, page: $0.aid, epid: $0.id, from: "", part: $0.title + " " + $0.long_title) })
                if let epi = info.episodes.first(where: { $0.id == epid }) {
                    updatePlayProgressIfNeeded(progress: info.user_status?.progress, episode: epi)
                }
            }
            if !isBangumi {
                if cid > 0 {
                    startMediaWarmup()
                }
                let playInfo = try? await prefetchCache.playerInfo(aid: aid, cid: cid == 0 ? data.View.cid : cid)
                try checkFetch(generation)
                if cid == 0 {
                    cid = playInfo?.last_play_cid ?? 0
                    if cid <= 0 { cid = data.View.cid }
                }
                if let playInfo, playInfo.last_play_cid == cid {
                    playTimeInSecond = playInfo.playTimeInSecond
                    lastPlayCid = playInfo.last_play_cid
                    lastPlayTitle = data.View.pages?.first(where: { $0.cid == cid })?.part
                }
            }
            if let historyProgress,
               historyProgress.cid == cid || (historyProgress.epid != nil && historyProgress.epid == epid) {
                lastPlayCid = cid
                playTimeInSecond = historyProgress.seconds
            }
            update(with: data)
            startMediaWarmup()
            Logger.debug("[startup] detail ready in \(Int(Date().timeIntervalSince(started) * 1000))ms")
        } catch let err {
            guard !Task.isCancelled, generation == fetchGeneration, !(err is CancellationError) else { return }
            if case let .statusFail(code, _) = err as? RequestError, code == -404 {
                // 解锁港澳台番剧处理
                let ok = await fetchAreaLimitBangumiData(generation: generation)
                guard !Task.isCancelled, generation == fetchGeneration else { return }
                if let ok, !ok {
                    self.exit(with: err)
                }
            } else {
                self.exit(with: err)
            }
        }

        guard !Task.isCancelled, generation == fetchGeneration else { return }
        let statusAid = aid
        WebRequest.requestReplys(aid: statusAid) { [weak self] replys in
            guard let self, self.fetchGeneration == generation, self.aid == statusAid else { return }
            self.commentsState.update(replys)
        }

        WebRequest.requestLikeStatus(aid: aid) { [weak self] isLiked in
            guard let self, self.fetchGeneration == generation, self.aid == statusAid, !self.actionsState.likeInFlight, self.actionsState.acceptsRemote("like"), self.actionsState.acceptsRemote("coin") else { return }
            self.actionsState.liked = isLiked
        }

        WebRequest.requestCoinStatus(aid: aid) { [weak self] coins in
            guard let self, self.fetchGeneration == generation, self.aid == statusAid else { return }
            guard self.actionsState.acceptsRemote("coin") else { return }
            self.actionsState.sentCoins = coins
        }

        if isBangumi {
            layoutState.showsRelated = false
            return
        }

        WebRequest.requestFavoriteStatus(aid: aid) { [weak self] isFavorited in
            guard let self, self.fetchGeneration == generation, self.aid == statusAid else { return }
            guard self.actionsState.acceptsRemote("favorite") else { return }
            self.actionsState.favorited = isFavorited
        }
    }

    private func fetchAreaLimitBangumiData(generation: Int) async -> Bool? {
        guard Settings.areaLimitUnlock else { return false }

        do {
            var info: ApiRequest.BangumiInfo?

            if seasonId > 0 {
                info = try await ApiRequest.requestBangumiInfo(seasonID: seasonId)
                try checkFetch(generation)
            } else if epid > 0 {
                info = try await ApiRequest.requestBangumiInfo(epid: epid)
                try checkFetch(generation)
            }
            guard let info = info else { return false }

            let season = try await WebRequest.requestBangumiSeasonView(seasonID: info.season_id)
            try checkFetch(generation)
            isBangumi = true
            if let epi = season.episodes.first(where: { $0.ep_id == epid }) ?? season.episodes.first {
                aid = epi.aid
                cid = epi.cid
                pages = season.episodes.filter { $0.section_type == 0 }.map({ VideoPage(cid: $0.cid, page: $0.aid, epid: $0.ep_id, from: "", part: $0.index + " " + ($0.index_title ?? "")) })
                episodeCovers = Dictionary(season.episodes.map { ($0.ep_id, $0.cover) }, uniquingKeysWith: { first, _ in first })

                let userEpisodeInfo = try await WebRequest.requestUserEpisodeInfo(epid: epi.ep_id)
                try checkFetch(generation)

                let data = VideoDetail(View: VideoDetail.Info(aid: aid, cid: cid, title: info.title, videos: nil, pic: epi.cover, desc: info.evaluate, owner: VideoOwner(mid: season.up_info.mid, name: season.up_info.uname, face: season.up_info.avatar), pages: nil, dynamic: nil, bvid: epi.bvid, duration: epi.durationSeconds, pubdate: epi.pubdate, ugc_season: nil, redirect_url: nil, stat: VideoDetail.Info.Stat(favorite: info.stat.favorites, coin: info.stat.coins, like: info.stat.likes, share: info.stat.share, danmaku: info.stat.danmakus, view: info.stat.views)), Related: [], Card: VideoDetail.Owner(following: userEpisodeInfo.related_up.first?.is_follow == 1, follower: season.up_info.follower))

                self.data = data
                update(with: data)
                return true
            }

        } catch let err {
            guard !Task.isCancelled, generation == fetchGeneration, !(err is CancellationError) else { return nil }
            print(err)
        }

        return false
    }

    private func update(with data: VideoDetail) {
        layoutState.showsRelated = !isBangumi
        synopsisState.playCount = data.View.stat.view.numberString()
        synopsisState.danmakuCount = data.View.stat.danmaku.numberString()
        synopsisState.followers = (data.Card.follower ?? 0).numberString() + "粉丝"
        synopsisState.uploadDate = data.View.date ?? ""
        synopsisState.bvid = data.View.bvid ?? ""
        actionsState.reset(likes: data.View.stat.like, coins: data.View.stat.coin,
                           favorites: data.View.stat.favorite, showsFavorite: !isBangumi,
                           playTitle: Settings.continuePlay && lastPlayCid == cid ? "继续播放" : "播放")

        synopsisState.duration = data.View.durationString
        synopsisState.title = data.title
        synopsisState.ownerName = data.ownerName
        synopsisState.followed = data.Card.following

        synopsisState.avatar = data.avatar(size: 240)

        coverState.url = data.pic
        backgroundState.setCover(data.pic)
        finishLoading()

        let description = data.View.desc ?? ""
        let status = data.View.dynamic ?? ""
        let notes = [status != description ? status : "", description].filter { !$0.isEmpty }
        synopsisState.text = notes.joined(separator: "\n")
        if !isBangumi {
            pages = data.View.pages ?? []
            seasons = []
        }
        updateSeasonView()
        let entries = pages.map {
            PlayInfo(aid: isBangumi ? $0.page : aid, cid: $0.cid, epid: $0.epid,
                     seasonId: seasonId, subType: subType, title: $0.part,
                     coverURL: $0.epid.flatMap { episodeCovers[$0] } ?? data.pic)
        }
        let currentKey = entries.first { $0.cid == cid }?.sequenceKey ?? ""
        episodeState.update(entries, currentAid: aid, currentKey: currentKey)
        if pages.count > 1 || seasons.count > 1 {
            layoutState.showsEpisodes = true
            if cid == 0 {
                cid = pages.first?.cid ?? 0
            }
        }
        allUgcEpisodes = []
        if let season = data.View.ugc_season {
            if season.sections.count > 1 {
                if let section = season.sections.first(where: { section in section.episodes.contains(where: { episode in episode.aid == data.View.aid }) }) {
                    allUgcEpisodes = section.episodes
                }
            } else {
                allUgcEpisodes = season.sections.first?.episodes ?? []
            }
        }

        collectionState.update(allUgcEpisodes.map {
            PlayInfo(aid: $0.aid, cid: $0.cid, title: $0.title, coverURL: $0.pic)
        }, currentAid: aid)
        collectionHeadingState.title = "合集 \(data.View.ugc_season?.title ?? "")  \(data.View.ugc_season?.sections.first?.title ?? "")"
        relatedState.update(data.Related.map {
            PlayInfo(aid: $0.aid, cid: $0.cid, title: $0.title, coverURL: $0.pic)
        }, currentAid: aid)
        directPlayDataReady = true
        startDirectPlaybackIfReady()
    }

    private func actionShowUpSpace() {
        let upSpaceVC = UpSpaceViewController()
        upSpaceVC.mid = data?.View.owner.mid
        present(upSpaceVC, animated: true)
    }

    private func actionFollow() {
        guard let mid = data?.View.owner.mid, let revision = actionsState.begin("follow") else { return }
        let generation = fetchGeneration
        let followed = !synopsisState.followed
        WebRequest.follow(mid: mid, follow: followed) { [weak self] result in
            guard let self, self.fetchGeneration == generation else { return }
            guard self.actionsState.finish("follow", revision: revision, success: (try? result.get()) != nil) else { return }
            switch result {
            case .success: self.synopsisState.followed = followed
            case let .failure(error): self.actionsState.errorMessage = error.localizedDescription
            }
        }
    }

    private func actionPlay() {
        guard directPlayPending || pendingPlaybackController == nil else { return }
        let player = pendingPlaybackController ?? VideoPlayerViewController(playInfo: PlayInfo(aid: aid, cid: cid, epid: epid, seasonId: seasonId, subType: subType, lastPlayCid: lastPlayCid, playTimeInSecond: playTimeInSecond, title: data?.title, coverURL: data?.pic),
                                               playContextCache: isBangumi ? nil : prefetchCache,
                                               mediaWarmupManager: isBangumi ? nil : prefetchMedia)
        pendingPlaybackController = player
        player.data = data
        player.initialCoverImage = backgroundState.image ?? transitionCoverImage
        if pages.count > 0, let index = pages.firstIndex(where: { $0.cid == cid }) {
            let seq = pages.map({ PlayInfo(aid: isBangumi ? $0.page : aid, cid: $0.cid, epid: $0.epid, seasonId: seasonId, subType: subType, title: $0.part, coverURL: $0.epid.flatMap { episodeCovers[$0] } ?? data?.pic) })
            if seq.count > 0 {
                player.sequenceProvider = VideoSequenceProvider(seq: seq, currentIndex: index)
            }
        }
        if !isBangumi, allUgcEpisodes.count > 0, let index = allUgcEpisodes.firstIndex(where: { $0.cid == cid }) {
            let seq = allUgcEpisodes.map({ PlayInfo(aid: $0.aid, cid: $0.cid, title: $0.title) })
            if seq.count > 0 {
                player.sequenceProvider = VideoSequenceProvider(seq: seq, currentIndex: index)
            }
        }
        if directPlayLoadingHost == nil {
            directPlayLoadingHost = PlayerLoadingHost(parent: self, overlay: view,
                                                      image: backgroundState.image, url: data?.pic, isExpanded: false)
        }
        player.entranceLoadingHost = directPlayLoadingHost
        // Start requests now; only modal presentation waits for the card transition.
        player.loadViewIfNeeded()
        if directPlayPending, !directPlayPresentationReady {
            return
        }
        directPlayPending = false
        if directPlayPresentationReady {
            directPlayLoadingHost?.holdAbovePresentation()
            directPlayLoadingHost = nil
            present(player, animated: false) { player.adoptEntranceLoading() }
            pendingPlaybackController = nil
        } else {
            let focusedView = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView
            let frame = focusedView?.convert(focusedView?.bounds ?? .zero, to: view) ?? .zero
            guard let loading = directPlayLoadingHost else { return }
            screenHost?.view.isUserInteractionEnabled = false
            loading.animateEntrance(from: frame) { [weak self] in
                guard let self, self.pendingPlaybackController === player,
                      self.view.window != nil, !self.isBeingDismissed else { return }
                loading.holdAbovePresentation()
                self.directPlayLoadingHost = nil
                self.present(player, animated: false) { player.adoptEntranceLoading() }
                self.pendingPlaybackController = nil
            }
        }
    }

    private func actionLike() {
        guard let change = actionsState.beginLike() else { return }
        let aid = aid
        let liked = actionsState.liked
        Task { [weak self] in
            let success = await WebRequest.requestLike(aid: aid, like: liked)
            guard let self, self.aid == aid else { return }
            self.actionsState.finishLike(change, success: success)
        }
    }

    private func actionCoin() {
        guard actionsState.sentCoins < 2, let revision = actionsState.begin("coin") else { return }
        let aid = aid
        let generation = fetchGeneration
        let counts = actionsState.sentCoins == 0 ? [1, 2] : [1]
        let state = ActionSelectionState(title: "投币个数", options: counts.map(String.init), layout: .row)
        WebRequest.requestTodayCoins { [weak self, weak state] todayCoins in
            guard let self, let state, self.aid == aid, self.fetchGeneration == generation, state.isActive else { return }
            state.updateMessage("今日已投(\(todayCoins / 10)/5)个币")
        }
        let picker = ActionSelectionViewController(state: state) { [weak self] index in
            guard let self, self.aid == aid, self.fetchGeneration == generation, counts.indices.contains(index) else { return }
            let count = counts[index]
            WebRequest.requestCoin(aid: aid, num: count) { [weak self] result in
                guard let self, self.aid == aid, self.fetchGeneration == generation else { return }
                guard self.actionsState.finish("coin", revision: revision, success: (try? result.get()) != nil) else { return }
                switch result {
                case .success: self.actionsState.recordCoins(count)
                case let .failure(error): self.actionsState.errorMessage = error.localizedDescription
                }
            }
        } onCancel: { [weak self] in
            _ = self?.actionsState.finish("coin", revision: revision, success: false)
        }
        present(picker, animated: true)
    }

    private func actionFavorite() {
        guard let revision = actionsState.begin("favorite") else { return }
        let requestedAid = aid
        let generation = fetchGeneration
        Task { [weak self] in
            let favList: [FavListData]
            do { favList = try await WebRequest.requestFavVideosList() } catch {
                guard let self, self.aid == requestedAid, self.fetchGeneration == generation else { return }
                if self.actionsState.finish("favorite", revision: revision, success: false) {
                    self.actionsState.errorMessage = error.localizedDescription
                }
                return
            }
            guard let self, self.aid == requestedAid, self.fetchGeneration == generation else { return }
            guard self.viewIfLoaded?.window != nil, self.presentedViewController == nil else {
                _ = self.actionsState.finish("favorite", revision: revision, success: false)
                return
            }
            if actionsState.favorited {
                WebRequest.removeFavorite(aid: aid, mid: favList.map { $0.id }) { [weak self] result in
                    guard let self, self.aid == requestedAid, self.fetchGeneration == generation else { return }
                    guard self.actionsState.finish("favorite", revision: revision, success: (try? result.get()) != nil) else { return }
                    switch result {
                    case .success:
                        self.actionsState.favoriteCount = max(0, self.actionsState.favoriteCount - 1)
                        self.actionsState.favorited = false
                    case let .failure(error): self.actionsState.errorMessage = error.localizedDescription
                    }
                }
                return
            }
            let aid = aid
            let state = ActionSelectionState(title: "收藏", options: favList.map { $0.title })
            let picker = ActionSelectionViewController(state: state) { [weak self] index in
                guard let self, self.aid == aid, self.fetchGeneration == generation, favList.indices.contains(index) else { return }
                WebRequest.requestFavorite(aid: aid, mid: favList[index].id) { [weak self] result in
                    guard let self, self.aid == aid, self.fetchGeneration == generation else { return }
                    guard self.actionsState.finish("favorite", revision: revision, success: (try? result.get()) != nil) else { return }
                    switch result {
                    case .success:
                        self.actionsState.favoriteCount += 1
                        self.actionsState.favorited = true
                    case let .failure(error): self.actionsState.errorMessage = error.localizedDescription
                    }
                }
            } onCancel: { [weak self] in
                _ = self?.actionsState.finish("favorite", revision: revision, success: false)
            }
            present(picker, animated: true)
        }
    }

    private func actionDislike() {
        actionsState.disliked.toggle()
        ApiRequest.requestDislike(aid: aid, dislike: actionsState.disliked)
    }
}

extension VideoDetailViewController {
    private func playEpisode(at index: Int) {
        guard pages.indices.contains(index) else { return }
        layoutState.collapsed = false
        let page = pages[index]
        let player = VideoPlayerViewController(playInfo: PlayInfo(aid: isBangumi ? page.page : aid, cid: page.cid, epid: page.epid, seasonId: seasonId, subType: subType, lastPlayCid: lastPlayCid, playTimeInSecond: playTimeInSecond, title: page.part, coverURL: page.epid.flatMap { episodeCovers[$0] } ?? data?.pic))
        player.initialCoverImage = backgroundState.image
        player.data = isBangumi ? nil : data
        player.sequenceProvider = VideoSequenceProvider(seq: episodeState.entries, currentIndex: index)
        present(player, animated: true)
    }

    private func openRelatedVideo(aid: Int, cid: Int) {
        let detailVC = VideoDetailViewController.create(aid: aid, cid: cid)
        if Settings.direatlyEnterVideo {
            detailVC.present(from: self)
        } else if Settings.showRelatedVideoInCurrentVC {
            self.aid = aid
            self.cid = cid
            startFetchingData()
        } else {
            detailVC.present(from: self, direatlyEnterVideo: false)
        }
    }

}


class ContentDetailViewController: UIViewController {
    private var heading = ""
    private var content = ""

    static func createDesp(content: String) -> ContentDetailViewController {
        let vc = ContentDetailViewController()
        vc.modalPresentationStyle = .overFullScreen
        vc.heading = "简介"
        vc.content = content
        return vc
    }

    static func createReply(content: String) -> ContentDetailViewController {
        let vc = ContentDetailViewController()
        vc.modalPresentationStyle = .overFullScreen
        vc.heading = "评论"
        vc.content = content
        return vc
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: FullTextScreen(heading: heading, content: content))
        view.backgroundColor = .clear
        host.view.backgroundColor = .clear
        restoresFocusAfterTransition = true
        addChild(host)
        view.addSubview(host.view)
        host.view.makeConstraintsToBindToSuperview()
        host.didMove(toParent: self)
    }
}

struct FullTextScreen: View {
    let heading: String
    let content: String

    var body: some View {
        VStack(spacing: 24) {
            Text(heading).font(.title2)
            SelectableFullText(content: content)
                .frame(height: min(560, max(140, (content as NSString).boundingRect(
                    with: CGSize(width: 1160, height: CGFloat.greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: UIFont.systemFont(ofSize: 36)], context: nil).height + 48)))
                .scrollViewportFade()
        }
        .detailModalStyle()
    }
}

private struct SelectableFullText: UIViewRepresentable {
    let content: String

    func makeUIView(context: Context) -> UITextView {
        let text = UITextView()
        text.backgroundColor = .clear
        text.font = .systemFont(ofSize: 36)
        text.textColor = .white
        text.isScrollEnabled = true
        text.isSelectable = true
        text.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        return text
    }

    func updateUIView(_ text: UITextView, context: Context) {
        if text.text != content { text.text = content }
    }
}
