import SwiftUI

@MainActor final class DetailRelatedState: ObservableObject {
    @Published private(set) var entries: [PlayInfo] = []
    private(set) var currentIndex: Int?
    @Published private(set) var version = 0
    @Published private(set) var scrollRequest = 0
    @Published private(set) var focusRequest = 0

    func requestFocus() { focusRequest += 1 }
    private(set) var scrollIndex: Int?

    var episodeRanges: [Range<Int>] {
        guard entries.count >= 20 else { return [] }
        return stride(from: 0, to: entries.count, by: 20).map { $0..<min($0 + 20, entries.count) }
    }

    func scroll(to index: Int) {
        guard entries.indices.contains(index) else { return }
        scrollIndex = index
        scrollRequest += 1
    }

    func update(_ entries: [PlayInfo], currentAid: Int, currentKey: String? = nil) {
        currentIndex = entries.firstIndex {
            if let currentKey { return $0.sequenceKey == currentKey }
            return $0.aid == currentAid
        }
        self.entries = entries
        scrollIndex = currentIndex
        version += 1
    }

    func selection(at index: Int) -> PlayInfo? {
        guard entries.indices.contains(index) else { return nil }
        return entries[index]
    }
}

struct DetailRelatedVideos: View {
    @ObservedObject var state: DetailRelatedState
    let identifier: String
    let onFocus: () -> Void
    let onSelect: (PlayInfo) -> Void
    var cardWidth: CGFloat?
    var topPadding: CGFloat = 40
    var onSelectIndex: ((Int) -> Void)?
    var onUp: (() -> Void)?
    @FocusState private var focused: Int?
    @State private var lastFocused: Int?

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 40) {
                        ForEach(state.entries.indices, id: \.self) { index in
                            let info = state.entries[index]
                            Button {
                                if let selected = state.selection(at: index) {
                                    if let onSelectIndex { onSelectIndex(index) }
                                    else { onSelect(selected) }
                                }
                            } label: { Text(info.title ?? "") }
                            .buttonStyle(DiscoveryCardStyle(
                                data: DiscoveryDisplayData(
                                    title: info.title ?? "", ownerName: "", pic: info.coverURL),
                                width: cardWidth ?? geometry.size.width * 0.225, height: 300,
                                singleLine: true
                            ))
                            .focused($focused, equals: index)
                            .onMoveCommand { direction in
                                if direction == .up { onUp?() }
                            }
                            .id(index)
                            .accessibilityIdentifier("detail.\(identifier).\(info.aid).\(info.cid ?? 0)")
                            .accessibilityLabel(info.title ?? "")
                            .accessibilityValue("\(index)")
                            .accessibilityAddTraits(index == state.currentIndex ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 88)
                    .padding(.top, topPadding)
                }
                .onChange(of: focused) { _, index in
                    if let index { lastFocused = index; onFocus() }
                }
                .onChange(of: state.focusRequest) { _, _ in
                    focused = lastFocused ?? state.currentIndex ?? (state.entries.isEmpty ? nil : 0)
                }
                .onChange(of: state.version) { _, _ in
                    focused = nil
                    lastFocused = nil
                    if let index = state.currentIndex { proxy.scrollTo(index, anchor: .leading) }
                    else if !state.entries.isEmpty { proxy.scrollTo(0, anchor: .leading) }
                }
                .onChange(of: state.scrollRequest) { _, _ in
                    if let index = state.scrollIndex { proxy.scrollTo(index, anchor: .leading) }
                }
            }
        }
    }
}

struct DetailEpisodeView: View {
    @ObservedObject var state: DetailRelatedState
    let onFocus: () -> Void
    let onSelect: (Int) -> Void
    var onUp: (() -> Void)?

    var body: some View {
        VStack(spacing: 30) {
            if !state.episodeRanges.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 40) {
                        ForEach(state.episodeRanges, id: \.lowerBound) { range in
                            Button("\(range.lowerBound + 1) - \(range.upperBound)") {
                                state.scroll(to: range.lowerBound)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .accessibilityIdentifier("detail.range.\(range.lowerBound)")
                        }
                    }
                    .padding(.horizontal, 88).padding(.vertical, 12)
                }
                .frame(height: 90)
            }
            DetailRelatedVideos(state: state, identifier: "episode", onFocus: onFocus,
                                onSelect: { _ in }, cardWidth: 400, topPadding: 12, onSelectIndex: onSelect,
                                onUp: state.episodeRanges.isEmpty ? onUp : nil)
        }
    }
}
