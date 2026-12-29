//
//  MenusViewController.swift
//  BilibiliLive
//
//  Created by ManTie on 2024/7/4.
//

import SwiftUI
import UIKit

class MenusViewController: UIViewController, BLTabBarContentVCProtocol {
    private enum FocusDestination {
        case menu
        case content
    }

    static func create() -> MenusViewController {
        return UIStoryboard(name: "Main", bundle: Bundle.main).instantiateViewController(identifier: String(describing: self)) as! MenusViewController
    }

    // Keep storyboard connections until the scene can be migrated separately.
    @IBOutlet var contentView: UIView!
    @IBOutlet var avatarImageView: UIImageView!
    @IBOutlet var usernameLabel: UILabel!
    @IBOutlet var leftCollectionView: BSCollectionVIew!
    @IBOutlet var menusView: UIView!
    @IBOutlet var homeIcon: UIImageView!
    @IBOutlet var menusLeft: NSLayoutConstraint!
    @IBOutlet var menusViewHeight: NSLayoutConstraint!
    @IBOutlet var vcLeft: NSLayoutConstraint!
    @IBOutlet var collectionTop: NSLayoutConstraint!
    @IBOutlet var headViewLeading: NSLayoutConstraint!
    @IBOutlet var headingViewTop: NSLayoutConstraint!
    @IBOutlet var accountHeaderHeight: NSLayoutConstraint!
    @IBOutlet var avatarWidth: NSLayoutConstraint!
    @IBOutlet var menuViewWidth: NSLayoutConstraint!

    weak var currentViewController: UIViewController?
    var focusableView = true
    var cellModels = [CellModel]()
    private let sidebarState = MainSidebarState()
    private var sidebarHost: UIHostingController<MainSidebarView>?
    private let focusToMenuView = FocusToMenuView()
    private var focusDestination = FocusDestination.content
    private var menuRecognizer: UITapGestureRecognizer?
    private var menuObserver: NSObjectProtocol?

