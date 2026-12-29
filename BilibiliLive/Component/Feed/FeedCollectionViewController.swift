//
//  FeedCollectionViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2021/4/5.
//

import SnapKit
import SwiftUI
import TVUIKit
import UIKit

let EVENT_COLLECTION_TO_TOP = NSNotification.Name("EVENT_COLLECTION_TO_TOP")
let EVENT_COLLECTION_TO_SHOW_MENU = NSNotification.Name("EVENT_COLLECTION_TO_SHOW_MENU")

protocol DisplayData: Hashable, AvatarProviding, Sendable {
    var title: String { get }
    var ownerName: String { get }
    var pic: URL? { get }
    var avatar: URL? { get }
    var date: String? { get }
    var overlay: DisplayOverlay? { get }
}

extension DisplayData {
    var avatar: URL? { return nil }
    var date: String? { return nil }
    var overlay: DisplayOverlay? { return nil }
}

struct DisplayOverlay {
    var leftItems: [DisplayOverlayItem]
    var rightItems: [DisplayOverlayItem]
    var badge: DisplayOverlayBadge?

    init(leftItems: [DisplayOverlayItem], rightItems: [DisplayOverlayItem] = [], badge: DisplayOverlayBadge? = nil) {
        self.leftItems = leftItems
        self.rightItems = rightItems
        self.badge = badge
    }

    struct DisplayOverlayItem {
        var icon: String?
        var text: String
    }

    struct DisplayOverlayBadge {
        var color: UIColor?
        var text: String
    }
}

struct AnyDispplayData: Hashable, Sendable {
    let data: any DisplayData

    static func == (lhs: AnyDispplayData, rhs: AnyDispplayData) -> Bool {
        func eq<T: Equatable>(lhs: T, rhs: any Equatable) -> Bool {
            lhs == rhs as? T
        }
        return eq(lhs: lhs.data, rhs: rhs.data)
    }

    func hash(into hasher: inout Hasher) {
        data.hash(into: &hasher)
    }
}

class FeedCollectionViewController: UIViewController {
    private(set) var selectedThumbnailFrame: CGRect?
    private let state = FeedGridState()
    private let viewModel = BannerViewModel()
    private var host: UIHostingController<FeedGridScreen>?
    private var bannerTask: Task<Void, Never>?

    var identityProvider: ((AnyDispplayData) -> FeedUIKey)? {
        get { state.identityProvider }
        set { state.identityProvider = newValue }
    }

    var styleOverride: FeedDisplayStyle? {
        get { state.styleOverride }
        set { state.styleOverride = newValue }
    }
    var showHeader: Bool {
        get { state.showHeader }
        set { state.showHeader = newValue }
    }
    var headerText: String {
        get { state.headerText }
        set { state.headerText = newValue }
    }
    var oldRecommendationsStartIndex: Int? {
        get { state.oldRecommendationsStartIndex }
        set { state.oldRecommendationsStartIndex = newValue }
    }
    var contentInset: UIEdgeInsets {
        get { state.contentInset }
        set { state.contentInset = newValue }
    }
    var loadMore: (() -> Void)? {
        get { state.loadMore }
        set { state.loadMore = newValue }
    }
    var finished: Bool {
        get { state.finished }
        set { state.finished = newValue }
    }
    var pageSize: Int {
        get { state.pageSize }
        set { state.pageSize = newValue }
    }
    var displayDatas: [any DisplayData] {
        get { state.items.map { $0.data } }
        set { state.replace(displayData: newValue) }
    }
    var overlayMessage: String? {
        get { state.overlayMessage }
        set { state.overlayMessage = newValue }
    }
    var didSelect: ((any DisplayData) -> Void)?
    var contextActions: ((any DisplayData) -> [FeedContextAction])? {
        didSet {
            host?.rootView.contextActions = contextActions.map { _ in
                { [weak self] item in self?.contextActions?(item) ?? [] }
            }
        }
    }
    var backMenuAction: (() -> Void)?
    var didUpdateFocus: (() -> Void)?
    var onFocusedData: ((any DisplayData) -> Void)?
    var isShowTopCover: (() -> Bool)?
    var isToToped: ((Bool) -> Void)?
    var didSelectToLastLeft: (() -> Void)?

