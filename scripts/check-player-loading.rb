require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
common = File.read("#{root}/BilibiliLive/Component/Player/CommonPlayerViewController.swift")
cleanup = common[/private func cleanUpPlayerOnExit\b.*?(?=\n    private func)/m]
abort 'FAIL: controller KVO must be invalidated before player teardown' unless cleanup&.match?(/observations\.forEach \{ \$0\.invalidate\(\) \}.*observations\.removeAll\(\).*player\?\.replaceCurrentItem\(with: nil\)/m)
source = File.read("#{root}/BilibiliLive/Component/Video/PlayerLoadingView.swift")
abort 'FAIL: loading effects must be siblings above hosted cover content, not unsupported UIHostingController subviews' unless source.include?('final class PlayerLoadingHost: UIViewController') && source.match?(/addChild\(coverHost\).*view\.addSubview\(coverHost\.view\).*coverHost\.didMove\(toParent: self\).*for layer in \[blurView, shadeView\]/m)
controller = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewController.swift")
bridge = File.read("#{root}/BilibiliLive/Component/Video/ReplyDetailViewController.swift")
state = source[/@MainActor final class PlayerLoadingState:.*?(?=struct PlayerLoadingView:)/m]
abort 'FAIL: loading host must cover the previous screen before SwiftUI renders' unless source.include?('view.backgroundColor = .black') && source.include?('view.isOpaque = true') && source.include?('overlay.layoutIfNeeded()')
abort 'FAIL: missing production state' unless state
abort 'FAIL: shared loading surface must animate directly, not crossfade a second card' unless ['!UIAccessibility.isReduceMotionEnabled', 'self.view.transform = .identity', 'self.view.layer.cornerRadius = 0', 'self.setExpandedEffects(true)', 'func attach(to parent: UIViewController)'].all? { |text| source.include?(text) }
detail = File.read("#{root}/BilibiliLive/Component/Video/VideoDetailViewController.swift")
abort 'FAIL: transition and player loading must share the already visible thumbnail while the cover downloads' unless detail.include?('window.drawHierarchy(in: window.bounds.offsetBy') && detail.include?('image: backgroundState.image ?? transitionCoverImage') && detail.include?('player.initialCoverImage = backgroundState.image ?? transitionCoverImage')
play = detail[/private func actionPlay\(\).*?(?=private func actionLike)/m]
abort 'FAIL: detail play must animate before handing off without a second modal animation' unless play&.include?('loading.animateEntrance(from: frame)') && play.include?('self.present(player, animated: false)') && !play.include?('present(player, animated: true')
abort 'FAIL: geometry and effects must use one UIKit animator, not separate SwiftUI animations' unless source.match?(/let animator = UIViewPropertyAnimator.*self\.view\.transform = \.identity.*self\.setExpandedEffects\(true\)/m) && !source.include?('.animation(') && !source.include?('.blur(')
abort 'FAIL: capture the thumbnail before presenting and reject dismissed transition completions' unless detail.include?('resizableSnapshotView(from: frame') && detail.include?('transitioningDelegate = transition') && detail.include?('self.directPlayPending, self.view.window != nil')
transition = source[/@MainActor final class PlaybackCardTransition:.*?(?=@MainActor final class PlayerLoadingState)/m]
abort 'FAIL: expand a rounded card while darkening, then blend into loading' unless transition && ['card.layer.cornerCurve = .continuous', 'isReduceMotionEnabled ? 0.18 : 0.6', 'UIView.animateKeyframes(withDuration: 0.6', 'UIView.AnimationOptions.curveEaseOut.rawValue', 'card.frame = destinationView.frame', 'shade.alpha = 0.65', 'withRelativeStartTime: 0.75', 'destinationView.alpha = 1', 'context.completeTransition'].all? { |text| transition.include?(text) } && !transition.include?('card.layer.cornerRadius = 0')
abort 'FAIL: playback loading must begin before waiting for presentation or animation' unless play.match?(/player.loadViewIfNeeded\(\).*if directPlayPending, !directPlayPresentationReady.*loading.animateEntrance/m) && detail.include?('guard directPlayPending, directPlayDataReady, cid > 0 else { return }')
abort 'FAIL: reuse the exact entrance host instead of constructing a second spinner' unless controller.include?('loadingHost = entranceLoadingHost ?? PlayerLoadingHost') && detail.include?('player.entranceLoadingHost = directPlayLoadingHost') && play.scan('adoptEntranceLoading()').length == 2 && transition.include?('if let loadingHost')
abort 'FAIL: keep entrance visible above UIKit presentation and attach only after it completes' unless play.scan('holdAbovePresentation()').length == 2 && play.scan('present(player, animated: false) { player.adoptEntranceLoading() }').length == 2 && source.include?('window.addSubview(view)')
abort 'FAIL: geometry and cover effects must share an explicit fast-start easing curve' unless source.include?('controlPoint1: CGPoint(x: 0.12, y: 0.85)') && source.include?('controlPoint2: CGPoint(x: 0.18, y: 1)')
hold = source[/func holdAbovePresentation\(\).*?(?=    func attach)/m]
abort 'FAIL: detach controller containment before moving its view to the window (UIKit hierarchy exception)' unless hold&.match?(/willMove\(toParent: nil\).*view.removeFromSuperview\(\).*removeFromParent\(\).*window.addSubview\(view\)/m)
attach = source[/func attach\(to parent: UIViewController\).*?(?=    func fadeOut)/m]
abort 'FAIL: loading must stay above the full-screen presentation container until handoff finishes' unless hold.include?('view.layer.zPosition = 1') && attach&.include?('view.layer.zPosition = 0')
abort 'FAIL: pre-presentation loading failures must survive until the player appears' unless controller.include?('pendingStartupFailure = message') && controller.match?(/override func viewDidAppear.*pendingStartupFailure = nil.*showErrorAlertAndExit\(message: message\)/m)
seek_recovery = controller[/    private func handleRestoreSeekFailure\b.*?(?=\n    private func handleLoadFailure)/m]
abort 'FAIL: terminal seek recovery must be wired before plugin installation' unless seek_recovery &&
  controller.match?(/\.onRestoreSeekFailure = .*?handleRestoreSeekFailure\(isCurrent: isCurrent\).*?replacePlugins\(with: plugins\)/m)
