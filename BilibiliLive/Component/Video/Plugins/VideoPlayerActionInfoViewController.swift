//
//  VideoPlayerActionInfoViewController.swift
//  BilibiliLive
//
//  Created by OpenAI on 2026/4/5.
//

import AVKit
import SwiftUI
import UIKit

struct ActionCardModel: Hashable {
    let title: String
    let valueText: String
    let imageName: String
    let selectedImageName: String
    let isOn: Bool
}

private struct VideoPlayerActionCard: View {
    let model: ActionCardModel
    let focused: Bool

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: moreLittleSornerRadius, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: model.isOn ? model.selectedImageName : model.imageName)
                .font(.system(size: 40, weight: .semibold))
                .frame(width: 54, height: 54)
            Text(model.title)
                .font(.system(size: 30, weight: .semibold))
                .lineLimit(2)
                .padding(.top, 18)
            Text(model.valueText)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .padding(.top, 10)
            Spacer(minLength: 24)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.top, 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if #available(tvOS 26.0, *) {
                Color.clear.glassEffect(.clear, in: shape)
            } else {
                shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
            }
        }
        .overlay(shape.fill(.white.opacity(focused ? 0.18 : 0)))
    }
}

final class VideoPlayerActionInfoViewController: UIViewController {
    enum ActionKind: Hashable {
        case follow
        case like
        case favorite

        var title: String {
            switch self {
            case .follow:
                return "关注博主"
            case .like:
                return "点赞视频"
            case .favorite:
                return "收藏视频"
            }
        }

        var imageName: String {
            switch self {
            case .follow:
                return "heart"
            case .like:
                return "hand.thumbsup"
            case .favorite:
                return "star"
            }
        }

        var selectedImageName: String {
            switch self {
            case .follow:
                return "heart.fill"
            case .like:
                return "hand.thumbsup.fill"
            case .favorite:
                return "star.fill"
            }
        }
    }

    fileprivate struct Entry: Hashable {
        let kind: ActionKind
        var isOn: Bool
        var valueText: String
        var countValue: Int?
    }

    private let aid: Int
    private let ownerMid: Int
    private let state: ActionPanelState
    private var entries: [Entry] {
        get { state.entries }
        set { state.entries = newValue }
    }
    private var inFlightKinds = Set<ActionKind>()
    private var locallyMutatedKinds = Set<ActionKind>()

