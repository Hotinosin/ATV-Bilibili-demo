//
//  SearchResultViewController.swift
//  BilibiliLive
//

import SwiftUI
import UIKit

class SearchResultViewController: UIViewController {
    fileprivate let state = SearchResultsState()
    private var searchText = ""
    private let suggestDelayWork = DelayWork(delay: 1.0, noDelayForFirstTask: true)
    private var showHistorySuggest = false
    private let hotSuggestLimit = 6
    private var hotSuggestsCache: [SuggestEntry] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: SearchResultsScreen(state: state, onSelect: { [weak self] item in
            self?.select(item)
        }, onFocus: { [weak self] in
            guard let self else { return }
            Settings.addHistory(searchText)
        }))
        addChild(host)
        view.addSubview(host.view)
        host.view.makeConstraintsToBindToSuperview()
        host.view.backgroundColor = .clear
        host.didMove(toParent: self)
    }

    private func select(_ item: SearchResultItem) {
        switch item {
        case let .video(data):
            VideoDetailViewController.create(aid: data.aid, cid: 0).present(from: self)
        case let .bangumi(data):
            VideoDetailViewController.create(seasonId: data.season_id).present(from: self)
        case let .user(data):
            let space = UpSpaceViewController()
            space.mid = data.mid
            present(space, animated: true)
        case let .liveRoom(data):
            let player = LivePlayerViewController()
            player.room = LiveRoom(title: data.title, room_id: data.roomid, uname: data.uname,
                                   keyframe: data.cover?.absoluteString, face: data.uface, cover_from_user: data.user_cover)
            present(player, animated: true)
        }
    }
}

enum SearchResultItem: Hashable {
    case video(SearchResult.Video)
    case bangumi(SearchResult.Bangumi)
    case user(SearchResult.User)
    case liveRoom(SearchLiveResult.Result.LiveRoom)

    var id: String {
        switch self {
        case let .video(data): "video.\(data.aid)"
        case let .bangumi(data): "season.\(data.season_id)"
        case let .user(data): "user.\(data.mid)"
        case let .liveRoom(data): "live.\(data.roomid)"
        }
    }

    var displayData: (any DisplayData)? {
        switch self {
        case let .video(data): data
        case let .bangumi(data): data
        case .user: nil
        case let .liveRoom(data): data
        }
    }
}

struct SearchResultSection: Identifiable {
    let title: String
    let items: [SearchResultItem]
    let grid: Bool
    var id: String { title }

    static func sections(search: SearchResult?, live: SearchLiveResult?) -> [Self] {
        var result: [Self] = []
        for section in search?.result ?? [] {
            let title: String
            let items: [SearchResultItem]
            let grid: Bool
            switch section {
            case let .video(data): title = "视频"; items = data.map(SearchResultItem.video); grid = false
            case let .bangumi(data): title = "番剧"; items = data.map(SearchResultItem.bangumi); grid = false
            case let .movie(data): title = "影视"; items = data.map(SearchResultItem.bangumi); grid = true
            case let .user(data): title = "用户"; items = data.map(SearchResultItem.user); grid = false
            case .none: continue
            }
            var seen = Set<String>()
            let unique = items.filter { seen.insert($0.id).inserted }
            if !unique.isEmpty { result.append(Self(title: title, items: unique, grid: grid)) }
        }
        if let rooms = live?.result.live_room, !rooms.isEmpty {
            var seen = Set<Int>()
            let items = rooms.filter { seen.insert($0.roomid).inserted }.map(SearchResultItem.liveRoom)
            result.append(Self(title: "直播", items: items, grid: false))
        }
        return result
    }
}

@MainActor final class SearchResultsState: ObservableObject {
    @Published private(set) var sections: [SearchResultSection] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    private(set) var query = ""
    private var generation = 0
    private var task: Task<Void, Never>?

    deinit { task?.cancel() }

    func search(_ key: String, debounce: Duration = .milliseconds(1500)) {
        stop()
        query = key
        sections = []
        failed = false
        guard !key.isEmpty else { return }
        loading = true
        let current = generation
        task = Task { [weak self] in
            do { try await Task.sleep(for: debounce) } catch { return }
            guard let self, !Task.isCancelled, current == generation else { return }
            async let search = try? WebRequest.requestSearchResult(key: key)
            async let live = try? WebRequest.requestSearchLiveResult(key: key)
            let (searchResult, liveResult) = await (search, live)
            guard !Task.isCancelled, current == generation else { return }
            sections = SearchResultSection.sections(search: searchResult, live: liveResult)
            failed = searchResult == nil && liveResult == nil
            loading = false
            task = nil
        }
    }