    deinit { bannerTask?.cancel() }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        host.map { [$0.view] } ?? super.preferredFocusEnvironments
    }

    func show(in vc: UIViewController) {
        vc.addChild(self)
        vc.view.addSubview(view)
        view.makeConstraintsToBindToSuperview()
        didMove(toParent: vc)
    }

    func setHeader<V: View>(_ header: V) { state.header = AnyView(header) }
    func finishLoading() { state.finishLoading() }

    func appendData(displayData: [any DisplayData], replacing: Bool = false) {
        state.appendData(displayData: displayData, replacing: replacing)
    }

    func reloadData() {
        guard state.hasBanner, bannerTask == nil else { return }
        bannerTask = Task { [weak self] in
            guard let self else { return }
            defer { bannerTask = nil }
            do { try await viewModel.loadFavList() }
            catch { if !Task.isCancelled { Logger.warn(error) } }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        state.hasBanner = isShowTopCover?() ?? false
        viewModel.focusedBannerButton = { [weak self] in self?.isToToped?(true) }
        viewModel.overMoveLeft = { [weak self] in self?.didSelectToLastLeft?() }
        viewModel.playAction = { [weak self] data in
            let player = VideoPlayerViewController(playInfo: PlayInfo(aid: data.id, cid: data.cid, epid: 0, coverURL: data.pic))
            self?.present(player, animated: true)
        }
        viewModel.detailAction = { [weak self] data in
            guard let self else { return }
            VideoDetailViewController.create(aid: data.id, cid: data.cid, coverURL: data.pic).present(from: self)
        }
        let host = UIHostingController(rootView: FeedGridScreen(
            state: state, banner: viewModel,
            onSelect: { [weak self] item, frame in
                self?.selectedThumbnailFrame = frame
                self?.didSelect?(item)
            },
            contextActions: contextActions.map { _ in
                { [weak self] item in self?.contextActions?(item) ?? [] }
            },
            onFocus: { [weak self] key in
                guard key != nil else { return }
                self?.didUpdateFocus?()
                if let self, let item = self.state.focusTarget { self.onFocusedData?(item.data) }
                self?.isToToped?(false)
            },
            onLeftEdge: { [weak self] in
                guard let self else { return }
                if let didSelectToLastLeft { didSelectToLastLeft() }
                else { NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil) }
            }, onTopEdge: { [weak self] in
                var container = self?.parent
                while let current = container {
                    if let segment = current as? SegmentViewController {
                        segment.focusTopTabs()
                        return
                    }
                    container = current.parent
                }
            }
        ))
        self.host = host
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.view.makeConstraintsToBindToSuperview()
        host.view.backgroundColor = .clear
        host.didMove(toParent: self)
        NotificationCenter.default.addObserver(self, selector: #selector(handleMenuPress),
                                               name: EVENT_COLLECTION_TO_TOP, object: nil)
    }

    @objc func handleMenuPress() {
        guard isViewLoaded, view.window != nil else { return }
        if state.scrollOffset > 100 {
            scrollPositionToTop()
        } else if state.hasBanner {
            resetTopView()
        } else {
            NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil)
        }
    }

    func scrollPositionToTop() { state.scrollToTop(focusFirst: true) }
    @discardableResult
    func returnToContentTopIfNeeded() -> Bool {
        guard state.scrollOffset > 100 else { return false }
        if state.hasBanner { resetTopView() }
        else { scrollPositionToTop() }
        return true
    }
    func focusCurrentItem(key: FeedUIKey? = nil) {
        state.lastFocusedKey = key ?? state.lastFocusedKey
        state.focusRequest += 1
    }
    func resetScrollPosition() { state.scrollToTop(focusFirst: false) }

    func resetTopView() {
        state.scrollToTop(focusFirst: false)
        viewModel.offsetY = 0
        viewModel.resetFouce += 1
        isToToped?(true)
    }
}

struct FeedGridScreen: View {
    @ObservedObject var state: FeedGridState
    @ObservedObject var banner: BannerViewModel
    let onSelect: (any DisplayData, CGRect?) -> Void
    var contextActions: ((any DisplayData) -> [FeedContextAction])?
    let onFocus: (FeedUIKey?) -> Void
    let onLeftEdge: () -> Void
    let onTopEdge: () -> Void
    @FocusState private var focused: FeedUIKey?
    @State private var cardFrames: [FeedUIKey: CGRect] = [:]

