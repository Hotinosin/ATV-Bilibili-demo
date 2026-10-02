require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Vendor/DanmakuKit/DanmakuAsyncLayer.swift")
sentinel = source[/final class Sentinel: Sendable \{.*?\n\}/m]
abort 'FAIL: synchronized drawing generation is missing' unless sentinel
swift = <<~SWIFT
  import Foundation
  import Synchronization
  #{sentinel}
  let sentinel = Sentinel()
  let first = sentinel.getValue()
  DispatchQueue.concurrentPerform(iterations: 10000) { _ in
      sentinel.increase()
      _ = sentinel.getValue()
  }
  assert(sentinel.getValue() == first + 10000)
  assert(first != sentinel.getValue())
  print("PASS: Swift 6 drawing cancellation generation and 10000 concurrent increments")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: danmaku drawing cancellation regression' unless status.success?
