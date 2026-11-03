import SwiftUI
import UIKit

enum FeedUIKey: Hashable {
    case value(AnyDispplayData)
    case historyVideo(aid: Int, cid: Int?)
    case historyEpisode(epid: Int)
}

@MainActor final class FeedGridState: ObservableObject {
    @Published private(set) var items: [AnyDispplayData] = [] {
        didSet { rebuildRanks() }
    }
    @Published var oldRecommendationsStartIndex: Int? {
        didSet { rebuildRanks() }
    }
    @Published var styleOverride: FeedDisplayStyle?
    @Published var showHeader = true
    @Published var headerText = ""
    @Published var header: AnyView?
    @Published var contentInset = UIEdgeInsets(top: 40, left: 0, bottom: 0, right: 0)
    @Published var hasBanner = false
    @Published var overlayMessage: String?
    @Published var scrollRequest = 0
    @Published var focusRequest = 0
    var identityProvider: ((AnyDispplayData) -> FeedUIKey)?
    var lastFocusedKey: FeedUIKey?
    @Published private(set) var backgroundURL: URL?
    private(set) var focusFirstOnScroll = false
    var scrollOffset: CGFloat = 0
    var loadMore: (() -> Void)?
    var finished = false
    var pageSize = 20
    private(set) var isLoading = false
    private var ranks: [AnyDispplayData: Int] = [:]

    var splitIndex: Int? {
        guard let start = oldRecommendationsStartIndex, start > 0, start < items.count else { return nil }
        return start
    }
    var newItems: ArraySlice<AnyDispplayData> { items[..<(splitIndex ?? items.count)] }
    var oldItems: ArraySlice<AnyDispplayData> { items[(splitIndex ?? items.count)...] }

    func rank(for item: AnyDispplayData) -> Int { ranks[item] ?? 0 }

    func uiKey(for item: AnyDispplayData) -> FeedUIKey {
        identityProvider?(item) ?? .value(item)
    }

    var focusTarget: AnyDispplayData? {
        lastFocusedKey.flatMap { key in items.first { uiKey(for: $0) == key } } ?? items.first
    }

    private func uniqueItems(_ data: [any DisplayData], retaining retained: [AnyDispplayData] = []) -> [AnyDispplayData] {
        var seen = Set(retained.map { uiKey(for: $0) })
        return data.map { AnyDispplayData(data: $0) }.filter { seen.insert(uiKey(for: $0)).inserted }
    }

    private func rebuildRanks() {
        let split = splitIndex
        ranks = Dictionary(uniqueKeysWithValues: items.enumerated().map { index, item in
            (item, split.map { index >= $0 ? index - $0 + 1 : index + 1 } ?? index + 1)
        })
        if backgroundURL == nil { backgroundURL = items.first?.data.pic }
    }

    func replace(displayData: [any DisplayData]) {
        items = uniqueItems(displayData)
        finished = false
        resetAfterReplacement()
    }

    func appendData(displayData: [any DisplayData], replacing: Bool = false) {
        isLoading = false
        let additions = uniqueItems(displayData, retaining: replacing ? [] : items)
        if replacing {
            finished = false
            items = additions
            resetAfterReplacement()
        } else if !additions.isEmpty {
            items.append(contentsOf: additions)
        }
        if displayData.count < pageSize - 5 || displayData.isEmpty {
            finished = true
            return
        }
        if items.count < 12 { requestMore(for: items.last) }
    }

    func requestMore(for item: AnyDispplayData?) {
        guard let item, item == items.last, !isLoading, !finished, let loadMore else { return }
        isLoading = true
        loadMore()
    }

    func finishLoading() { isLoading = false }

    private func resetAfterReplacement() {
        let restoreFocus = lastFocusedKey != nil && !hasBanner
        lastFocusedKey = items.first.map { uiKey(for: $0) }
        scrollToTop(focusFirst: restoreFocus)
    }

    func scrollToTop(focusFirst: Bool) {
        focusFirstOnScroll = focusFirst
        scrollRequest += 1
    }
}
