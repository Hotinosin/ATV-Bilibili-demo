require 'open3'

root = File.expand_path('..', __dir__)
bridge = File.read("#{root}/BilibiliLive/Extensions/MainActor+Safe.swift")
delay = File.read("#{root}/BilibiliLive/Utils/Utils.swift")[/public func BLAfter\(.*?\n}/m]
abort 'FAIL: delayed UI callback missing' unless delay
protocol_source = File.read("#{root}/BilibiliLive/Component/BLTabBarContentVCProtocol.swift")[/@MainActor\nprotocol BLTabBarContentVCProtocol \{.*?\n}/m]
abort 'FAIL: UI refresh protocol isolation missing' unless protocol_source
swift = <<~SWIFT
  import Foundation
  #{bridge}
  #{delay}
  #{protocol_source}
  @MainActor final class RefreshProbe: BLTabBarContentVCProtocol {
      var count = 0
      func reloadData() { count += 1 }
  }
  let refresh = RefreshProbe()
  let content: any BLTabBarContentVCProtocol = refresh
  content.reloadData()
  assert(refresh.count == 1)
  @MainActor final class Probe { var count = 0 }
  let probe = Probe()
  MainActor.callSafely { assert(Thread.isMainThread); probe.count += 1 }
  assert(probe.count == 1)
  await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.global().async {
          MainActor.callSafely {
              assert(Thread.isMainThread)
              probe.count += 1
              continuation.resume()
          }
      }
  }
  assert(probe.count == 2)
  await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.global().async {
          BLAfter(afterTime: 0.01) {
              assert(Thread.isMainThread)
              probe.count += 1
              continuation.resume()
          }
      }
  }
  assert(probe.count == 3)
  print("PASS: actual Swift 6 UI dispatch, immediate main-actor call and background/delayed handoffs")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: UI dispatch concurrency regression' unless status.success?
