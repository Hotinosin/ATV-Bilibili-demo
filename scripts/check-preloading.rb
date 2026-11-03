require 'open3'

root = File.expand_path('..', __dir__)
media = File.read("#{root}/BilibiliLive/Component/Video/PlayerMediaWarmup.swift")
context = File.read("#{root}/BilibiliLive/Component/Video/PlayContextCache.swift")
methods = [media, context].map { |source| source[/    func preload\(.*?\n    }/m] }
abort 'FAIL: preload methods missing' if methods.any?(&:nil?)
abort 'FAIL: preload admission is missing' unless methods.all? { |body| body.include?('!isPreloading') }

swift = <<~SWIFT
  import Foundation
  struct PlayInfo { let aid: Int }
  enum PlayContextMode { case regular }
  actor Gate {
      var ids = [Int]()
      var blocked = true
      var waiting = [CheckedContinuation<Void, Never>]()
      var observers = [(Int, CheckedContinuation<Void, Never>)]()
      func load(_ id: Int) async -> Int {
          ids.append(id)
          for (count, observer) in observers where ids.count >= count { observer.resume() }
          observers.removeAll { ids.count >= $0.0 }
          if blocked { await withCheckedContinuation { waiting.append($0) } }
          return id
      }
      func waitForStarts(_ count: Int) async {
          if ids.count < count { await withCheckedContinuation { observers.append((count, $0)) } }
      }
      func release() {
          blocked = false
          waiting.forEach { $0.resume() }
          waiting.removeAll()
      }
      func verify(_ expected: [Int]) { assert(ids == expected, "unexpected loads: \\(ids)") }
  }
  actor MediaProbe {
      var isPreloading = false
      let gate = Gate()
      #{methods[0]}
      func preparedMedia(for info: PlayInfo, warmSegments: Bool = false) async throws -> Int {
          if info.aid == 5 { throw NSError(domain: "test", code: 5) }
          return await gate.load(info.aid)
      }
  }
  actor ContextProbe {
      var isPreloading = false
      let gate = Gate()
      #{methods[1]}
      func context(for info: PlayInfo, mode: PlayContextMode) async throws -> Int {
          if info.aid == 5 { throw NSError(domain: "test", code: 5) }
          return await gate.load(info.aid)
      }
  }
  let media = MediaProbe()
  let background = Task { await media.preload(playInfo: PlayInfo(aid: 1)) }
  await media.gate.waitForStarts(1)
  await media.preload(playInfo: PlayInfo(aid: 2))
  let foreground = Task { try await media.preparedMedia(for: PlayInfo(aid: 3)) }
  await media.gate.waitForStarts(2)
  await media.gate.verify([1, 3])
  await media.gate.release()
  await background.value
  _ = try await foreground.value
  await media.preload(playInfo: PlayInfo(aid: 4))
  await media.gate.verify([1, 3, 4])
  await media.preload(playInfo: PlayInfo(aid: 5))
  await media.preload(playInfo: PlayInfo(aid: 6))
  await media.gate.verify([1, 3, 4, 6])
  let context = ContextProbe()
  let contextBackground = Task { await context.preload(playInfo: PlayInfo(aid: 1), mode: .regular) }
  await context.gate.waitForStarts(1)
  await context.preload(playInfo: PlayInfo(aid: 2), mode: .regular)
  let contextForeground = Task { try await context.context(for: PlayInfo(aid: 3), mode: .regular) }
  await context.gate.waitForStarts(2)
  await context.gate.verify([1, 3])
  await context.gate.release()
  await contextBackground.value
  _ = try await contextForeground.value
  await context.preload(playInfo: PlayInfo(aid: 4), mode: .regular)
  await context.gate.verify([1, 3, 4])
  await context.preload(playInfo: PlayInfo(aid: 5), mode: .regular)
  await context.preload(playInfo: PlayInfo(aid: 6), mode: .regular)
  await context.gate.verify([1, 3, 4, 6])
  let cancellationGate = Gate()
  let cancelled = Task {
      _ = await cancellationGate.load(0)
      await media.preload(playInfo: PlayInfo(aid: 7))
      await context.preload(playInfo: PlayInfo(aid: 7), mode: .regular)
  }
  await cancellationGate.waitForStarts(1)
  cancelled.cancel()
  await cancellationGate.release()
  await cancelled.value
  await media.gate.verify([1, 3, 4, 6])
  await context.gate.verify([1, 3, 4, 6])
  print("PASS: bounded background admission, foreground bypass, success/failure recovery and cancellation")
SWIFT
output, status = Open3.capture2e('swift', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: preload admission regression' unless status.success?
