//
//  FollowUpsViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/12/6.
//

import Kingfisher
import SnapKit
import SwiftUI
import UIKit

class FollowUpsViewController: UIViewController {
    private let state = FollowingUsersState()
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: FollowingUsersScreen(state: state, onMenu: { [weak self] in
            guard let self, self.view.window != nil, self.presentedViewController == nil else { return }
            NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil)
        }) { [weak self] mid in
            let space = UpSpaceViewController()
            space.mid = mid
            self?.present(space, animated: true)
        })
        addChild(host)
        view.addSubview(host.view)
        host.view.makeConstraintsToBindToSuperview()
        host.view.backgroundColor = .clear
        host.didMove(toParent: self)
        NotificationCenter.default.addObserver(self, selector: #selector(didBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        state.reloadIfNeeded()
    }

    @objc private func didBecomeActive() {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        state.reloadIfNeeded()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent { state.stop() }
    }
}

@MainActor final class FollowingUsersState: ObservableObject {
    @Published private(set) var users: [WebRequest.FollowingUser] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    private var page = 0
    private var finished = false
    private var lastReloadDate: Date?
    private var failedRefresh = false
    private var generation = 0
    private var task: Task<Void, Never>?

    deinit { task?.cancel() }

    func reloadIfNeeded(now: Date = Date()) {
        if let lastReloadDate, now.timeIntervalSince(lastReloadDate) <= FeedRefreshPolicy.defaultInterval { return }
        loadMore(refreshing: true)
    }

    func retry() { loadMore(refreshing: failedRefresh) }

    func loadMore(refreshing: Bool = false) {
        guard !loading, refreshing || !finished else { return }
        loading = true
        failed = false
        let current = generation
        let nextPage = refreshing ? 1 : page + 1
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let records = try await WebRequest.requestFollowing(page: nextPage)
                guard !Task.isCancelled, current == generation else { return }
                var seen: Set<Int> = refreshing ? [] : Set(users.map(\.mid))
                let newUsers = records.filter { seen.insert($0.mid).inserted }
                users = refreshing ? newUsers : users + newUsers
                page = nextPage
                if nextPage == 1 { lastReloadDate = Date() }
                finished = records.count < 40
            } catch {
                guard !Task.isCancelled, current == generation else { return }
                failed = true
                failedRefresh = refreshing
            }
            guard current == generation else { return }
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

struct FollowingUsersScreen: View {
    @ObservedObject var state: FollowingUsersState
    let onMenu: () -> Void
    let onSelect: (Int) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 40), count: 3), spacing: 40) {
                ForEach(state.users, id: \.mid) { user in
                    Button { onSelect(user.mid) } label: { Text(user.uname) }
                        .buttonStyle(FollowingUserStyle(user: user))
                        .accessibilityIdentifier("following.user.\(user.mid)")
                        .onMoveCommand { direction in
                            if direction == .left, let index = state.users.firstIndex(where: { $0.mid == user.mid }), index % 3 == 0 {
                                onMenu()
                            }
                        }
                        .onAppear {
                            if user.mid == state.users.last?.mid && !state.failed { state.loadMore() }
                        }
                }
            }
            .padding(.horizontal, 40)
            .padding(.top, SegmentViewController.contentTopInset + 30)
            .padding(.bottom, 40)
            if state.loading { ProgressView() }
            if state.failed { Button("重新加载关注列表", action: state.retry) }
        }
        .scrollViewportFade()
        .task { state.reloadIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: EVENT_COLLECTION_TO_TOP)) { _ in onMenu() }
    }
}

private struct FollowingUserStyle: ButtonStyle {
    let user: WebRequest.FollowingUser
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 20) {
            CachedRemoteImage(url: user.face, downsampleSize: CGSize(width: 80, height: 80), contentMode: .scaleAspectFill)
                .frame(width: 80, height: 80).clipShape(Circle())
            VStack(alignment: .leading, spacing: 20) {
                FocusedMarquee(text: user.uname, focused: focused)
                    .frame(height: 36)
                Text(user.sign).font(.system(size: 20)).lineLimit(1)
                    .foregroundStyle(.white.opacity(0.75))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(30)
        .frame(height: 140)
        .background {
            let shape = RoundedRectangle(cornerRadius: normailSornerRadius, style: .continuous)
            if #available(tvOS 26.0, *) { Color.clear.glassEffect(.clear, in: shape) }
            else { shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark) }
        }
        .background(.white.opacity(focused ? 0.18 : 0.06), in: RoundedRectangle(cornerRadius: normailSornerRadius))
        .scaleEffect(focused ? standardFocusScale : 1)
        .shadow(color: .black.opacity(focused ? 0.2 : 0), radius: 9, y: 4)
    }
}



extension WebRequest {
    static func requestFollowing(page: Int) async throws -> [FollowingUser] {
        guard let mid = ApiRequest.getToken()?.mid else { return [] }
        struct Resp: Codable {
            let list: [FollowingUser]
        }

        let list: Resp = try await request(url: "https://api.bilibili.com/x/relation/followings",
                                           parameters: ["vmid": mid, "order_type": "attention", "pn": page])
        return list.list
    }

    struct FollowingUser: Codable {
        let mid: Int
        let uname: String
        let face: URL
        let sign: String
    }
}