    func stop() {
        generation += 1
        task?.cancel()
        task = nil
        loading = false
    }
}

struct SearchResultsScreen: View {
    @ObservedObject var state: SearchResultsState
    let onSelect: (SearchResultItem) -> Void
    let onFocus: () -> Void
    @FocusState private var focused: String?

    var body: some View {
        GeometryReader { geometry in
            let spacing: CGFloat = Settings.displayStyle == .large ? 70 : 60
            let width = max(200, geometry.size.width * Settings.displayStyle.fractionalWidth - spacing)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 40) {
                    ForEach(state.sections) { section in
                        Text(section.title).font(.system(size: 36, weight: .semibold)).padding(.horizontal, spacing / 2)
                        if section.grid {
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: spacing), count: Settings.displayStyle.feedColCount), spacing: 24) {
                                ForEach(section.items, id: \.id) { item in card(item, width: width) }
                            }
                            .padding(.horizontal, spacing / 2)
                        } else {
                            ScrollView(.horizontal) {
                                LazyHStack(alignment: .top, spacing: spacing) {
                                    ForEach(section.items, id: \.id) { item in card(item, width: width) }
                                }
                                .padding(.horizontal, spacing / 2)
                                .padding(.vertical, 20)
                            }
                            .scrollClipDisabled()
                        }
                    }
                    if state.loading { ProgressView().frame(maxWidth: .infinity) }
                    if state.failed {
                        Button("重新加载搜索结果") { state.search(state.query, debounce: .zero) }
                            .padding(.horizontal, spacing / 2)
                    }
                }
                .padding(.vertical, 40)
            }
            .onChange(of: focused) { previous, current in
                if previous == nil, current != nil { onFocus() }
            }
            .scrollViewportFade()
            .onDisappear { state.stop() }
            .onAppear {
                if state.sections.isEmpty, !state.loading, !state.query.isEmpty, !state.failed {
                    state.search(state.query)
                }
            }
        }
    }

    @ViewBuilder private func card(_ item: SearchResultItem, width: CGFloat) -> some View {
        Button { onSelect(item) } label: {
            if case let .user(user) = item { Text(user.uname) }
            else { Text(item.displayData?.title ?? "") }
        }
        .buttonStyle(SearchResultCardStyle(item: item, width: width))
        .focused($focused, equals: item.id)
        .accessibilityIdentifier("search.result." + item.id)
    }
}

private struct SearchResultCardStyle: ButtonStyle {
    let item: SearchResultItem
    let width: CGFloat
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if case let .user(user) = item {
                HStack(spacing: 20) {
                    CachedRemoteImage(url: user.upic.addSchemeIfNeed(), downsampleSize: CGSize(width: 80, height: 80), contentMode: .scaleAspectFill)
                        .frame(width: 80, height: 80).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 16) {
                        FocusedMarquee(text: user.uname, focused: focused).frame(height: 36)
                        Text(user.usign).font(.system(size: 20)).lineLimit(1).foregroundStyle(.white.opacity(0.75))
                    }
                }
                .padding(30).frame(width: width, height: 140)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: normailSornerRadius))
                .scaleEffect(focused ? standardFocusScale : 1)
            } else if let data = item.displayData {
                FeedCardView(data: data, width: width, focused: focused)
            }
        }
        .shadow(color: .black.opacity(focused ? 0.2 : 0), radius: 9, y: 4)
        .animation(.easeOut(duration: 0.18), value: focused)
    }
}

