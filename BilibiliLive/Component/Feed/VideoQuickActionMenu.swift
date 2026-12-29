import UIKit

@MainActor final class VideoQuickActionMenu {
    static let toViewDidChange = Notification.Name("VideoQuickActionToViewDidChange")

    private var task: Task<Void, Never>?
    private weak var ownedPresentation: UIViewController?

    deinit { task?.cancel() }

    func actions(aid: Int, from presenter: UIViewController) -> [FeedContextAction] {
        guard aid > 0, let account = try? VideoActionAccount.capture() else { return [] }
        return [
            FeedContextAction(title: String(localized: "切换稍后再看")) { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                self.toggleToView(aid: aid, account: account, from: presenter)
            },
            FeedContextAction(title: String(localized: "收藏视频")) { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                self.favorite(aid: aid, account: account, from: presenter)
            },
            FeedContextAction(title: String(localized: "不感兴趣")) { [weak self, weak presenter] in
                guard let self, let presenter else { return }
                self.run(from: presenter, account: account, failureTitle: String(localized: "不感兴趣操作失败")) { [weak self, weak presenter] in
                    try await WebRequest.requestQuickDislike(aid: aid, account: account)
                    guard let presenter else { return }
                    self?.showMessage(title: String(localized: "已标记不感兴趣"), from: presenter, account: account)
                }
            },
        ]
    }

    private func toggleToView(aid: Int, account: VideoActionAccount, from presenter: UIViewController) {
        run(from: presenter, account: account, failureTitle: String(localized: "获取快捷操作失败")) { [weak self, weak presenter] in
            let added = try await WebRequest.requestVideoToViewContains(aid: aid, account: account)
            try account.requireCurrent()
            do {
                if added { try await WebRequest.requestRemoveToView(aid: aid, account: account) }
                else { try await WebRequest.requestAddToView(aid: aid, account: account) }
                try account.requireCurrent()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard let presenter else { return }
                self?.showMessage(title: added ? String(localized: "移出稍后再看失败") : String(localized: "加入稍后再看失败"),
                                  message: error.localizedDescription, from: presenter, account: account)
                return
            }
            NotificationCenter.default.post(name: Self.toViewDidChange, object: account)
            guard let presenter else { return }
            self?.showMessage(title: added ? String(localized: "已移出稍后再看") : String(localized: "已加入稍后再看"), from: presenter, account: account)
        }
    }

    private func favorite(aid: Int, account: VideoActionAccount, from presenter: UIViewController) {
        run(from: presenter, account: account, failureTitle: String(localized: "获取收藏夹失败")) { [weak self, weak presenter] in
            let folders = try await WebRequest.requestQuickFavoriteList(account: account)
            guard let self, let presenter else { return }
            guard !folders.isEmpty else {
                self.showMessage(title: String(localized: "暂无收藏夹"), message: String(localized: "请先在哔哩哔哩创建收藏夹"), from: presenter, account: account)
                return
            }
            let state = ActionSelectionState(title: String(localized: "收藏"), options: folders.map(\.title))
            let picker = ActionSelectionViewController(state: state) { [weak self, weak presenter] index in
                guard let self, let presenter, folders.indices.contains(index) else { return }
                self.run(from: presenter, account: account, failureTitle: String(localized: "收藏失败")) { [weak self, weak presenter] in
                    try await WebRequest.requestQuickFavorite(aid: aid, folderID: folders[index].id, account: account)
                    guard let presenter else { return }
                    self?.showMessage(title: String(localized: "收藏成功"), from: presenter, account: account)
                }
            }
            self.show(picker, from: presenter, account: account)
        }
    }

    private func run(from presenter: UIViewController, account: VideoActionAccount, failureTitle: String,
                     operation: @escaping @MainActor () async throws -> Void) {
        guard task == nil, account.isCurrent, presenter.viewIfLoaded?.window != nil else { return }
        task = Task { [weak self, weak presenter] in
            defer { self?.task = nil }
            do {
                try account.requireCurrent()
                try await operation()
            } catch is CancellationError {
                // Account changes and owner teardown must not affect the new screen.
            } catch {
                guard let presenter, account.isCurrent else { return }
                self?.showMessage(title: failureTitle, message: error.localizedDescription, from: presenter, account: account)
            }
        }
    }

    private func showMessage(title: String, message: String? = nil, from presenter: UIViewController,
                             account: VideoActionAccount? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "好"), style: .cancel))
        show(alert, from: presenter, account: account)
    }

    private func show(_ controller: UIViewController, from presenter: UIViewController, account: VideoActionAccount?) {
        guard account?.isCurrent != false, presenter.viewIfLoaded?.window != nil,
              !presenter.isBeingDismissed else { return }
        if let presented = presenter.presentedViewController {
            guard presented === ownedPresentation else { return }
            // Only replace our own sheet/picker, and wait for its dismissal before presenting feedback.
            presenter.dismiss(animated: true) { [weak self, weak presenter] in
                guard let presenter else { return }
                self?.show(controller, from: presenter, account: account)
            }
            return
        }
        ownedPresentation = controller
        presenter.present(controller, animated: true)
    }
}
