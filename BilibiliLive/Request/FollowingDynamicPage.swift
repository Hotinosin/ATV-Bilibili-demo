import Foundation

struct FollowingDynamicPage {
    let posts: [FollowingDynamicPost]
    let nextOffset: String?

    init?(payload: [String: Any]) {
        guard let hasMore = payload["has_more"] as? Bool else { return nil }
        let items = payload["items"] as? [Any]
        guard items != nil || (!hasMore && (payload["items"] == nil || payload["items"] is NSNull)) else { return nil }
        posts = (items ?? []).compactMap { ($0 as? [String: Any]).flatMap(FollowingDynamicPost.init(payload:)) }
        nextOffset = hasMore ? (payload["offset"] as? String ?? (payload["offset"] as? NSNumber)?.stringValue) : nil
    }
}

struct FollowingDynamicTimeline {
    private(set) var posts: [FollowingDynamicPost] = []
    private(set) var nextOffset: String?
    private var seenIDs: Set<String> = []
    private var seenOffsets: Set<String> = []

    mutating func apply(_ page: FollowingDynamicPage, refreshing: Bool) {
        if refreshing { self = Self() }
        let newPosts = page.posts.filter { seenIDs.insert($0.id).inserted }
        posts.append(contentsOf: newPosts)
        nextOffset = page.nextOffset.flatMap { !$0.isEmpty && seenOffsets.insert($0).inserted ? $0 : nil }
    }
}

@MainActor final class FollowingDynamicSource {
    private struct Key: Hashable {
        let offset: String?
        let page: Int
    }

    private let session: () -> UUID
    private let now: () -> Date
    private let load: (String?, Int) async throws -> FollowingDynamicPage
    private var account: UUID?
    private var generation = 0
    private var pending: [Key: Task<FollowingDynamicPage, Error>] = [:]
    private var cached: [Key: FollowingDynamicPage] = [:]
    private var cacheOrder: [Key] = []
    private var firstPageLoadedAt: Date?
    var paginationGeneration: Int? { account == session() ? generation : nil }
    var firstPageExpired: Bool {
        guard account == session(), let firstPageLoadedAt else { return false }
        return now().timeIntervalSince(firstPageLoadedAt) > FeedRefreshPolicy.defaultInterval
    }

    init(session: @escaping () -> UUID, now: @escaping () -> Date = Date.init,
         load: @escaping (String?, Int) async throws -> FollowingDynamicPage) {
        self.session = session
        self.now = now
        self.load = load
    }

    func page(offset: String?, page: Int, refreshing: Bool = false) async throws -> FollowingDynamicPage {
        let account = session()
        if self.account != account {
            reset()
            self.account = account
        }
        let key = Key(offset: offset, page: page)
        if let task = pending[key] { return try await result(of: task, generation: generation) }
        if refreshing { reset() }
        if let result = cached[key] { return result }

        let generation = self.generation
        let task = Task { [weak self, load] in
            defer { if self?.generation == generation { self?.pending[key] = nil } }
            let result = try await load(offset, page)
            try Task.checkCancellation()
            guard let self, self.generation == generation, session() == account else { throw CancellationError() }
            cached[key] = result
            cacheOrder.append(key)
            if cached.count > 8, let index = cacheOrder.firstIndex(where: { $0.offset != nil }) {
                cached.removeValue(forKey: cacheOrder.remove(at: index))
            }
            if offset == nil, page == 1 { firstPageLoadedAt = now() }
            return result
        }
        pending[key] = task
        return try await result(of: task, generation: generation)
    }

    private func result(of task: Task<FollowingDynamicPage, Error>, generation: Int) async throws -> FollowingDynamicPage {
        let page = try await task.value
        try Task.checkCancellation()
        guard paginationGeneration == generation else { throw CancellationError() }
        return page
    }

    private func reset() {
        generation += 1
        firstPageLoadedAt = nil
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        cached.removeAll()
        cacheOrder.removeAll()
    }
}

struct FollowingDynamicPost: Identifiable {
    let id: String
    let content: Content
    let original: Content?

    init?(payload: [String: Any]) {
        guard let id = payload["id_str"] as? String, !id.isEmpty,
              let content = Content(payload: payload) else { return nil }
        self.id = id
        self.content = content
        original = (payload["orig"] as? [String: Any]).flatMap(Content.init(payload:))
    }

    struct Content {
        let author: String
        let avatar: URL?
        let time: String?
        let title: String?
        let text: String?
        let gallery: [Picture]
        let images: [Picture]
        let video: Video?
        let live: Live?
        let reservation: Reservation?