abort 'FAIL: deferred seek recovery must flush on presentation and entrance handoff' unless
  controller.match?(/func adoptEntranceLoading\(\).*?entranceLoadingHost = nil\s+finishPendingSeekRecovery\(\)/m) &&
  controller.match?(/override func viewDidAppear.*?finishPendingSeekRecovery\(\)/m)
start = controller[/    override func playerDidStart\b.*?(?=\n    override func)/m]
abort 'FAIL: previous playback can dismiss next loading before installation' unless start&.include?('guard !isAwaitingPlaybackInstallation, !isStopping else { return }')
abort 'FAIL: startup loading must wait for entrance handoff, actual playback and a displayable first frame' unless start.include?('guard entranceLoadingHost == nil, isAwaitingFirstFrame, playerVC.isReadyForDisplay else { return }') && start.include?('guard playerVC.player === player, player.timeControlStatus == .playing else { return }') && start.include?('isAwaitingFirstFrame = false')
abort 'FAIL: startup must handle a player created after plugin installation' unless controller.include?('playerVC.observe(\\.player, options: [.initial, .new])') && controller.include?('controller.player?.observe(\\.timeControlStatus, options: [.initial, .new])') && controller.include?('playerVC.observe(\\.isReadyForDisplay, options: [.initial, .new])') && controller.include?('self?.observePlaybackStartup()') && controller.include?('self.view.bringSubviewToFront(loadingView)')
abort 'FAIL: loading handoff must reset on selection and allow installed playback' unless controller.include?('private var isAwaitingPlaybackInstallation = true') && controller.include?("private func handlePlayInfoChanged(_ info: PlayInfo) {\n        isAwaitingPlaybackInstallation = true") && controller.include?('self?.isAwaitingPlaybackInstallation = false')
success = controller[/case let \.success\(plugins\):(.*?)\n            \}/m, 1]
abort 'FAIL: keep one loading surface through AVKit startup' unless success&.include?('replacePlugins(with: plugins)') && !success.include?('loadingHost?.remove()') && !controller.include?('let overlay = playerContentOverlayView')
info = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoInfoPlugin.swift")
abort 'FAIL: title resize must only affect the matching playback title' unless info.include?('label.text == title, label.font.pointSize > 44') && info.include?('label.font = label.font.withSize(44)') && info.include?('resizePlaybackTitle(in: view)')
%w[loadingCoverView loadingIndicator].each { |old| abort "FAIL: legacy #{old}" if controller.include?(old) }
abort 'FAIL: preview/stopping exclusion or original cover fallback' unless controller.include?('if playMode != .preview, let overlay') && controller.include?('playMode != .preview, !isStopping') && controller.include?('image: initialCoverImage') && controller.include?('viewModel.currentPlayInfo.coverURL ?? data?.pic')
%w[playerDidStart stopAsyncWork].each do |name|
  method = controller[/    (?:override|private) func #{name}\b.*?(?=\n    (?:override|private) func)/m]
  removal = name == 'playerDidStart' ? 'loadingHost?.fadeOut()' : 'loadingHost?.remove()'
  abort "FAIL: #{name} cleanup" unless method && [removal, 'loadingHost = nil', 'initialCoverImage = nil'].all? { |text| method.include?(text) }
end
abort 'FAIL: original URL image or fallback identity path' unless source.include?('Image(uiImage: image)') && source.include?('CachedRemoteImage(url: state.url, contentMode: .scaleAspectFill)') && !source.include?('downsample')
abort 'FAIL: image bridge no longer cancels on replacement/teardown' unless bridge.include?('static func dismantleUIView') && bridge.scan('image.kf.cancelDownloadTask()').length >= 2
abort 'FAIL: loading geometry must use the full overlay, without hosting safe-area insets' unless source.include?('safeAreaRegions = []') && source.include?('.frame(width: geometry.size.width, height: geometry.size.height)')
['shadeView.alpha = expanded ? 0.48 : 0', 'blurView.effect = expanded ? UIBlurEffect(style: .dark) : nil', 'UIActivityIndicatorView(style: .large)', '.allowsHitTesting(false)', 'view.isUserInteractionEnabled = false', 'var responder: UIResponder? = overlay', 'owner.addChild(self)', 'didMove(toParent: owner)', 'willMove(toParent: nil)', 'removeFromParent()', 'cancelImages(in: view)', 'state.clear()'].each do |text|
  abort "FAIL: missing presentation/lifecycle contract #{text}" unless source.include?(text)
end

# Compile the actual production view/host; external image-library boundary is stubbed.
compile = <<~SWIFT
  import SwiftUI
  import UIKit
  let lessBigSornerRadius: CGFloat = 20
  struct CachedRemoteImage: UIViewRepresentable {
      let url: URL?
      var contentMode: UIView.ContentMode = .scaleAspectFit
      func makeUIView(context: Context) -> UIImageView { UIImageView() }
      func updateUIView(_ view: UIImageView, context: Context) {}
  }
  @MainActor struct ImageCancellation { func cancelDownloadTask() {} }
  extension UIImageView { var kf: ImageCancellation { ImageCancellation() } }
  #{source.sub("import Kingfisher\n", '')}
SWIFT
runtime = <<~SWIFT
  import Foundation
  import Combine
  typealias UIImage = NSObject
  #{state}
  @MainActor func check() {
      let state = PlayerLoadingState()
      assert(state.showsIndicator)
      state.showsIndicator = false
      assert(!state.showsIndicator)
      let firstURL = URL(string: "https://example.invalid/first")!
      let nextURL = URL(string: "https://example.invalid/next")!
      weak var cover: UIImage?
      do {
          let image = UIImage()
          cover = image
          state.show(image: image, url: firstURL)
          assert(state.image === image, "must reuse exact initial UIImage")
      }
      assert(cover != nil)
      state.show(url: nextURL)
      assert(cover == nil && state.image == nil && state.url == nextURL, "switch must release initial cover and update URL")
      weak var finalCover: UIImage?
      do {
          let image = UIImage()
          finalCover = image
          state.show(image: image, url: firstURL)
      }
      state.clear()
      assert(finalCover == nil && state.image == nil && state.url == nil, "cleanup must release cover and URL")
      state.clear()
      state.show(url: nextURL)
      assert(state.url == nextURL, "next episode can show loading again after cleanup")
      print("PASS: production state image identity, episode replacement, cleanup release and reuse")
  }
  check()

  @MainActor final class RecoveryProbe {
      enum Mode { case regular, feedFlow, preview }
      struct View { var window: Int? }
      struct Item { enum Status { case readyToPlay, failed }; var status = Status.readyToPlay }
      final class AVPlayer {
          enum Status { case paused, waitingToPlayAtSpecifiedRate, playing }
          var currentItem: Item? = Item()
          var timeControlStatus = Status.paused
      }
      struct PlayerController { var showsPlaybackControls = false; var isReadyForDisplay = true; var player: AVPlayer? = AVPlayer() }
      final class LoadingHost {
          var removed = false
          func remove() { removed = true }
          func fadeOut() { removed = true }
      }
      struct UIAlertController {
          enum Style { case alert }
          init(title: String, message: String, preferredStyle: Style) {}
          func addAction(_ action: UIAlertAction) {}
      }
      struct UIAlertAction {
          enum Style { case `default` }
          init(title: String, style: Style) {}
      }
      var playMode = Mode.regular, view = View(), playerVC = PlayerController()
      var pendingSeekRecovery: (() -> Bool)?
      var entranceLoadingHost: LoadingHost?, loadingHost: LoadingHost? = LoadingHost()
      var initialCoverImage: UIImage? = UIImage()
      var isStopping = false, isBeingDismissed = false, isAwaitingPlaybackInstallation = false
      var isViewLoaded = true, isAwaitingFirstFrame = true
      var presentedViewController: UIAlertController?
      var loadFailures = 0, presentations = 0, terminalErrors = 0
      var onPlaybackStarted: (() -> Void)?
      func handleLoadFailure(message: String) { loadFailures += 1 }
      func showErrorAlertAndExit(message: String) { terminalErrors += 1 }
      func present(_ alert: UIAlertController, animated: Bool) { presentations += 1 }
      #{seek_recovery}
      #{start.sub('override ', '')}

      static func check() {
          let regular = RecoveryProbe()
          let cover = regular.loadingHost!
          regular.entranceLoadingHost = cover
          regular.handleRestoreSeekFailure { true }
          assert(regular.pendingSeekRecovery != nil && !cover.removed && regular.presentations == 0)
          regular.view.window = 1
          regular.finishPendingSeekRecovery()
          assert(!cover.removed, "entrance cover cannot be removed before handoff")
          regular.entranceLoadingHost = nil
          regular.finishPendingSeekRecovery()
          regular.finishPendingSeekRecovery()
          assert(cover.removed && regular.loadingHost == nil && regular.initialCoverImage == nil)
          assert(!regular.isAwaitingFirstFrame && regular.playerVC.showsPlaybackControls)
          assert(regular.pendingSeekRecovery == nil && regular.presentations == 1 && regular.loadFailures == 0)

          let waiting = RecoveryProbe()
          waiting.view.window = 1
          waiting.entranceLoadingHost = waiting.loadingHost
          let waitingPlayer = waiting.playerVC.player!
          waitingPlayer.timeControlStatus = .waitingToPlayAtSpecifiedRate
          waiting.handleRestoreSeekFailure { true }
          waiting.playerDidStart(player: waitingPlayer)
          assert(waiting.pendingSeekRecovery != nil, "a rate callback during buffering must not discard deferred recovery")
          waiting.entranceLoadingHost = nil
          waiting.finishPendingSeekRecovery()
          assert(waiting.loadingHost == nil && waiting.playerVC.showsPlaybackControls && !waiting.isAwaitingFirstFrame)
          assert(waiting.presentations == 0 && waiting.playerVC.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                 "a newer playback request must not be interrupted by a recovery modal")

          let playing = RecoveryProbe()
          playing.view.window = 1
          playing.entranceLoadingHost = playing.loadingHost
          let currentPlayer = playing.playerVC.player!
          playing.handleRestoreSeekFailure { true }
          currentPlayer.timeControlStatus = .playing
          playing.playerDidStart(player: currentPlayer)
          assert(playing.pendingSeekRecovery == nil && playing.loadingHost?.removed == false)
          playing.entranceLoadingHost = nil
          playing.finishPendingSeekRecovery()
          playing.playerDidStart(player: currentPlayer)
          assert(playing.loadingHost == nil && playing.presentations == 0, "real playback owns first-frame cleanup")

          let newer = RecoveryProbe()
          var current = true
          newer.handleRestoreSeekFailure { current }
          current = false
          newer.view.window = 1
          newer.finishPendingSeekRecovery()
          assert(newer.pendingSeekRecovery == nil && newer.presentations == 0)
          assert(newer.loadingHost?.removed == false && !newer.playerVC.showsPlaybackControls)

          let feed = RecoveryProbe()
          feed.playMode = .feedFlow
          feed.view.window = 1
          feed.handleRestoreSeekFailure { true }
          assert(feed.playerVC.showsPlaybackControls && feed.presentations == 1 && feed.loadFailures == 0)
          feed.playerVC.player?.currentItem?.status = .failed
          feed.handleRestoreSeekFailure { true }
          assert(feed.presentations == 1 && feed.terminalErrors == 0, "the feed already owns hard item failure")

          let hardFailure = RecoveryProbe()
          hardFailure.view.window = 1
          hardFailure.playerVC.player?.currentItem?.status = .failed
          hardFailure.handleRestoreSeekFailure { true }
          assert(hardFailure.loadingHost == nil && hardFailure.terminalErrors == 1 && hardFailure.presentations == 0)

          let preview = RecoveryProbe()
          preview.playMode = .preview
          preview.handleRestoreSeekFailure { false }
          assert(preview.loadFailures == 0)
          preview.playerVC.player?.timeControlStatus = .waitingToPlayAtSpecifiedRate
          preview.handleRestoreSeekFailure { true }
          assert(preview.loadFailures == 1 && preview.presentations == 0 && !preview.playerVC.showsPlaybackControls)
          print("PASS: terminal seek recovery releases loading after handoff, leaves manual controls, and rejects stale failures")
      }
  }
  RecoveryProbe.check()
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-player-loading-') do |dir|
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, 'xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library',
                                 '-sdk', sdk.strip, '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', "#{dir}/tv-cache",
                                 '-c', '-o', "#{dir}/check.o", '-', stdin_data: compile)
  abort output unless status.success?
  puts 'PASS: production SwiftUI loading view/containment host compile under Swift 6'
  output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', "#{dir}/host-cache", '-', stdin_data: runtime)
  puts output
  abort 'FAIL: production loading state contracts' unless status.success?
end
puts 'PASS: static preview, original-image, appearance, cancellation and containment contracts'
puts 'NOTE: standalone compile/state fixture, not app build, simulator, focus/network acceptance or memory measurement'
