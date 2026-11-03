require 'open3'

root = File.expand_path('..', __dir__)
feed = File.read("#{root}/BilibiliLive/Component/Feed/FeedGridState.swift")
body = feed[/        let additions = uniqueItems.*?\n        if displayData.count/m]
unique = feed[/    private func uniqueItems.*?(?=    private func rebuildRanks)/m]
abort 'FAIL: incremental deduplication is missing' unless body && unique
body = body.sub(/\n        if displayData.count\z/, '')
swift = <<~SWIFT
  typealias DisplayData = Int
  struct AnyDispplayData: Hashable {
      let data: Int
  }
  func uiKey(for item: AnyDispplayData) -> AnyDispplayData { item }
  #{unique.sub('private func', 'func').gsub('any DisplayData', 'DisplayData')}
  var items = [1, 2].map { AnyDispplayData(data: $0) }
  let displayData = [2, 3, 3, 4]
  let replacing = false
  var finished = false
  var isLoading = true
  func resetAfterReplacement() {}
  #{body}
  assert(items.map { $0.data } == [1, 2, 3, 4])
  print("PASS: existing and intra-page duplicates removed in stable order")
SWIFT
output, status = Open3.capture2e('swift', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: deduplication regression' unless status.success?

request = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
token = request[/final class RequestCancellation:.*?\n}\n/m]
abort 'FAIL: request cancellation token missing' unless token
swift = <<~SWIFT
  import Foundation
  import Synchronization
  #{token}
  let calls = Mutex(0)
  let beforeInstall = RequestCancellation()
  beforeInstall.cancel()
  beforeInstall.install { calls.withLock { $0 += 1 } }
  assert(calls.withLock { $0 } == 1 && beforeInstall.isCancelled)
  let afterInstall = RequestCancellation()
  afterInstall.install { calls.withLock { $0 += 1 } }
  afterInstall.cancel()
  afterInstall.cancel()
  assert(calls.withLock { $0 } == 2)
  let completed = RequestCancellation()
  completed.install { calls.withLock { $0 += 1 } }
  completed.finish()
  completed.cancel()
  assert(calls.withLock { $0 } == 2)
  let synchronousCompletion = RequestCancellation()
  synchronousCompletion.finish()
  synchronousCompletion.install { calls.withLock { $0 += 1 } }
  synchronousCompletion.cancel()
  assert(calls.withLock { $0 } == 2)
  for _ in 0..<1000 {
      let token = RequestCancellation()
      let count = Mutex(0)
      DispatchQueue.concurrentPerform(iterations: 2) { index in
          if index == 0 {
              token.install {
                  count.withLock { $0 += 1 }
              }
          } else {
              token.cancel()
          }
      }
      assert(count.withLock { $0 } == 1)
  }
  print("PASS: cancellation before/after installation, repeated cancellation and 1000 races")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: cancellation regression' unless status.success?

chapters = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoInfoPlugin.swift")
scheduling = chapters[/await withTaskGroup\(of: \(Int, Data\?\).self\) \{ group in.*?group.addTask \{/m]
abort 'FAIL: chapter task scheduling missing' unless scheduling
swift = <<~SWIFT
  import Foundation
  actor Counts {
      var active = 0
      var peak = 0
      var completed = 0
      func start() { active += 1; peak = max(peak, active) }
      func stop() { active -= 1; completed += 1 }
      func verify() { assert(peak <= 3 && completed == 20 && active == 0) }
  }
  let counts = Counts()
  let viewPoints = Array(0..<20)
  struct Chapter { var imageData: Data? }
  var chapters = Array(repeating: Chapter(), count: viewPoints.count)
  #{scheduling}
      _ = viewPoint
      await counts.start()
      try? await Task.sleep(nanoseconds: 1_000_000)
      await counts.stop()
      return (index, Data([UInt8(index)]))
      }
    }
    for await (index, data) in group {
      chapters[index].imageData = data
    }
  }
  await counts.verify()
  assert(chapters.enumerated().allSatisfy { $0.element.imageData == Data([UInt8($0.offset)]) })
  print("PASS: all 20 chapters processed with at most three active tasks")
SWIFT
output, status = Open3.capture2e('swift', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: chapter concurrency regression' unless status.success?