extension SearchResultViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        guard searchController.searchBar.text != "清空历史" else { return }
        if let text = searchController.searchBar.text {
            searchText = text
            if state.query != text { state.search(text) }
        }

        if let text = searchController.searchBar.text, !text.isEmpty {
            showHistorySuggest = false
            suggestDelayWork.submit {
                let result = try await WebRequest.requestSuggest(key: text)
                searchController.searchSuggestions = result.result.tag.map {
                    SuggestEntry(title: $0.term, iconImage: UIImage(systemName: "magnifyingglass"))
                }
            }
        } else {
            suggestDelayWork.cancel()
            // 添加showHistorySuggest判断避免可能重复执行
            if !showHistorySuggest {
                showHistorySuggest = true
                // 清空搜索词后优先显示热搜词，失败时回退到历史搜索词
                suggestDelayWork.submit { [weak self] in
                    guard let self else { return }
                    if !self.hotSuggestsCache.isEmpty {
                        searchController.searchSuggestions = self.buildSuggestions(hotSuggests: self.hotSuggestsCache)
                        return
                    }
                    do {
                        let hotSuggests = try await self.fetchHotSuggestions()
                        self.hotSuggestsCache = hotSuggests
                        searchController.searchSuggestions = self.buildSuggestions(hotSuggests: hotSuggests)
                    } catch {
                        searchController.searchSuggestions = self.buildHistorySuggestions()
                    }
                }
            }
        }
    }

    func updateSearchResults(for searchController: UISearchController, selecting searchSuggestion: any UISearchSuggestion) {
        // 选中建议词后添加搜索历史
        if searchSuggestion.localizedDescription == "清空历史" {
            Settings.clearHistory()
            searchController.searchSuggestions = []
            searchController.searchBar.text = nil
            showHistorySuggest = false
            updateSearchResults(for: searchController)
        } else if let text = searchController.searchBar.text {
            Settings.addHistory(text)
        }
    }
}

private extension SearchResultViewController {
    func fetchHotSuggestions() async throws -> [SuggestEntry] {
        let result = try await WebRequest.requestSearchHotMobile(limit: hotSuggestLimit)
        return result.list.map {
            SuggestEntry(title: $0.show_name, iconImage: UIImage(systemName: "flame"))
        }
    }

    func buildSuggestions(hotSuggests: [SuggestEntry]) -> [SuggestEntry] {
        buildHistorySuggestions() + hotSuggests
    }

    func buildHistorySuggestions() -> [SuggestEntry] {
        var suggests = Settings.searchHistories.map {
            SuggestEntry(title: $0, iconImage: UIImage(systemName: "clock"))
        }
        if !suggests.isEmpty {
            suggests.append(SuggestEntry(title: "清空历史", iconImage: UIImage(systemName: "trash")))
        }
        return suggests
    }
}

extension WebRequest {
    static func requestSearchResult(key: String) async throws -> SearchResult {
        try await request(url: "https://api.bilibili.com/x/web-interface/search/all/v2", parameters: ["keyword": key])
    }

    static func requestSearchLiveResult(key: String) async throws -> SearchLiveResult {
        try await request(url: "https://api.bilibili.com/x/web-interface/wbi/search/type", parameters: ["keyword": key, "search_type": "live"])
    }

    static func requestSuggest(key: String) async throws -> SuggestResult {
        try await request(url: "https://api.bilibili.com/x/web-interface/suggest", parameters: ["term": key])
    }

    static func requestSearchHotMobile(limit: Int) async throws -> SearchHotMobileResult {
        try await request(url: "https://app.bilibili.com/x/v2/search/trending/ranking", parameters: ["limit": limit])
    }
}

struct SearchResult: Decodable, Hashable {
    struct Video: Codable, Hashable, DisplayData {
        let type: String
        let author: String
        let upic: String
        let aid: Int
        let pubdate: Int
        let danmaku: Int
        let play: Int?
        let duration: String?

