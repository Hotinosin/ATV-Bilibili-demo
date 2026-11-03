//
//  FavoriteViewController.swift
//  BilibiliLive
//
//  Created by whw on 2022/10/18.
//
import Foundation
import UIKit

class FavoriteViewController: SegmentViewController {
    override func viewDidLoad() {
        categories = [
            CategoryDisplayModel(title: "收藏夹", contentVC: FavoriteFoldersViewController(collections: false)),
            CategoryDisplayModel(title: "我追的合集", contentVC: FavoriteFoldersViewController(collections: true))
        ]
        super.viewDidLoad()
    }
}

private class FavoriteFoldersViewController: CategoryViewController {
    private let collections: Bool
    private var loadingTask: Task<Void, Never>?
    private var folderIDs: [Int] = []
    private var needsLoading = true
    private var messageLabel: UILabel?

    init(collections: Bool) {
        self.collections = collections
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        categories = []
        super.viewDidLoad()

        loadFolders()
    }

    isolated deinit { loadingTask?.cancel() }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if needsLoading, loadingTask == nil { loadFolders() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard presentedViewController == nil else { return }
        loadingTask?.cancel()
        loadingTask = nil
    }

    private func loadFolders() {
        loadingTask = Task { [weak self] in
            do {
                guard let collections = self?.collections else { return }
                let folders = try await collections
                    ? WebRequest.requestFavFolderCollectedList(onListReady: { [weak self] in
                        self?.showFolders($0)
                    }, onTitle: { [weak self] id, title in
                        guard let self, let index = self.folderIDs.firstIndex(of: id) else { return }
                        self.updateCategoryTitle(at: index, title: title)
                    })
                    : WebRequest.requestFavVideosList()
                try Task.checkCancellation()
                self?.showFolders(folders)
                self?.needsLoading = false
                self?.loadingTask = nil
            } catch {
                guard !Task.isCancelled else { return }
                Logger.warn("[favorites] folder loading failed: \(error)")
                self?.showMessage("加载失败，请稍后重试")
                self?.loadingTask = nil
            }
        }
    }

    private func showFolders(_ folders: [FavListData]) {
        guard categories.isEmpty else { return }
        folderIDs = folders.map(\.id)
        categories = folders.map {
            CategoryDisplayModel(title: $0.title, contentVC: FavoriteVideoContentViewController(info: $0))
        }
        if categories.isEmpty {
            showMessage(collections ? "暂无关注的合集" : "暂无收藏夹")
        } else {
            messageLabel?.removeFromSuperview()
            messageLabel = nil
            initTypeCollectionView()
        }
    }

    private func showMessage(_ message: String) {
        messageLabel?.removeFromSuperview()
        let label = UILabel()
        messageLabel = label
        label.text = message
        label.font = .systemFont(ofSize: 26)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        view.addSubview(label)
        label.makeConstraintsToBindToSuperview()
    }
}

class FavoriteVideoContentViewController: StandardVideoCollectionViewController<FavData> {
    let info: FavListData
    init(info: FavListData) {
        self.info = info
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setupCollectionView() {
        super.setupCollectionView()
    }

    override func request(page: Int) async throws -> [FavData] {
        if info.createBySelf {
            return try await WebRequest.requestFavVideos(mid: String(info.id), page: page)
        } else {
            return try await WebRequest.requestFavSeason(seasonId: String(info.id), page: page)
        }
    }

    override func goDetail(with record: FavData) {
        if let seasonId = record.ogv?.season_id {
            VideoDetailViewController.create(seasonId: seasonId).present(from: self)
        } else {
            let vc = VideoDetailViewController.create(aid: record.id, cid: 0)
            configurePrefetch(for: vc, record: record)
            vc.present(from: UIViewController.topMostViewController())
        }
    }
}
