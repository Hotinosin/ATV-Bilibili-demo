//
//  SegmentViewController.swift
//  BilibiliLive
//
//  Created by bitxeno on 2025/11/29.
//

import Foundation
import SnapKit
import UIKit
import SwiftUI

class SegmentViewController: UIViewController, BLTabBarContentVCProtocol {
    static let contentTopInset: CGFloat = 64
    struct CategoryDisplayModel {
        let title: String
        let contentVC: UIViewController
        var autoSelect: Bool? = true
    }

    var segmentedControl: UIView!
    var tabFontSize: CGFloat = 24
    private let tabsState = SegmentTabsState()
    private var tabsHost: UIHostingController<SegmentTabsView>?
    private var requestedInitialFocus = false
    private var prefersContentFocus = false
    private var cachedHoveredTitle: String?
    private var hoverSyncGeneration = 0
    var categories = [CategoryDisplayModel]()
    let contentView = UIView()
    weak var currentViewController: UIViewController?

    private var currentFeed: FeedCollectionViewController? {
        func findFeed(in controller: UIViewController) -> FeedCollectionViewController? {
            if let feed = controller as? FeedCollectionViewController { return feed }
            if let segment = controller as? SegmentViewController {
                return segment.currentViewController.flatMap { findFeed(in: $0) }
            }
            if let category = controller as? CategoryViewController {
                return category.currentViewController.flatMap { findFeed(in: $0) }
            }
            return controller.children.lazy.compactMap { findFeed(in: $0) }.first
        }
        return currentViewController.flatMap { findFeed(in: $0) }
    }

    private var emptySubmissions: FollowsViewController? {
        guard let submissions = currentViewController as? FollowsViewController,
              submissions.hasEmptyContinueAction else { return nil }
        return submissions
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if prefersContentFocus, let currentViewController { return [currentViewController] }
        guard let segmentedControl else { return super.preferredFocusEnvironments }
        return [nativePicker(in: segmentedControl) ?? segmentedControl]
    }

    private func nativePicker(in view: UIView) -> UISegmentedControl? {
        if let picker = view as? UISegmentedControl { return picker }
        for child in view.subviews {
            if let picker = nativePicker(in: child) { return picker }
        }
        return nil
    }

    private func actualHoveredTitle() -> String? {
        guard let segmentedControl, let picker = nativePicker(in: segmentedControl),
              let focused = UIFocusSystem.focusSystem(for: picker)?.focusedItem as? UIView,
              focused.isDescendant(of: picker) else { return nil }
        let titles = (0..<picker.numberOfSegments).compactMap { picker.titleForSegment(at: $0) }
        var hovered: [String] = []
        func visit(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0 else { return }
            if view !== picker, view.isFocused, let title = view.accessibilityLabel,
               titles.filter({ $0 == title }).count == 1 { hovered.append(title) }
            for child in view.subviews { visit(child) }
        }
        visit(picker)
        return hovered.count == 1 ? hovered.first : nil
    }

