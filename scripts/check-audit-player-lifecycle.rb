require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
common = File.read("#{root}/BilibiliLive/Component/Player/CommonPlayerViewController.swift")
video = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewController.swift")
info = File.read("#{root}/BilibiliLive/Component/Video/Plugins/VideoPlayerInfoTabsPlugin.swift")
live = File.read("#{root}/BilibiliLive/Module/Live/LivePlayerViewController.swift")
live_model = File.read("#{root}/BilibiliLive/Module/Live/LivePlayerViewModel.swift")
def block(source, signature)
  start = source.index(signature) or abort "FAIL: missing #{signature}"
  opening = source.index('{', start)
  depth = 1
  ending = opening + 1
  while depth > 0
    depth += 1 if source[ending] == '{'
    depth -= 1 if source[ending] == '}'
    ending += 1
  end
  source[start...ending]
end

# UIKit/AVKit are replaced at the boundary; lifecycle decisions and dispatch are production code.
predicate = block(common, 'var shouldEndPlayback: Bool')
disappear = block(common, 'override func viewDidDisappear')
stop = block(common, 'func stopPlayback()')
cleanup = block(common, 'private func cleanUpPlayerOnExit')
pip_stop = block(common, 'func playerViewControllerDidStopPictureInPicture')
pip_failure = block(common, 'func playerViewController(_ playerViewController: AVPlayerViewController, failedToStartPictureInPictureWithError')
video_stop = block(video, 'override func stopPlayback()')
async_stop = block(video, 'private func stopAsyncWork()')
abort 'FAIL: subclass must not independently stop on disappearance' if video.include?('override func viewDidDisappear')
abort 'FAIL: queued load result can resurrect stopped playback' unless video.include?('guard self?.isStopping == false else { return }')
abort 'FAIL: live must not stop independently on disappearance' if live.match?(/override func view(?:Will|Did)Disappear/)
swift = <<~SWIFT
  import Foundation
  class AVPlayerViewController: Equatable {
      static func == (a: AVPlayerViewController, b: AVPlayerViewController) -> Bool { a === b }
      var player: Player? = Player()
      var customInfoViewControllers = [InfoController]()
  }
  class InfoController {}
  func sortedVideoInfoControllers(_ controllers: [InfoController]) -> [InfoController] { controllers }
  class Player { func pause() {} ; func replaceCurrentItem(with: Int?) {} }
  class Observation { func invalidate() {} }
  @MainActor class Plugin {
      let commentsInfoViewController = InfoController(), actionInfoViewController = InfoController()
      weak var playerVC: AVPlayerViewController?
      #{block(info, 'func playerDidLoad(playerVC:')}
      #{block(info, 'func playerDidDismiss(playerVC:')}
      #{block(info, 'func playerWillCleanUp(playerVC:')}
      #{block(info, 'private func removeCustomInfoViewControllers()')}
  }
  @MainActor class Base { func viewDidDisappear(_ animated: Bool) {} }
  class Common: Base {
      let playerVC = AVPlayerViewController()
      var isBeingDismissed = false, isMovingFromParent = false
      var navigationController: Common?
      var isRestoringFromPip = false, hasStoppedPlayback = false
      var activePlugins = [Plugin]()
      var observations = [Observation]()
      var cleanupCount = 0
      var dismissNotifications = 0
      @MainActor class PipRecorder { static let shared = PipRecorder(); var playingPipViewController = [Common]() }
      func cleanUpObserver() {}
      func removeAllPlugins() {
          cleanupCount += 1
          activePlugins.forEach { $0.playerWillCleanUp(playerVC: playerVC) }
          activePlugins.removeAll()
      }
      #{predicate}
      #{disappear}
      #{stop}
      #{cleanup.sub('activePlugins.forEach { $0.playerDidDismiss(playerVC: playerVC) }', 'dismissNotifications += 1; activePlugins.forEach { $0.playerDidDismiss(playerVC: playerVC) }')}
      #{pip_stop}
      #{pip_failure}
  }
  class Video: Common {
      var isStopping = false, dismissals = 0
      var startupObservations = [Observation]()
      var startupStatusObservation: Observation?
      class LoadingHost { func remove() {} }
      var loadingHost: LoadingHost?, initialCoverImage: Int?
      var neighborPreloadTask: Task<Void, Never>?
      var cancelable = [1]
      actor Warmup { func cancelAll() {} }
      var mediaWarmupManager: Warmup?
      enum Mode { case feedFlow, regular }
      var playMode = Mode.feedFlow
      class Model { var currentPlayInfo = 42; var cancellations = 0; func cancelLoading() { cancellations += 1 } }
      let viewModel = Model()
      var onDismissWithPlayInfo: ((Int) -> Void)?
      #{async_stop}
      #{video_stop}
  }
  @MainActor func make() -> (Video, Plugin) {
      let video = Video(), plugin = Plugin()
      video.activePlugins = [plugin]
      plugin.playerDidLoad(playerVC: video.playerVC)
      video.onDismissWithPlayInfo = { [weak video] info in assert(info == 42); video?.dismissals += 1 }
      return (video, plugin)
  }
  @MainActor class LiveModel {
      var stopped = false
      var loadTask: Task<Void, Never>?, retryTask: Task<Void, Never>?
      class Provider { var stops = 0; func stop() { stops += 1 } }
      var danMuProvider: Provider? = Provider()
      var onPluginReady: (() -> Void)? = {}
      var onError: (() -> Void)? = {}
      #{block(live_model, 'func stop()')}
  }
  class Live: Common {
      var viewModel: LiveModel? = LiveModel()
      #{block(live, 'override func stopPlayback()')}
  }
  @MainActor func assertLiveRunning(_ live: Live) {
      let model = live.viewModel!
      assert(!model.stopped && model.danMuProvider?.stops == 0)
      assert(model.onPluginReady != nil && model.onError != nil && live.playerVC.player != nil)
  }
  @MainActor func assertLiveStoppedOnce(_ live: Live) {
      let model = live.viewModel!
      assert(model.stopped && model.danMuProvider?.stops == 1)
      assert(model.onPluginReady == nil && model.onError == nil)
      assert(live.playerVC.player == nil && live.cleanupCount == 1)
  }
  let live = Live()
  live.viewDidDisappear(false)
  assertLiveRunning(live)
  live.isBeingDismissed = true
  Common.PipRecorder.shared.playingPipViewController = [live]
  live.viewDidDisappear(false)
  assertLiveRunning(live)
  live.isRestoringFromPip = true
  live.playerViewControllerDidStopPictureInPicture(live.playerVC)
  assertLiveRunning(live)
  Common.PipRecorder.shared.playingPipViewController = [live]
  live.playerViewControllerDidStopPictureInPicture(live.playerVC)
  live.stopPlayback()
  live.viewModel?.stop() // Controller/model deinit fallback.
  assertLiveStoppedOnce(live)
  for reason in 0..<3 {
      let live = Live()
      if reason == 0 { live.isBeingDismissed = true }
      if reason == 1 { live.isMovingFromParent = true }
      if reason == 2 { live.navigationController = Common(); live.navigationController?.isBeingDismissed = true }
      live.viewDidDisappear(false)
      live.stopPlayback()
      live.viewModel?.stop()
      assertLiveStoppedOnce(live)
  }
  print("PASS: live production stop preserves PiP callbacks/danmaku; PiP close and real exits clean up once")
  let (temporary, _) = make()
  temporary.viewDidDisappear(false)
  assert(!temporary.isStopping && temporary.activePlugins.count == 1 && temporary.dismissNotifications == 0)
  assert(temporary.cancelable.count == 1 && temporary.playerVC.customInfoViewControllers.count == 2)
  let (pip, _) = make()
  pip.isBeingDismissed = true
  Common.PipRecorder.shared.playingPipViewController = [pip]
  pip.viewDidDisappear(false)
  assert(!pip.isStopping && pip.playerVC.player != nil && pip.dismissNotifications == 0)
  assert(pip.cancelable.count == 1 && pip.playerVC.customInfoViewControllers.count == 2)
  pip.isRestoringFromPip = true
  pip.playerViewControllerDidStopPictureInPicture(pip.playerVC)
  assert(!pip.isStopping && pip.activePlugins.count == 1)
  assert(pip.cancelable.count == 1 && pip.playerVC.customInfoViewControllers.count == 2)
  pip.isBeingDismissed = false
  pip.viewDidDisappear(false)
  assert(!pip.isStopping)
  Common.PipRecorder.shared.playingPipViewController = [pip]
  pip.playerViewControllerDidStopPictureInPicture(pip.playerVC)
  pip.stopPlayback()
  assert(pip.isStopping && pip.viewModel.cancellations == 1 && pip.dismissals == 1)
  assert(pip.dismissNotifications == 1 && pip.cleanupCount == 1 && pip.playerVC.player == nil)
  assert(pip.cancelable.isEmpty && pip.playerVC.customInfoViewControllers.isEmpty)
  for reason in 0..<3 {
      let (video, _) = make()
      if reason == 0 { video.isBeingDismissed = true }
      if reason == 1 { video.isMovingFromParent = true }
      if reason == 2 { video.navigationController = Common(); video.navigationController?.isBeingDismissed = true }
      video.viewDidDisappear(false)
      video.stopPlayback()
      assert(video.isStopping && video.viewModel.cancellations == 1 && video.dismissals == 1 && video.dismissNotifications == 1)
  }
  for dismissed in [false, true] {
      let (video, _) = make()
      video.isBeingDismissed = dismissed
      Common.PipRecorder.shared.playingPipViewController = [video]
      video.playerViewController(video.playerVC, failedToStartPictureInPictureWithError: NSError(domain: "test", code: 1))
      assert(Common.PipRecorder.shared.playingPipViewController.isEmpty && video.isStopping == dismissed)
  }
  print("PASS: production lifecycle preserves temporary/PiP state; real dismiss, parent removal and PiP close stop once")
SWIFT
Dir.mktmpdir('atv-audit-player-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  abort output unless status.success?
  puts output
end
