import SwiftUI
import UIKit

final class VideoEpisodeInfoViewController: UIViewController {
    var onSelect: ((Int) -> Void)?
    var onSelectSeason: ((Int) -> Void)?
    private let state: EpisodeSelectionState
    private let seasonState = SeasonSelectionState()
    private let cardWidth: CGFloat
    private let cardHeight: CGFloat

    init(episodes: [PlayInfo], currentKey: String, title: String = "视频选集",
         cardWidth: CGFloat = DiscoveryCardStyle.playerWidth, cardHeight: CGFloat = DiscoveryCardStyle.playerHeight) {
        state = EpisodeSelectionState(episodes: episodes, currentKey: currentKey)
        self.cardWidth = cardWidth
        self.cardHeight = cardHeight
        super.init(nibName: nil, bundle: nil)
        self.title = title
        preferredContentSize = CGSize(width: 0, height: 280)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: EpisodeSelectionPanel(
            state: state, seasons: seasonState, cardWidth: cardWidth, cardHeight: cardHeight,
            onSelect: { [weak self] in self?.onSelect?($0) },
            onSelectSeason: { [weak self] in self?.onSelectSeason?($0) }
        ))
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.view.makeConstraintsToBindToSuperview()
        host.view.backgroundColor = .clear
        host.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        state.scrollRequest += 1
    }

    func updateSeasons(_ seasons: [BangumiInfo.Season], selected: Int) {
        seasonState.update(seasons, selected: selected)
    }
}

@MainActor final class EpisodeSelectionState: ObservableObject {
    let episodes: [PlayInfo]
    let currentIndex: Int?
    @Published var scrollRequest = 0

    init(episodes: [PlayInfo], currentKey: String) {
        self.episodes = episodes
        currentIndex = episodes.firstIndex { $0.sequenceKey == currentKey }
    }

    func selection(at index: Int) -> PlayInfo? {
        guard episodes.indices.contains(index) else { return nil }
        if let currentIndex, episodes[index].sequenceKey == episodes[currentIndex].sequenceKey { return nil }
        return episodes[index]
    }
}

struct EpisodeSelectionPanel: View {
    @ObservedObject var state: EpisodeSelectionState
    @ObservedObject var seasons: SeasonSelectionState
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let onSelect: (Int) -> Void
    let onSelectSeason: (Int) -> Void
    @FocusState private var focused: Int?
    @State private var lastFocused: Int?

    var body: some View {
        GeometryReader { geometry in
        let availableHeight = max(0, geometry.size.height - (seasons.choices.count > 1 ? 80 : 0) - 24)
        let thumbnailWidth = min(cardWidth, max(0, availableHeight - DiscoveryCardStyle.thumbnailTitleSize - 16) * 16 / 9)
        VStack(spacing: 0) {
            if seasons.choices.count > 1 {
                SeasonSelectionView(state: seasons, onSelect: onSelectSeason)
                    .padding(.leading, 32).frame(height: 80)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 28) {
                        ForEach(state.episodes.indices, id: \.self) { index in
                            let info = state.episodes[index]
                            Button {
                                if state.selection(at: index) != nil { onSelect(index) }
                            } label: { Text(info.title ?? "第\(index + 1)集") }
                            .buttonStyle(DiscoveryCardStyle(
                                data: DiscoveryDisplayData(
                                    title: info.title ?? "第\(index + 1)集", ownerName: "", pic: info.coverURL),
                                width: thumbnailWidth, height: min(cardHeight, availableHeight), singleLine: true
                            ))
                            .id(index)
                            .focused($focused, equals: index)
                            .accessibilityIdentifier("player.episode.\(index)")
                            .accessibilityLabel(info.title ?? "第\(index + 1)集")
                            .accessibilityAddTraits(index == state.currentIndex ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 32).padding(.vertical, 12)
                }
                .onChange(of: focused) { previous, index in
                    guard let index else { return }
                    if previous == nil, let preferred = lastFocused ?? state.currentIndex, preferred != index {
                        focused = preferred
                    } else {
                        lastFocused = index
                    }
                }
                .onChange(of: state.scrollRequest) { _, _ in
                    if let index = state.currentIndex { proxy.scrollTo(index, anchor: .center) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