    override func viewDidLoad() {
        super.viewDidLoad()
        setupData()
        sidebarState.items = cellModels.map { .init(title: $0.title, icon: $0.iconImage) }

        leftCollectionView.dataSource = nil
        leftCollectionView.delegate = nil
        menusView.removeFromSuperview()
        menusView.subviews.forEach { $0.removeFromSuperview() }
        homeIcon.removeFromSuperview()

        let host = UIHostingController(rootView: MainSidebarView(
            state: sidebarState,
            onSelect: { [weak self] in self?.selectMenu(at: $0) },
            onFocus: { [weak self] in self?.focusMenu(at: $0) },
            onAccount: { [weak self] in self?.actionLogout() },
            onContent: { [weak self] in self?.handleRightPress() }
        ))
        sidebarHost = host
        addChild(host)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.clipsToBounds = false
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        // Twenty points around the visual sidebar leave room for focus scaling.
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            host.view.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            host.view.widthAnchor.constraint(equalToConstant: 360),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
        ])
        host.didMove(toParent: self)

        contentView.addSubview(focusToMenuView)
        focusToMenuView.snp.makeConstraints { make in
            make.left.equalToSuperview().offset(33)
            make.top.bottom.equalToSuperview()
            make.width.equalTo(1)
        }
        WebRequest.requestLoginInfo { [weak self] response in
            guard let self, case let .success(json) = response else { return }
            sidebarState.avatarURL = URL(string: json["face"].stringValue)
            sidebarState.userName = json["uname"].stringValue
        }
        view.backgroundColor = UIColor(named: "mainBgColor")
        menuObserver = NotificationCenter.default.addObserver(
            forName: EVENT_COLLECTION_TO_SHOW_MENU, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showMenus() }
        }
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleMenuPress))
        recognizer.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        menuRecognizer = recognizer
        view.addGestureRecognizer(recognizer)
        selectMenu(at: 0)
    }

    isolated deinit {
        if let menuObserver { NotificationCenter.default.removeObserver(menuObserver) }
    }

    @objc func handleMenuPress() {
        guard presentedViewController == nil else { return }
        if let segment = currentViewController as? SegmentViewController {
            segment.handleBackNavigation()
            return
        }
        NotificationCenter.default.post(name: EVENT_COLLECTION_TO_TOP, object: nil)
    }

    @objc func handleRightPress() {
        hiddenMenus(focusContent: true)
    }

    func showMenus() {
        guard !sidebarState.isExpanded else { return }
        focusDestination = .menu
        if let menuRecognizer { view.removeGestureRecognizer(menuRecognizer) }
        sidebarState.isExpanded = true
        sidebarState.focusRequest += 1
        DispatchQueue.main.async { [weak self] in
            guard let self, self.sidebarState.isExpanded else { return }
            self.setNeedsFocusUpdate()
            self.updateFocusIfNeeded()
        }
    }

    func hiddenMenus(isHiddenSubView: Bool = false, focusContent: Bool = false) {
        sidebarState.isExpanded = false
        sidebarState.showsReturnIndicator = !isHiddenSubView
        if let menuRecognizer, menuRecognizer.view == nil {
            view.addGestureRecognizer(menuRecognizer)
        }
        if focusContent {
            focusDestination = .content
            contentView.bringSubviewToFront(focusToMenuView)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.sidebarState.isExpanded else { return }
                (self.currentViewController as? SegmentViewController)?.focusTopTabs()
                self.setNeedsFocusUpdate()
                self.updateFocusIfNeeded()
            }
        }
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if focusDestination == .menu, sidebarState.isExpanded, let sidebarHost {
            return [sidebarHost.view]
        }
        guard let currentViewController else { return [contentView] }
        let preferred = currentViewController.preferredFocusEnvironments
        return preferred.isEmpty ? [currentViewController.view] : preferred
    }

    private func isSidebarFocus(_ focusedView: UIView?) -> Bool {
        guard let focusedView, let sidebarHost else { return false }
        return focusedView.isDescendant(of: sidebarHost.view)
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        // The left-edge rail is a directional entry, not an empty-page fallback target.
        if !context.focusHeading.contains(.left), context.nextFocusedView === focusToMenuView { return false }
        if sidebarState.isExpanded,
           isSidebarFocus(context.previouslyFocusedView),
           !isSidebarFocus(context.nextFocusedView),
           !context.focusHeading.contains(.right),
           context.focusHeading != [] {
            return false
        }
        return super.shouldUpdateFocus(in: context)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if sidebarState.isExpanded,
           isSidebarFocus(context.previouslyFocusedView),
           !isSidebarFocus(context.nextFocusedView),
           context.nextFocusedView != nil,
           context.focusHeading.contains(.right) {
            focusDestination = .content
            hiddenMenus(focusContent: true)
        }
    }

    private func focusMenu(at index: Int?) {
        guard sidebarState.isExpanded, let index,
              cellModels.indices.contains(index),
              Settings.sideMenuAutoSelectChange,
              cellModels[index].autoSelect != false,
              sidebarState.selectedIndex != index else { return }
        selectMenu(at: index, automatically: true)
    }

    private func selectMenu(at index: Int, automatically: Bool = false) {
        guard cellModels.indices.contains(index) else { return }
        let model = cellModels[index]
        sidebarState.selectedIndex = index
        if let vc = model.contentVC {
            setViewController(vc: vc, isHiddenMenus: !automatically)
        }
        model.action?()
    }

    func setupData() {
        let followingSource = FollowingDynamicSource(session: { VideoActionAccount.sessionGeneration }) { offset, page in
            try await WebRequest.requestFollowingDynamics(offset: offset, page: page)
        }
        let followsViewController = FollowsViewController(source: followingSource)
        followsViewController.isShowTopCover = {
            false
        }
        let followingViewController = SegmentViewController()
        followingViewController.categories = [
            .init(title: "视频投稿", contentVC: followsViewController),
            .init(title: "动态", contentVC: FollowingDynamicsViewController(source: followingSource)),
            .init(title: "正在直播", contentVC: LiveViewController()),
            .init(title: "关注UP", contentVC: FollowUpsViewController()),
        ]

        let feedViewController = MobileRecommendViewController()
        feedViewController.collectionVC.showHeader = false
        let tvRecommendViewController = WebRecommendViewController()
        tvRecommendViewController.collectionVC.showHeader = false
        let recommendationViewController = SegmentViewController()
        recommendationViewController.categories = [
            .init(title: "网页端推荐", contentVC: tvRecommendViewController),
            .init(title: "移动端推荐", contentVC: feedViewController),
            .init(title: "沉浸推荐", contentVC: FeaturedBrowserViewController()),
        ]
        cellModels.append(CellModel(iconImage: UIImage(systemName: "timelapse"), title: "推荐", contentVC: recommendationViewController))
        cellModels.append(CellModel(iconImage: UIImage(systemName: "person.crop.circle.badge.checkmark"), title: "关注", contentVC: followingViewController))
        cellModels.append(CellModel(iconImage: UIImage(systemName: "play.tv"), title: "影视", contentVC: CinemaViewController()))
        cellModels.append(CellModel(iconImage: UIImage(systemName: "star.circle"), title: "收藏", contentVC: FavoriteViewController()))

        let historyViewController = SegmentViewController()
        historyViewController.categories = [
            .init(title: "历史记录", contentVC: HistoryViewController()),
            .init(title: "稍后再看", contentVC: ToViewViewController()),
        ]
        cellModels.append(CellModel(iconImage: UIImage(systemName: "clock.fill"), title: "历史", contentVC: historyViewController))

        let search = CellModel(iconImage: UIImage(systemName: "magnifyingglass.circle"), title: "搜索", autoSelect: false) {
            [weak self] in
            let resultVC = SearchResultViewController()
            let searchVC = UISearchController(searchResultsController: resultVC)
            searchVC.searchResultsUpdater = resultVC
            self?.present(UISearchContainerViewController(searchController: searchVC), animated: true)
        }
        cellModels.append(search)

        let hotViewController = SegmentViewController()
        hotViewController.categories = [
            .init(title: "热门视频", contentVC: HotViewController()),
            .init(title: "每周必看", contentVC: WeeklyWatchViewController()),
        ]
        cellModels.append(CellModel(iconImage: UIImage(systemName: "flame"), title: "热门", contentVC: hotViewController))

        cellModels.append(CellModel(iconImage: UIImage(systemName: "chart.bar.xaxis"), title: "排行榜", contentVC: RankingViewController()))
        cellModels.append(CellModel(iconImage: UIImage(systemName: "gear"), title: "设置", contentVC: SettingsViewController()))
    }

    func setViewController(vc: UIViewController, isHiddenMenus: Bool = true) {
        if currentViewController !== vc {
            currentViewController?.willMove(toParent: nil)
            currentViewController?.view.removeFromSuperview()
            currentViewController?.removeFromParent()

            currentViewController = vc
            addChild(vc)
            contentView.addSubview(vc.view)
            vc.view.makeConstraintsToBindToSuperview()
            vc.didMove(toParent: self)
            contentView.bringSubviewToFront(focusToMenuView)
        }
        if isHiddenMenus {
            hiddenMenus(isHiddenSubView: true, focusContent: true)
        }
    }

    func reloadData() {
        (currentViewController as? BLTabBarContentVCProtocol)?.reloadData()
    }

    @objc func actionLogout() {
        let alert = UIAlertController(title: "确定登出？", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self] _ in
            let cookies = AccountManager.shared.activeAccount?.cookies ?? []
            ApiRequest.logout { [weak self] result in
                switch result {
                case .success:
                    WebRequest.logout(cookies: cookies)
                    AppDelegate.shared.showLogin()
                case let .failure(error):
                    let failure = UIAlertController(title: "退出失败", message: error.localizedDescription, preferredStyle: .alert)
                    failure.addAction(UIAlertAction(title: "好", style: .cancel))
                    self?.present(failure, animated: true)
                }
            }
        })
        let cancel = UIAlertAction(title: "取消", style: .cancel)
        alert.addAction(cancel)
        alert.preferredAction = cancel
        present(alert, animated: true)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesEnded(presses, with: event)
        guard let buttonPress = presses.first?.type else { return }
        if buttonPress == .playPause {
            if let reloadVC = topMostViewController() as? BLTabBarContentVCProtocol {
                print("send reload to \(reloadVC)")
                reloadVC.reloadData()
            }
        }
    }
}