    private func handlePickerFocusChanged(_ isFocused: Bool) {
        hoverSyncGeneration += 1
        cachedHoveredTitle = nil
        guard isFocused else { return }
        let generation = hoverSyncGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.hoverSyncGeneration == generation else { return }
            self.cachedHoveredTitle = self.actualHoveredTitle()
        }
    }

    private func handlePickerMove(_ direction: MoveCommandDirection) {
        // Commands arrive after the SDK's internal hover move, so compare with the last sample.
        hoverSyncGeneration += 1
        let previous = cachedHoveredTitle
        let current = actualHoveredTitle()
        cachedHoveredTitle = current
        if direction == .down,
           currentViewController is FeedFlowBrowserViewController ||
           currentViewController is FollowingDynamicsViewController || emptySubmissions != nil || current != nil {
            focusImmersiveContent()
        }
        guard direction == .left, let current, previous == current,
              let segmentedControl, let picker = nativePicker(in: segmentedControl),
              current == picker.titleForSegment(at: 0) else { return }
        cachedHoveredTitle = nil
        NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil)
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        if context.focusHeading.contains(.left),
           let previous = context.previouslyFocusedView,
           let segmentedControl, previous.isDescendant(of: segmentedControl),
           let picker = nativePicker(in: segmentedControl),
           cachedHoveredTitle == picker.titleForSegment(at: 0) {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil)
            }
            return false
        }
        if context.focusHeading.contains(.down),
           let previous = context.previouslyFocusedView,
           let segmentedControl, previous.isDescendant(of: segmentedControl),
           (currentViewController is CategoryViewController || currentViewController is FeedFlowBrowserViewController ||
            emptySubmissions != nil ||
            (currentFeed?.displayDatas.isEmpty == false &&
             (context.nextFocusedView == nil || context.nextFocusedView?.isDescendant(of: segmentedControl) == true))) {
            DispatchQueue.main.async { [weak self] in self?.focusImmersiveContent() }
            return false
        }
        if context.focusHeading.contains(.up),
           let previous = context.previouslyFocusedView,
           previous.isDescendant(of: contentView),
           context.nextFocusedView is FocusToMenuView {
            Task { @MainActor [weak self] in self?.focusTopTabs() }
            return false
        }
        return super.shouldUpdateFocus(in: context)
    }

    func focusTopTabs() {
        prefersContentFocus = false
        tabsState.focusRequest += 1
        if let segmentedControl, let system = UIFocusSystem.focusSystem(for: view) {
            system.requestFocusUpdate(to: nativePicker(in: segmentedControl) ?? segmentedControl)
            system.updateFocusIfNeeded()
        }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        handlePickerFocusChanged(true)
    }

    func handleBackNavigation() {
        guard let focused = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView else {
            focusTopTabs()
            return
        }
        if let segmentedControl, focused.isDescendant(of: segmentedControl) {
            NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil)
        } else {
            if currentFeed?.returnToContentTopIfNeeded() == true { return }
            if (currentViewController as? FollowingDynamicsViewController)?.returnToContentTopIfNeeded() == true { return }
            focusTopTabs()
        }
    }

    private func focusImmersiveContent() {
        let browser = currentViewController as? FeedFlowBrowserViewController
        let drawer = currentViewController as? CategoryViewController
        let dynamics = currentViewController as? FollowingDynamicsViewController
        let submissions = emptySubmissions
        let feed = currentFeed
        guard drawer != nil || browser != nil || dynamics != nil || submissions != nil || feed?.displayDatas.isEmpty == false else { return }
        prefersContentFocus = true
        if let submissions, let system = UIFocusSystem.focusSystem(for: view) {
            // The hosted grid has no card target; its only focusable item is Continue.
            system.requestFocusUpdate(to: submissions.collectionVC)
            system.updateFocusIfNeeded()
            return
        }
        var owner: UIViewController = self
        while let parent = owner.parent { owner = parent }
        owner.setNeedsFocusUpdate()
        owner.updateFocusIfNeeded()
        browser?.requestListFocus()
        dynamics?.requestListFocus()
        drawer?.focusDrawer()
        if let feed, !feed.displayDatas.isEmpty { feed.focusCurrentItem() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if categories.isEmpty {
        } else {
            initSegmentedControl()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        handlePickerFocusChanged(true)
        guard !requestedInitialFocus, !(parent is SegmentViewController) else { return }
        requestedInitialFocus = true
        DispatchQueue.main.async { [weak self] in self?.focusTopTabs() }
    }

    func initSegmentedControl() {
        if segmentedControl != nil {
            return
        }

        tabsState.titles = categories.map { $0.title }
        let host = UIHostingController(rootView: SegmentTabsView(state: tabsState, fontSize: tabFontSize, onSelect: { [weak self] index in
            guard let self, self.categories.indices.contains(index) else { return }
            self.setViewController(vc: self.categories[index].contentVC, animated: true)
        }, onReady: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.view.window != nil else { return }
                // Nested subscription tabs must not steal the primary tab's initial focus.
                guard !(self.parent is SegmentViewController) else { return }
                self.focusTopTabs()
                var owner: UIViewController = self
                while let parent = owner.parent { owner = parent }
                owner.setNeedsFocusUpdate()
                owner.updateFocusIfNeeded()
            }
        }, onMove: { [weak self] direction in
            self?.handlePickerMove(direction)
        }, onFocusChanged: { [weak self] focused in
            self?.handlePickerFocusChanged(focused)
        }))
        tabsHost = host
        host.safeAreaRegions = []
        host.sizingOptions = .intrinsicContentSize
        addChild(host)
        segmentedControl = host.view
        segmentedControl.backgroundColor = .clear
        view.addSubview(segmentedControl)
        segmentedControl.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(30)
            make.centerX.equalToSuperview()
            make.width.lessThanOrEqualToSuperview().inset(40)
            make.height.equalTo(64)
        }

        host.didMove(toParent: self)

        let rightFocusGuide = UIFocusGuide()
        view.addLayoutGuide(rightFocusGuide)
        rightFocusGuide.snp.makeConstraints { make in
            make.top.bottom.equalTo(segmentedControl)
            make.left.equalTo(segmentedControl.snp.right)
            make.right.equalToSuperview()
        }
        rightFocusGuide.preferredFocusEnvironments = [segmentedControl]

        view.insertSubview(contentView, belowSubview: segmentedControl)
        contentView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        // Load initial view controller
        if !categories.isEmpty {
            setViewController(vc: categories[0].contentVC)
        }
    }

    func setViewController(vc: UIViewController, animated: Bool = false) {
        guard currentViewController !== vc else { return }
        prefersContentFocus = false
        let install = {
            self.currentViewController?.willMove(toParent: nil)
            self.currentViewController?.view.removeFromSuperview()
            self.currentViewController?.removeFromParent()
            self.currentViewController = vc
            self.addChild(vc)
            self.contentView.addSubview(vc.view)
            vc.view.makeConstraintsToBindToSuperview()
            vc.didMove(toParent: self)
        }
        if animated, !UIAccessibility.isReduceMotionEnabled, view.window != nil {
            UIView.transition(with: contentView, duration: 0.25, options: .transitionCrossDissolve,
                              animations: install)
        } else {
            install()
        }
    }

    func reloadData() {
        (currentViewController as? BLTabBarContentVCProtocol)?.reloadData()
    }
}
