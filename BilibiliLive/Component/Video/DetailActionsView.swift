import SwiftUI

@MainActor final class DetailActionsState: ObservableObject {
    @Published var playTitle = "播放"
    @Published var liked = false
    @Published var favorited = false
    @Published var disliked = false
    @Published var sentCoins = 0
    @Published var likeCount = 0
    @Published var coinCount = 0
    @Published var favoriteCount = 0
    @Published var showsFavorite = true
    @Published var focusRequest = 0
    @Published private(set) var likeInFlight = false
    @Published var errorMessage: String?
    private var pending = Set<String>()
    private var committed = Set<String>()
    private var revision = 0

    func begin(_ action: String) -> Int? {
        guard pending.insert(action).inserted else { return nil }
        return revision
    }

    func finish(_ action: String, revision: Int, success: Bool) -> Bool {
        guard revision == self.revision else { return false }
        pending.remove(action)
        if success { committed.insert(action) }
        return true
    }

    func acceptsRemote(_ action: String) -> Bool {
        !pending.contains(action) && !committed.contains(action)
    }

    struct LikeChange {
        let revision: Int
        let liked: Bool
        let count: Int
        let coins: Int
    }

    var contentWidth: CGFloat { showsFavorite ? 834 : 718 }

    func reset(likes: Int, coins: Int, favorites: Int, showsFavorite: Bool, playTitle: String) {
        revision += 1
        pending.removeAll()
        committed.removeAll()
        errorMessage = nil
        likeInFlight = false
        liked = false
        favorited = false
        disliked = false
        sentCoins = 0
        likeCount = likes
        coinCount = coins
        favoriteCount = favorites
        self.showsFavorite = showsFavorite
        self.playTitle = playTitle
    }

    func beginLike() -> LikeChange? {
        guard !likeInFlight else { return nil }
        let change = LikeChange(revision: revision, liked: liked, count: likeCount, coins: coinCount)
        likeInFlight = true
        likeCount = max(0, likeCount + (liked ? -1 : 1))
        liked.toggle()
        return change
    }

    func finishLike(_ change: LikeChange, success: Bool) {
        guard change.revision == revision else { return }
        likeInFlight = false
        if success {
            committed.insert("like")
        } else {
            let coinAlsoLiked = coinCount > change.coins
            liked = change.liked || coinAlsoLiked
            likeCount = change.count + (!change.liked && coinAlsoLiked ? 1 : 0)
        }
    }

    @discardableResult func recordCoins(_ count: Int) -> Bool {
        guard (1...2).contains(count), sentCoins + count <= 2 else { return false }
        coinCount += count
        sentCoins += count
        if !liked {
            likeCount += 1
            liked = true
        }
        return true
    }
}

struct DetailActionsView: View {
    enum Action: String, Hashable { case play, like, coin, favorite, dislike }
    @ObservedObject var state: DetailActionsState
    let onSelect: (Action) -> Void
    let onFocus: () -> Void
    let focusScope: Namespace.ID
    @FocusState private var focused: Action?
    @State private var lastFocused: Action = .play

    var body: some View {
        HStack(spacing: 16) {
            action(.play, icon: "play", isOn: false, title: state.playTitle, width: 370)
            action(.like, icon: "hand.thumbsup.circle", isOn: state.liked, title: state.likeCount.numberString())
            action(.coin, icon: "dollarsign.circle", isOn: state.sentCoins > 0, title: state.coinCount.numberString())
            if state.showsFavorite {
                action(.favorite, icon: "star.circle", isOn: state.favorited, title: state.favoriteCount.numberString())
            }
            action(.dislike, icon: "hand.thumbsdown.circle", isOn: state.disliked, title: "不喜欢")
        }
        .frame(width: state.contentWidth, height: 100)
        .defaultFocus($focused, .play)
        .onAppear { if focused == nil { focused = .play } }
        .onChange(of: focused) { _, value in
            if let value { lastFocused = value; onFocus() }
        }
        .onChange(of: state.focusRequest) { _, _ in focused = lastFocused }
        .alert("操作失败", isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { state.errorMessage = nil } })) {
            Button("好", role: .cancel) { state.errorMessage = nil }
        } message: { Text(state.errorMessage ?? "") }
    }

    private func action(_ kind: Action, icon: String, isOn: Bool, title: String, width: CGFloat = 100) -> some View {
        let isFocused = focused == kind
        return Button { onSelect(kind) } label: {
            VStack(spacing: 4) {
                Image(systemName: isOn ? icon + ".fill" : icon)
                    .font(.system(size: 34))
                    .foregroundStyle(isOn || isFocused ? .black : .white)
                    .frame(width: width, height: 68)
                    .background {
                        ZStack {
                            if #available(tvOS 26.0, *) {
                                Color.clear.glassEffect(.clear, in: Capsule())
                            } else {
                                Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                            }
                            Capsule().fill(isOn ? Color(red: 0.96, green: 0.79, blue: 0.35) : .white.opacity(isFocused ? 1 : 0))
                        }
                    }
                    .scaleEffect(isFocused ? standardFocusScale : 1)
                    .shadow(color: .black.opacity(isFocused ? 0.2 : 0), radius: 8, y: 4)
                Text(title).font(.system(size: 20)).foregroundStyle(.white).lineLimit(1)
            }
            .frame(width: width, height: 100)
        }
        .buttonStyle(DetailActionButtonStyle())
        .focusEffectDisabled()
        .focused($focused, equals: kind)
        .prefersDefaultFocus(kind == .play, in: focusScope)
        .accessibilityIdentifier("detail.action." + kind.rawValue)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "已选中" : "未选中")
        .animation(.easeOut(duration: 0.18), value: isFocused)
    }
}

private struct DetailActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
