import SwiftUI
import UIKit

class CategoryViewController: UIViewController, BLTabBarContentVCProtocol {
    struct CategoryDisplayModel {
        let title: String
        let contentVC: UIViewController
        var autoSelect: Bool? = true
    }

    var categories = [CategoryDisplayModel]()
    var contentExtendsUnderTopSafeArea = true
    let contentView = UIView()
    weak var currentViewController: UIViewController?
    private let drawerState = CategoryDrawerState()
    private var drawerHost: UIHostingController<CategoryDrawer>?
    private var drawerLeading: NSLayoutConstraint?
    private var contentFocusGuide: UIFocusGuide?
    private var requestedInitialFocus = false
    private var prefersContentFocus = false

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if prefersContentFocus, let currentViewController { return [currentViewController] }
        return drawerHost.map { [$0] } ?? super.preferredFocusEnvironments
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if !categories.isEmpty { initTypeCollectionView() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard drawerHost != nil, !requestedInitialFocus, !(parent is SegmentViewController) else { return }
        requestedInitialFocus = true
        drawerState.focusRequest += 1
    }

    func initTypeCollectionView() {
        guard drawerHost == nil, !categories.isEmpty else { return }
        view.addSubview(contentView)
        contentView.snp.makeConstraints { make in
            make.bottom.right.left.equalToSuperview()
            make.top.equalTo(contentExtendsUnderTopSafeArea ? view.snp.top : view.safeAreaLayoutGuide.snp.top)
        }
        drawerState.titles = categories.map { $0.title }
        let host = UIHostingController(rootView: CategoryDrawer(state: drawerState,
            onSelect: { [weak self] in self?.selectCategory($0) },
            onFocus: { [weak self] index in
                guard let self else { return }
                self.isShowMenus(isFocused: index != nil)
                self.contentFocusGuide?.isEnabled = index != nil
                if let index, Settings.sideMenuAutoSelectChange,
                   self.categories.indices.contains(index),
                   self.categories[index].autoSelect != false {
                    self.drawerState.selected = index
                    self.setViewController(vc: self.categories[index].contentVC)
                }
            },
            onReady: { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.view.window != nil, !(self.parent is SegmentViewController) else { return }
                    self.requestedInitialFocus = true
                    self.drawerState.focusRequest += 1
                    self.parent?.setNeedsFocusUpdate()
                    self.parent?.updateFocusIfNeeded()
                }
            }, onContent: { [weak self] in
                self?.prefersContentFocus = true
                self?.parent?.setNeedsFocusUpdate()
                self?.parent?.updateFocusIfNeeded()
                self?.currentViewController?.children.compactMap { $0 as? FeedCollectionViewController }
                    .first?.focusCurrentItem()
            }, onBack: { [weak self] in
                if let tabs = self?.parent as? SegmentViewController { tabs.handleBackNavigation() }
                else { NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil) }
            }))
        drawerHost = host
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        let leading = host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: SidebarMenuMetrics.expandedLeading)
        drawerLeading = leading
        NSLayoutConstraint.activate([
            leading,
            host.view.widthAnchor.constraint(equalToConstant: 300),
            host.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: SidebarMenuMetrics.topInset),
            host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -SidebarMenuMetrics.bottomInset)
        ])
        host.didMove(toParent: self)
        // Folder headers can sit above the first video row; bridge that vertical gap.
        let contentGuide = UIFocusGuide()
        view.addLayoutGuide(contentGuide)
        NSLayoutConstraint.activate([
            contentGuide.leadingAnchor.constraint(equalTo: host.view.trailingAnchor),
            contentGuide.widthAnchor.constraint(equalToConstant: 1),
            contentGuide.topAnchor.constraint(equalTo: host.view.topAnchor),
            contentGuide.bottomAnchor.constraint(equalTo: host.view.bottomAnchor)
        ])
        contentGuide.preferredFocusEnvironments = [contentView]
        contentFocusGuide = contentGuide
        selectCategory(0)
    }

    private func selectCategory(_ index: Int) {
        guard categories.indices.contains(index) else { return }
        drawerState.selected = index
        setViewController(vc: categories[index].contentVC)
    }

    func updateCategoryTitle(at index: Int, title: String) {
        guard categories.indices.contains(index), drawerState.titles.indices.contains(index) else { return }
        let category = categories[index]
        categories[index] = CategoryDisplayModel(title: title, contentVC: category.contentVC, autoSelect: category.autoSelect)
        drawerState.titles[index] = title
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        if context.focusHeading.contains(.up), let tabs = parent as? SegmentViewController,
           let drawer = drawerHost?.view,
           context.previouslyFocusedView?.isDescendant(of: drawer) == true,
           context.nextFocusedView?.isDescendant(of: drawer) != true {
            DispatchQueue.main.async { tabs.focusTopTabs() }
            return false
        }
        if let drawer = drawerHost?.view,
           context.previouslyFocusedView?.isDescendant(of: drawer) == true,
           context.nextFocusedView?.isDescendant(of: drawer) != true,
           !context.focusHeading.contains(.right),
           context.focusHeading != [] { return false }
        return super.shouldUpdateFocus(in: context)
    }

    func isShowMenus(isFocused: Bool) {
        drawerLeading?.constant = SidebarMenuMetrics.drawerLeading(width: 300, isFocused: isFocused)
        UIView.animate(springDuration: 0.4, bounce: 0.2) { self.view.layoutIfNeeded() }
    }

    func focusDrawer() {
        prefersContentFocus = false
        drawerState.focusRequest += 1
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    func setViewController(vc: UIViewController) {
        guard currentViewController !== vc else { return }
        currentViewController?.willMove(toParent: nil)
        currentViewController?.view.removeFromSuperview()
        currentViewController?.removeFromParent()
        currentViewController = vc
        addChild(vc)
        contentView.addSubview(vc.view)
        vc.view.makeConstraintsToBindToSuperview()
        vc.didMove(toParent: self)
        for feed in vc.children.compactMap({ $0 as? FeedCollectionViewController }) {
            feed.didSelectToLastLeft = { [weak self] in
                self?.prefersContentFocus = false
                self?.parent?.setNeedsFocusUpdate()
                self?.parent?.updateFocusIfNeeded()
                self?.drawerState.focusRequest += 1
            }
        }
    }

    func reloadData() {
        (currentViewController as? BLTabBarContentVCProtocol)?.reloadData()
    }
}
