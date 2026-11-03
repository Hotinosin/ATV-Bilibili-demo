require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Player/Plugins/SpeedChangerPlugin.swift")
def check(name, passed)
  abort "FAIL: #{name}" unless passed
  puts "PASS: #{name}"
end

view = source[/private struct SpeedNotificationView: View \{.*?\n\}/m]
check('production SwiftUI view exists without UILabel', view && !source.include?('UILabel'))
output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-typecheck', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: "import SwiftUI\n#{view}\n")
puts output unless output.empty?
check('production SwiftUI view typechecks against local macOS SDK (not tvOS app build)', status.success?)

checks = {
  'original text appearance' => ['.system(size: 26)', '.foregroundStyle(.white)', '.multilineTextAlignment(.center)', '.frame(width: 300, height: 60)', '.black.opacity(0.3)', 'RoundedRectangle(cornerRadius: 10)'].all? { |s| view.include?(s) },
  'centered fixed-size noninteractive host' => ['make.center.equalToSuperview()', 'make.width.equalTo(300)', 'make.height.equalTo(60)', 'host.view.isUserInteractionEnabled = false', '.allowsHitTesting(false)', 'player.speedNotification'].all? { |s| source.include?(s) },
  'public responder owner and ordered containment' => source.include?('responder = current.next') && source.match?(/owner.addChild\(host\).*container.addSubview\(host.view\).*host.didMove\(toParent: owner\)/m),
  'one notification per plugin, non-default speed only' => source.match?(/guard !hasShownSpeedNotification else \{ return \}\s*hasShownSpeedNotification = true.*?guard currentPlaySpeed != .default else \{ return \}/m),
  'one-second weak fade without asyncAfter' => source.match?(/UIView.animate\(withDuration: 1.0\) \{ \[weak self\]/) && !source.include?('asyncAfter'),
  'ordered host teardown' => source.match?(/notifyHost\?.willMove\(toParent: nil\).*notifyHost\?.view.removeFromSuperview\(\).*notifyHost\?.removeFromParent\(\).*notifyHost = nil/m)
}
checks.each { |name, passed| check(name, passed) }

schedule = source[/    private func scheduleNotificationRemoval\(\).*?\n    }/m]
remove = source[/    private func removeNotification\(\).*?\n    }/m]
cleanup = source[/    func playerWillCleanUp\(playerVC: AVPlayerViewController\).*?\n    }/m]
cleanup = cleanup&.sub('func playerWillCleanUp(playerVC: AVPlayerViewController)', 'func cleanup()')
teardown = source[/    isolated deinit \{.*?\n    }/m]
check('extract production task and lifecycle methods', schedule && remove && cleanup && teardown)

# Only UIKit boundaries are stubbed; task sleeps, cancellation, cleanup and deinit
# below are copied verbatim from production. No app or simulator is launched.
swift = <<~SWIFT
  import Foundation
  @MainActor final class HostView { func removeFromSuperview() {} }
  @MainActor final class Host {
      let view = HostView()
      func willMove(toParent: Int?) {}
      func removeFromParent() {}
  }
  @MainActor final class Probe {
      var notificationTask: Task<Void, Never>?
      var notifyHost: Host? = Host()
      var containerView: Int? = 1
      var player: Int? = 1
      var playerVC: Int? = 1
      var fades = 0
      func fadeOutNotifyView() { fades += 1 }
      func start() { scheduleNotificationRemoval() }
      #{schedule}
      #{remove}
      #{cleanup}
      #{teardown}
  }
  let normal = Probe()
  normal.start()
  try await Task.sleep(for: .seconds(1.8))
  assert(normal.fades == 0 && normal.notifyHost != nil)
  try await Task.sleep(for: .seconds(0.4))
  assert(normal.fades == 1 && normal.notifyHost != nil)
  try await Task.sleep(for: .seconds(1.1))
  assert(normal.notifyHost == nil && normal.notificationTask == nil)
  var waiting: Probe? = Probe()
  waiting!.start()
  weak var weakWaiting = waiting
  weak var waitingHost = waiting!.notifyHost
  let cancelledWait = waiting!.notificationTask!
  waiting = nil
  assert(weakWaiting == nil && waitingHost == nil && cancelledWait.isCancelled)
  await cancelledWait.value
  var fading: Probe? = Probe()
  fading!.start()
  try await Task.sleep(for: .seconds(2.2))
  assert(fading!.fades == 1)
  weak var weakFading = fading
  weak var fadingHost = fading!.notifyHost
  let cancelledFade = fading!.notificationTask!
  fading = nil
  assert(weakFading == nil && fadingHost == nil && cancelledFade.isCancelled)
  await cancelledFade.value
  let exiting = Probe()
  exiting.start()
  let exitTask = exiting.notificationTask!
  exiting.cleanup()
  assert(exitTask.isCancelled && exiting.notificationTask == nil && exiting.notifyHost == nil)
  await exitTask.value
  assert(exiting.fades == 0 && exiting.containerView == nil && exiting.playerVC == nil)
  print("PASS: production 2s/1s task, release during wait/fade, cleanup cancellation and isolated deinit")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
check('production lifecycle probe', status.success?)
puts 'LIMIT: local View typecheck and stubbed UIKit boundaries do not validate tvOS rendering, animation or AVKit containment at runtime.'
