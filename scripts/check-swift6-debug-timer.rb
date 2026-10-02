require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Player/Plugins/DebugPlugin.swift")
timer = source[/debugTimer = Timer\.scheduledTimer.*?\n        }/m]
guard = source[/guard !debugEnable else \{ return \}/]
cleanup = source[/isolated deinit \{.*?\n    }/m]
abort 'FAIL: debug timer boundaries missing' unless timer && guard && cleanup
swift = <<~SWIFT
  import Foundation
  @MainActor final class Label { var text: String? }
  @MainActor final class Probe {
      var debugTimer: Timer?
      var debugView: Label? = Label()
      var ticks = 0
      var debugEnable: Bool { debugTimer?.isValid ?? false }
      func fetchDebugInfo() -> String { ticks += 1; return "tick" }
      func start() { #{guard}; #{timer} }
      func stop() { debugTimer?.invalidate(); debugTimer = nil }
      #{cleanup}
  }
  var probe: Probe? = Probe()
  probe!.start()
  let original = probe!.debugTimer
  probe!.start()
  assert(original === probe!.debugTimer)
  RunLoop.current.run(until: Date().addingTimeInterval(1.2))
  assert(probe!.ticks == 1 && probe!.debugView?.text == "tick")
  probe!.stop()
  assert(original?.isValid == false)
  probe!.start()
  let last = probe!.debugTimer
  weak var released = probe
  probe = nil
  assert(released == nil && last?.isValid == false)
  print("PASS: actual Swift 6 debug timer callback, duplicate-start guard, stop and isolated teardown")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: debug timer concurrency regression' unless status.success?
