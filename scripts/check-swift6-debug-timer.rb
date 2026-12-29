require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Player/Plugins/DebugPlugin.swift")
timer = source[/debugTimer = Timer\.scheduledTimer.*?\n        }/m]
guard = source[/guard !debugEnable else \{ return \}/]
cleanup = source[/isolated deinit \{.*?\n    }/m]
stop = source[/    private func stopDebug\(\).*?\n    }/m]
abort 'FAIL: debug timer boundaries missing' unless timer && guard && cleanup && stop
network = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoPlayPlugin.swift")
network_start = network[/    private func startNetworkLogging\(\).*?\n    }/m]
network_stop = network[/    private func stopNetworkLogging\(\).*?\n    }/m]
network_cleanup = network[/    isolated deinit \{.*?\n    }/m] or abort 'FAIL: network timer teardown isolation missing'
swift = <<~SWIFT
  import Foundation
  @MainActor final class NetworkProbe {
      class Delegate { func cancelMediaTransport() {} }
      var loadTask: Task<Void, Never>?, startTask: Task<Void, Never>?
      var playerDelegate: Delegate?
      var networkLogTimer: Timer?
      let networkLogInterval: TimeInterval = 0.02
      var lastNetworkLogAt: TimeInterval?
      var ticks = 0
      func logNetworkStatus() { assert(Thread.isMainThread); ticks += 1 }
      #{network_start}
      #{network_stop}
      #{network_cleanup}
      func check() {
          startNetworkLogging()
          let original = networkLogTimer
          startNetworkLogging()
          assert(original === networkLogTimer)
          RunLoop.current.run(until: Date().addingTimeInterval(0.08))
          assert(ticks > 0)
          stopNetworkLogging()
          let stopped = ticks
          RunLoop.current.run(until: Date().addingTimeInterval(0.04))
          assert(ticks == stopped && original?.isValid == false)
      }
  }
  let networkProbe = NetworkProbe()
  networkProbe.check()
  @MainActor final class DisplayState { var text = "" }
  @MainActor final class OverlayView { var isHidden = false }
  @MainActor final class Host { let view = OverlayView() }
  @MainActor final class Probe {
      var debugTimer: Timer?
      let displayState = DisplayState()
      var debugHost: Host? = Host()
      var ticks = 0
      var debugEnable: Bool { debugTimer?.isValid ?? false }
      func fetchDebugInfo() -> String { ticks += 1; return "tick" }
      func start() { #{guard}; #{timer} }
      #{stop}
      func stop() { stopDebug() }
      func removeDebugOverlay() { debugHost = nil }
      #{cleanup}
  }
  var probe: Probe? = Probe()
  probe!.start()
  let original = probe!.debugTimer
  probe!.start()
  assert(original === probe!.debugTimer)
  RunLoop.current.run(until: Date().addingTimeInterval(1.2))
  assert(probe!.ticks == 1 && probe!.displayState.text == "tick")
  probe!.stop()
  assert(original?.isValid == false && probe!.debugHost?.view.isHidden == true)
  let stopped = probe!.ticks
  RunLoop.current.run(until: Date().addingTimeInterval(1.1))
  assert(probe!.ticks == stopped)
  probe!.start()
  let last = probe!.debugTimer
  weak var released = probe
  weak var releasedHost = probe!.debugHost
  probe = nil
  assert(released == nil && releasedHost == nil && last?.isValid == false)
  print("PASS: actual Swift 6 debug timer callback, duplicate-start guard, stop and isolated teardown")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: debug timer concurrency regression' unless status.success?