    var body: some View {
        GeometryReader { geometry in
            let style = state.styleOverride ?? Settings.displayStyle
            let leadingInset = max(60, state.contentInset.left)
            let trailingInset = max(60, state.contentInset.right)
            let topInset = state.hasBanner ? state.contentInset.top : max(96, state.contentInset.top)
            let bottomInset = max(60, state.contentInset.bottom)
            let width = max(1, (geometry.size.width - leadingInset - trailingInset) / CGFloat(style.feedColCount) - style.hSpacing * 2)
            ZStack {
                FeedGridBackground(url: state.backgroundURL)
                    .ignoresSafeArea().allowsHitTesting(false)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 0).id("feed.top")
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if state.hasBanner {
                                BannerView(viewModel: banner).frame(height: 1080)
                            }
                            if state.showHeader {
                                if let header = state.header {
                                    header.padding(.horizontal, style.hSpacing).padding(.vertical, 8)
                                } else if !state.headerText.isEmpty {
                                    Text(state.headerText).font(.system(size: 30, weight: .semibold))
                                        .padding(.horizontal, style.hSpacing).padding(.bottom, 12)
                                }
                            }
                            grid(state.newItems, width: width, style: style)
                            if !state.oldItems.isEmpty {
                                HStack(spacing: 20) {
                                    Rectangle().frame(height: 1)
                                    Text("以下是旧推荐").font(.system(size: 26))
                                    Rectangle().frame(height: 1)
                                }
                                .foregroundStyle(.white.opacity(0.6)).padding(.horizontal, style.hSpacing)
                                .frame(height: 64)
                                grid(state.oldItems, width: width, style: style)
                            }
                        }
                        .padding(.leading, leadingInset)
                        .padding(.trailing, trailingInset)
                        .padding(.top, topInset)
                        .padding(.bottom, bottomInset + style.vSpacing)
                        }
                    }
                    .accessibilityIdentifier("feed.grid")
                    .scrollViewportFade()
                    .accessibilityValue(String(state.items.count))
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        max(0, geometry.contentOffset.y + geometry.contentInsets.top)
                    } action: { _, value in
                        state.scrollOffset = value
                    }
                    .onChange(of: state.scrollRequest) { _, _ in
                        let request = state.scrollRequest
                        Task { @MainActor in
                            // Wait for replacement cells to enter the layout before restoring focus.
                            await Task.yield()
                            guard request == state.scrollRequest else { return }
                            focused = nil
                            proxy.scrollTo("feed.top", anchor: .top)
                            if state.focusFirstOnScroll { focused = state.items.first.map { state.uiKey(for: $0) } }
                        }
                    }
                    .onChange(of: state.focusRequest) { _, _ in
                        let target = state.focusTarget
                        if let target {
                            proxy.scrollTo(state.uiKey(for: target), anchor: .center)
                            focused = state.uiKey(for: target)
                        }
                    }
                }
            }
            .onChange(of: focused) { _, item in
                if let item {
                    state.lastFocusedKey = item
                }
                onFocus(item)
            }
            .onChange(of: state.items.map { state.uiKey(for: $0) }) { _, keys in
                let validKeys = Set(keys)
                cardFrames = cardFrames.filter { validKeys.contains($0.key) }
            }
            .overlay {
                if let message = state.overlayMessage {
                    Text(message).font(.system(size: 28, weight: .medium))
                        .multilineTextAlignment(.center).padding(40).allowsHitTesting(false)
                }
            }
        }
    }

    private func grid(_ items: ArraySlice<AnyDispplayData>, width: CGFloat, style: FeedDisplayStyle) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: style.hSpacing * 2), count: style.feedColCount), spacing: style.vSpacing * 2) {
            ForEach(items.map { FeedUIEntry(uiKey: state.uiKey(for: $0), value: $0) }, id: \.uiKey) { entry in
                let item = entry.value
                let rank = state.rank(for: item)
                let localIndex = rank - (items.first.map { state.rank(for: $0) } ?? rank)
                Button { onSelect(item.data, cardFrames[entry.uiKey]) } label: {
                    FeedCardView(data: item.data, width: width, focused: focused == entry.uiKey, rank: rank, style: style)
                }
                    .buttonStyle(FeedCardButtonStyle())
                    .focusEffectDisabled()
                    .feedContextMenu { contextActions?(item.data) ?? [] }
                    .onGeometryChange(for: CGRect.self) { geometry in
                        let frame = geometry.frame(in: .global)
                        return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.width * 9 / 16)
                    } action: { cardFrames[entry.uiKey] = $0 }
                    .id(entry.uiKey)
                    .focused($focused, equals: entry.uiKey)
                    .accessibilityIdentifier(accessibilityIdentifier(for: entry.uiKey, rank: rank))
                    .accessibilityLabel(item.data.title)
                    .onMoveCommand { direction in
                        if direction == .left, localIndex % style.feedColCount == 0 { onLeftEdge() }
                        if direction == .up, localIndex < style.feedColCount,
                           items.first == state.items.first,
                           !(state.showHeader && (state.header != nil || !state.headerText.isEmpty)),
                           !state.hasBanner { onTopEdge() }
                    }
                    .onAppear { state.requestMore(for: item) }
                    .onDisappear { cardFrames.removeValue(forKey: entry.uiKey) }
            }
        }
        .padding(.horizontal, style.hSpacing)
        .padding(.vertical, style.vSpacing)
    }

    private func accessibilityIdentifier(for key: FeedUIKey, rank: Int) -> String {
        switch key {
        case .value: return "feed.item.\(rank)"
        case let .historyVideo(aid, cid): return "feed.history.video.\(aid).cid.\(cid.map(String.init) ?? "none")"
        case let .historyEpisode(epid): return "feed.history.episode.\(epid)"
        }
    }
}

private struct FeedUIEntry {
    let uiKey: FeedUIKey
    let value: AnyDispplayData
}

private struct FeedGridBackground: View {
    let url: URL?

    var body: some View {
        GeometryReader { geometry in
            CachedRemoteImage(url: url, downsampleSize: CGSize(width: 640, height: 360),
                              contentMode: .scaleAspectFill)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .overlay { Rectangle().fill(.thickMaterial) }
                .clipped()
        }
        .allowsHitTesting(false)
    }
}

extension FeedDisplayStyle {
    var feedColCount: Int {
        switch self {
        case .big: return bigItmeCount
        case .normal: return normalItmeCount
        case .large, .sideBar: return largeItmeCount
        }
    }
}
