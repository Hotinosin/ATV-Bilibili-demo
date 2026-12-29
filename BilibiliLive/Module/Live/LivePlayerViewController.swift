//
//  LivePlayerViewController.swift
//  BilibiliLive
//
//  Created by Etan on 2021/3/27.
//

// ## [2026-12-30]
// - Open the current live room's history with a left swipe.
import Alamofire
import AVKit
import Foundation
import SwiftyJSON
import UIKit
import SwiftUI

class LivePlayerViewController: CommonPlayerViewController {
    var room: LiveRoom?

    private var viewModel: LivePlayerViewModel?
    isolated deinit {
        viewModel?.stop()
        Logger.debug("deinit live player")
    }

    override func stopPlayback() {
        viewModel?.stop()
        super.stopPlayback()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        viewModel = LivePlayerViewModel(room: room!)
        viewModel?.onPluginReady = { [weak self] plugins in
            plugins.forEach { self?.addPlugin(plugin: $0) }
        }

        viewModel?.onError = { [weak self] in
            self?.showErrorAlertAndExit(message: $0)
        }

        viewModel?.start()
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(showDanmuHistory))
        swipe.direction = .left
        swipe.delegate = self
        view.addGestureRecognizer(swipe)
    }

    @objc private func showDanmuHistory() {
        guard canShowDanmuHistory, let history = viewModel?.history else { return }
        let host = UIHostingController(rootView: LiveDanmuHistoryScreen(history: history) { [weak self] in
            self?.dismiss(animated: true)
        })
        host.view.backgroundColor = .clear
        host.modalPresentationStyle = .overFullScreen
        present(host, animated: true)
    }

    private var canShowDanmuHistory: Bool {
        viewIfLoaded?.window != nil && !isBeingDismissed && presentedViewController == nil &&
            playerVC.presentedViewController == nil && isPlayingWithHiddenTransportBar
    }
}

extension LivePlayerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        canShowDanmuHistory
    }
}