        init?(payload: [String: Any]) {
            guard let modules = payload["modules"] as? [String: Any],
                  let author = modules["module_author"] as? [String: Any],
                  let name = author["name"] as? String, !name.isEmpty else { return nil }
            self.author = name
            avatar = FollowingDynamicPost.imageURL(author["face"] as? String)
            time = author["pub_time"] as? String
            let dynamic = modules["module_dynamic"] as? [String: Any]
            let major = dynamic?["major"] as? [String: Any]
            let additional = dynamic?["additional"] as? [String: Any]
            let opus = major?["opus"] as? [String: Any]
            let article = major?["article"] as? [String: Any]
            let archive = major?["archive"] as? [String: Any]
            let episode = major?["pgc"] as? [String: Any]
            let playableVideo = archive.flatMap { Video(payload: $0, isEpisode: false) }
                ?? episode.flatMap { Video(payload: $0, isEpisode: true) }
            video = playableVideo

            let liveCard = Self.liveCard(major)
            let activeLive = liveCard.flatMap(Live.init(payload:))
            live = activeLive
            let reserve = additional?["reserve"] as? [String: Any]
            reservation = Self.nonempty(reserve?["title"] as? String).map { title in
                Reservation(title: title, details: ["desc1", "desc2", "desc3"].compactMap { Self.bodyText(reserve?[$0]) })
            }
            let card = (activeLive == nil ? liveCard : nil) ?? Self.previewCard(major: major, additional: additional)
                ?? (playableVideo == nil ? archive ?? episode : nil)
            let titles = [opus?["title"], article?["title"], card?["title"]]
            title = titles.lazy.compactMap { Self.nonempty($0 as? String) }.first
            let descriptions = [opus?["summary"], dynamic?["desc"], article?["desc"], card?["desc"],
                                card?["desc1"], card?["desc_first"], (major?["none"] as? [String: Any])?["tips"]]
            text = descriptions.lazy.compactMap(Self.bodyText).first

            let draw = major?["draw"] as? [String: Any]
            let pictures = (opus?["pics"] as? [[String: Any]]) ?? (draw?["items"] as? [[String: Any]]) ?? []
            let inline = pictures.compactMap(Picture.init(payload:))
            let articleCovers = ((article?["covers"] as? [String]) ?? []).compactMap {
                FollowingDynamicPost.imageURL($0).map { Picture(url: $0, aspectRatio: 16.0 / 9) }
            }
            gallery = inline + articleCovers
            let cover = FollowingDynamicPost.imageURL(card?["cover"] as? String)
            images = gallery + (cover.map { [Picture(url: $0, aspectRatio: 16.0 / 9)] } ?? [])
        }

        private static func liveCard(_ major: [String: Any]?) -> [String: Any]? {
            if let live = major?["live"] as? [String: Any] { return live }
            guard let recommendation = major?["live_rcmd"] as? [String: Any],
                  let content = recommendation["content"] as? String,
                  let payload = (try? JSONSerialization.jsonObject(with: Data(content.utf8))) as? [String: Any]
            else { return nil }
            return payload["live_play_info"] as? [String: Any]
        }

        private static func previewCard(major: [String: Any]?, additional: [String: Any]?) -> [String: Any]? {
            for key in ["common", "ugc_season", "music"] {
                if let card = major?[key] as? [String: Any] { return card }
            }
            for key in ["vote", "ugc"] {
                if let card = additional?[key] as? [String: Any] { return card }
            }
            return nil
        }

        private static func bodyText(_ value: Any?) -> String? {
            guard let body = value as? [String: Any] else { return nonempty(value as? String) }
            let nodes = body["rich_text_nodes"] as? [[String: Any]]
            return nonempty(body["text"] as? String) ?? nonempty(nodes?.compactMap { $0["text"] as? String }.joined())
        }

        private static func nonempty(_ text: String?) -> String? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return text
        }
    }

    struct Picture {
        let url: URL
        let aspectRatio: Double
        var isLong: Bool { aspectRatio < 0.5 }

        init(url: URL, aspectRatio: Double) {
            self.url = url
            self.aspectRatio = aspectRatio
        }

        init?(payload: [String: Any]) {
            guard let url = FollowingDynamicPost.imageURL(payload["url"] as? String ?? payload["src"] as? String) else { return nil }
            let width = payload["width"] as? Double ?? 0
            let height = payload["height"] as? Double ?? 0
            self.init(url: url, aspectRatio: width > 0 && height > 0 ? width / height : 1)
        }
    }

    struct Reservation {
        let title: String
        let details: [String]
    }

    struct Live {
        let roomID: Int
        let title: String
        let cover: URL?

        init?(payload: [String: Any]) {
            if let status = FollowingDynamicPost.integer(payload["live_status"] ?? payload["live_state"]), status != 1 { return nil }
            let roomIDs = ["room_id", "roomid", "id"].compactMap { FollowingDynamicPost.integer(payload[$0]) }
            let roomURL = FollowingDynamicPost.imageURL(payload["jump_url"] as? String)
            let roomFromURL = roomURL?.host == "live.bilibili.com" ? roomURL.flatMap { Int($0.lastPathComponent) } : nil
            guard let id = roomIDs.first(where: { $0 > 0 }) ?? roomFromURL, id > 0 else { return nil }
            roomID = id
            title = payload["title"] as? String ?? ""
            cover = FollowingDynamicPost.imageURL(payload["cover"] as? String)
        }
    }

    struct Video: Hashable {
        let aid: Int
        let episodeID: Int?
        let title: String
        let cover: URL?
        let duration: String?
        let plays: String?
        let danmaku: String?

        init?(payload: [String: Any], isEpisode: Bool) {
            let key = isEpisode ? "epid" : "aid"
            let id = FollowingDynamicPost.integer(payload[key])
            guard let id, id > 0 else { return nil }
            aid = isEpisode ? 0 : id
            episodeID = isEpisode ? id : nil
            title = payload["title"] as? String ?? ""
            cover = FollowingDynamicPost.imageURL(payload["cover"] as? String)
            duration = payload["duration_text"] as? String
            let stats = payload["stat"] as? [String: Any]
            plays = stats?["play"] as? String
            danmaku = stats?["danmaku"] as? String
        }
    }

    private static func integer(_ value: Any?) -> Int? {
        value as? Int ?? (value as? String).flatMap(Int.init)
    }

    private static func imageURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value.hasPrefix("//") ? "https:" + value : value),
              url.scheme == "https" || url.scheme == "http", url.host != nil else { return nil }
        return url
    }
}
