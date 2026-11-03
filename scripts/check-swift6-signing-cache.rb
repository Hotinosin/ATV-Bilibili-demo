require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest+WbiSign.swift")
keys = source[/    final class WbiKeysCache:.*?\n    }/m]
abort 'FAIL: synchronized signing caches missing' unless keys
swift = <<~SWIFT
  import Foundation
  import Synchronization
  #{keys}
  enum WebRequest {
      struct Cache { func clear() {} }
      static let keyRefresh = Cache(), webRefresh = Cache()
  }
  let cache = WbiKeysCache.shared
  cache.clear()
  assert(cache.snapshot.imgKey == nil && cache.snapshot.subKey == nil && cache.snapshot.lastUpdate == nil)
  DispatchQueue.concurrentPerform(iterations: 10000) { index in
      if index % 7 == 0 {
          cache.clear()
      } else {
          let value = String(index)
          cache.update(imgKey: value, subKey: value, version: cache.snapshot.version)
      }
      let value = cache.snapshot
      assert(value.imgKey == value.subKey)
      assert((value.imgKey == nil) == (value.lastUpdate == nil))
  }
  cache.update(imgKey: "image", subKey: "sub", version: cache.snapshot.version)
  let frozen = cache.snapshot
  cache.clear()
  assert(frozen.imgKey == "image" && frozen.subKey == "sub" && frozen.lastUpdate != nil)
  print("PASS: actual Swift 6 signing caches, 10000 concurrent updates/clears and coherent snapshots")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: signing cache concurrency regression' unless status.success?