    init(detail: VideoDetail?) {
        aid = detail?.View.aid ?? 0
        ownerMid = detail?.View.owner.mid ?? 0
        let followerText = "\((detail?.Card.follower ?? 0).numberString())粉丝"
        let likeCount = detail?.View.stat.like ?? 0
        let favoriteCount = detail?.View.stat.favorite ?? 0
        state = ActionPanelState(entries: [
            Entry(kind: .follow, isOn: detail?.Card.following ?? false, valueText: followerText, countValue: nil),
            Entry(kind: .like, isOn: false, valueText: likeCount.numberString(), countValue: likeCount),
            Entry(kind: .favorite, isOn: false, valueText: favoriteCount.numberString(), countValue: favoriteCount),
        ])
        super.init(nibName: nil, bundle: nil)
        title = "互动"
        preferredContentSize = CGSize(width: 0, height: 280)
        loadRemoteStatesIfNeeded()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ActionPanel(state: state) { [weak self] kind in
            switch kind {
            case .follow: self?.handleFollow()
            case .like: self?.handleLike()
            case .favorite: self?.handleFavorite()
            }
        })
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.view.makeConstraintsToBindToSuperview()
        host.view.backgroundColor = .clear
        host.didMove(toParent: self)
    }

    private func loadRemoteStatesIfNeeded() {
        guard aid > 0 else { return }
        WebRequest.requestLikeStatus(aid: aid) { [weak self] isLiked in
            Task { @MainActor in
                self?.applyRemoteState(for: .like, isOn: isLiked)
            }
        }
        WebRequest.requestFavoriteStatus(aid: aid) { [weak self] isFavorited in
            Task { @MainActor in
                self?.applyRemoteState(for: .favorite, isOn: isFavorited)
            }
        }
    }

    private func applyRemoteState(for kind: ActionKind, isOn: Bool) {
        guard !inFlightKinds.contains(kind),
              !locallyMutatedKinds.contains(kind)
        else {
            return
        }
        updateState(for: kind, isOn: isOn)
    }

    private func updateState(for kind: ActionKind, isOn: Bool) {
        guard let index = entries.firstIndex(where: { $0.kind == kind }) else { return }
        entries[index].isOn = isOn
    }

    private func updateCount(for kind: ActionKind, delta: Int) {
        guard let index = entries.firstIndex(where: { $0.kind == kind }) else { return }
        let currentCount = entries[index].countValue ?? 0
        let nextCount = max(0, currentCount + delta)
        entries[index].countValue = nextCount
        entries[index].valueText = nextCount.numberString()
    }

    private func handleFollow() {
        guard ownerMid > 0,
              !inFlightKinds.contains(.follow),
              let index = entries.firstIndex(where: { $0.kind == .follow })
        else { return }

        let followed = !entries[index].isOn
        inFlightKinds.insert(.follow)
        WebRequest.follow(mid: ownerMid, follow: followed) { [weak self] result in
            guard let self else { return }
            self.inFlightKinds.remove(.follow)
            switch result {
            case .success: self.updateState(for: .follow, isOn: followed)
            case let .failure(error): self.state.errorMessage = error.localizedDescription
            }
        }
    }

    private func handleLike() {
        guard aid > 0,
              !inFlightKinds.contains(.like),
              let index = entries.firstIndex(where: { $0.kind == .like })
        else { return }

        inFlightKinds.insert(.like)
        locallyMutatedKinds.insert(.like)
        let previous = entries[index]
        entries[index].isOn.toggle()
        updateCount(for: .like, delta: entries[index].isOn ? 1 : -1)

        let nextState = entries[index].isOn
        Task { [weak self] in
            guard let self else { return }
            let success = await WebRequest.requestLike(aid: self.aid, like: nextState)
            await MainActor.run {
                self.inFlightKinds.remove(.like)
                guard !success else { return }
                if let rollbackIndex = self.entries.firstIndex(where: { $0.kind == .like }) {
                    self.entries[rollbackIndex] = previous
                }
            }
        }
    }

    private func handleFavorite() {
        guard aid > 0, !inFlightKinds.contains(.favorite) else { return }
        inFlightKinds.insert(.favorite)

        Task { [weak self] in
            guard let self else { return }
            let favList: [FavListData]
            do { favList = try await WebRequest.requestFavVideosList() } catch {
                self.inFlightKinds.remove(.favorite)
                self.state.errorMessage = error.localizedDescription
                return
            }

            await MainActor.run {
                if let index = self.entries.firstIndex(where: { $0.kind == .favorite }),
                   self.entries[index].isOn
                {
                    WebRequest.removeFavorite(aid: self.aid, mid: favList.map(\.id)) { [weak self] result in
                        guard let self else { return }
                        self.inFlightKinds.remove(.favorite)
                        switch result {
                        case .success:
                            self.locallyMutatedKinds.insert(.favorite)
                            self.updateState(for: .favorite, isOn: false)
                            self.updateCount(for: .favorite, delta: -1)
                        case let .failure(error): self.state.errorMessage = error.localizedDescription
                        }
                    }
                    return
                }

                self.presentFavoritePicker(favList: favList)
            }
        }
    }

    private func presentFavoritePicker(favList: [FavListData]) {
        guard let presenter = activePresenterForFavoritePicker() else {
            inFlightKinds.remove(.favorite)
            return
        }

        let aid = aid
        let state = ActionSelectionState(title: "收藏", options: favList.map { $0.title })
        let picker = ActionSelectionViewController(state: state, onSelect: { [weak self] selected in
            guard let self else { return }
            guard self.aid == aid, favList.indices.contains(selected) else { return }
            WebRequest.requestFavorite(aid: aid, mid: favList[selected].id) { [weak self] result in
                guard let self else { return }
                self.inFlightKinds.remove(.favorite)
                switch result {
                case .success:
                    self.locallyMutatedKinds.insert(.favorite)
                    self.updateState(for: .favorite, isOn: true)
                    self.updateCount(for: .favorite, delta: 1)
                case let .failure(error): self.state.errorMessage = error.localizedDescription
                }
            }
        }, onCancel: { [weak self] in
            self?.inFlightKinds.remove(.favorite)
        })

        presenter.present(picker, animated: true)
    }

    private func activePresenterForFavoritePicker() -> UIViewController? {
        guard isViewLoaded, view.window != nil else { return nil }
        var presenter: UIViewController = self
        while let parent = presenter.parent, parent.viewIfLoaded?.window != nil {
            presenter = parent
        }
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        return presenter
    }
}

@MainActor private final class ActionPanelState: ObservableObject {
    @Published var errorMessage: String?
    @Published var entries: [VideoPlayerActionInfoViewController.Entry]
    init(entries: [VideoPlayerActionInfoViewController.Entry]) { self.entries = entries }
}

private struct ActionPanel: View {
    @ObservedObject var state: ActionPanelState
    let onAction: (VideoPlayerActionInfoViewController.ActionKind) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 24) {
                ForEach(state.entries, id: \.kind) { entry in
                    Button { onAction(entry.kind) } label: { Text(entry.kind.title) }
                        .buttonStyle(ActionCardStyle(model: .init(title: entry.kind.title, valueText: entry.valueText,
                                                                imageName: entry.kind.imageName, selectedImageName: entry.kind.selectedImageName,
                                                                isOn: entry.isOn)))
                        .accessibilityIdentifier("player.action.\(entry.kind.imageName)")
                        .accessibilityValue(entry.isOn ? "已选中" : "未选中")
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
        }
        .alert("操作失败", isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { state.errorMessage = nil } })) {
            Button("好", role: .cancel) { state.errorMessage = nil }
        } message: { Text(state.errorMessage ?? "") }
    }
}

private struct ActionCardStyle: ButtonStyle {
    let model: ActionCardModel
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        VideoPlayerActionCard(model: model, focused: focused)
            .frame(width: 260, height: 210)
            .scaleEffect(focused ? prominentFocusScale : 1)
            .shadow(color: .black.opacity(focused ? 0.2 : 0), radius: 9, y: 4)
            .animation(.easeOut(duration: 0.18), value: focused)
    }
}