        // DisplayData
        var title: String
        var ownerName: String { author }
        let pic: URL?
        var avatar: URL? { URL(string: upic) }
        var date: String? { DateFormatter.stringFor(timestamp: pubdate) }
        var overlay: DisplayOverlay? {
            var leftItems = [DisplayOverlay.DisplayOverlayItem]()
            var rightItems = [DisplayOverlay.DisplayOverlayItem]()
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "play.rectangle", text: play == 0 ? "-" : play?.numberString() ?? "-"))
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "list.bullet.rectangle", text: danmaku == 0 ? "-" : danmaku.numberString()))
            if let duration {
                rightItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: duration))
            }
            return DisplayOverlay(leftItems: leftItems, rightItems: rightItems)
        }
    }

    struct Bangumi: Codable, Hashable, DisplayData {
        let season_id: Int
        let styles: String
        let cover: URL
        let pubtime: Int

        // DisplayData
        var title: String
        var ownerName: String { styles }
        var pic: URL? { cover }
        var date: String? { DateFormatter.stringFor(timestamp: pubtime) }
    }

    struct User: Codable, Hashable {
        let uname: String
        let upic: URL
        let usign: String
        let mid: Int
    }

    enum DataType: String, Codable {
        case video
        case media_bangumi
        case media_ft
        case bili_user
    }

    enum Section: Decodable, Hashable {
        case video(_ video: [Video])
        case bangumi(_ bangumi: [Bangumi])
        case movie(_ movie: [Bangumi])
        case user(_ user: [User])
        case none

        enum CodingKeys: CodingKey {
            case result_type
            case data
        }

        init(from decoder: Decoder) throws {
            let container: KeyedDecodingContainer<SearchResult.Section.CodingKeys> = try decoder.container(keyedBy: SearchResult.Section.CodingKeys.self)
            let result_type = try? container.decode(DataType.self, forKey: .result_type)
            switch result_type {
            case .video:
                var video = try container.decode([Video].self, forKey: .data)
                video.indices.forEach({ video[$0].title = video[$0].title.removingHTMLTags() })
                // 过滤只保留视频类型，去掉直播和课堂等类型
                video = video.filter { $0.type == "video" }
                video = video.uniqued()
                self = .video(video)
            case .media_bangumi:
                var bangumi = try container.decode([Bangumi].self, forKey: .data)
                if bangumi.count == 0 {
                    self = .none
                    break
                }
                bangumi.indices.forEach({ bangumi[$0].title = bangumi[$0].title.removingHTMLTags() })
                bangumi = bangumi.uniqued()
                self = .bangumi(bangumi)
            case .media_ft:
                var bangumi = try container.decode([Bangumi].self, forKey: .data)
                if bangumi.count == 0 {
                    self = .none
                    break
                }
                bangumi.indices.forEach({ bangumi[$0].title = bangumi[$0].title.removingHTMLTags() })
                bangumi = bangumi.uniqued()
                self = .movie(bangumi)
            case .bili_user:
                var user = try container.decode([User].self, forKey: .data)
                if user.count == 0 {
                    self = .none
                    break
                }
                user = user.uniqued()
                self = .user(user)
            case .none:
                self = .none
            }
        }
    }

    let result: [Section]
}

struct SearchLiveResult: Decodable, Hashable {
    struct Result: Codable, Hashable {
        let live_room: [LiveRoom]?

        struct LiveRoom: Codable, Hashable, DisplayData {
            let uname: String
            let uface: URL?
            let user_cover: URL?
            let cover: URL?
            let roomid: Int
            let cate_name: String
            let titleWithHtml: String

            // DisplayData
            var title: String { titleWithHtml.removingHTMLTags() }
            var ownerName: String { uname.removingHTMLTags() }
            var pic: URL? { cover?.addSchemeIfNeed() }
            var avatar: URL? { uface?.addSchemeIfNeed() }
            var overlay: DisplayOverlay? {
                var leftItems = [DisplayOverlay.DisplayOverlayItem]()
                leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: cate_name))
                return DisplayOverlay(leftItems: leftItems)
            }

            enum CodingKeys: String, CodingKey {
                case uname, uface, user_cover, cover, roomid, cate_name
                case titleWithHtml = "title"
            }
        }
    }

    let result: Result
}

struct SuggestResult: Decodable, Hashable {
    struct Result: Codable, Hashable {
        let tag: [Tag]

        struct Tag: Codable, Hashable {
            let term: String
        }
    }

    let result: Result
}

struct SearchHotMobileResult: Decodable, Hashable {
    let trackid: String
    let list: [Item]

    struct Item: Codable, Hashable {
        let position: Int
        let keyword: String
        let show_name: String
        let word_type: Int
        let icon: URL?
        let hot_id: Int
    }
}

class SuggestEntry: NSObject, UISearchSuggestion {
    var localizedSuggestion: String? {
        return title
    }

    var localizedDescription: String? {
        return title
    }

    var representedObject: Any?

    var title: String
    var iconImage: UIImage? = nil

    init(title: String, iconImage: UIImage? = nil) {
        self.title = title
        self.iconImage = iconImage
    }
}
