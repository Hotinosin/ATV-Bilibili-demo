require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewModel.swift")
method = source[/    private func loadEpisodeSequenceIfNeeded\b.*?(?=\n    private func)/m] or abort 'FAIL: production sequence method missing'
signature = method[/\A.*?\{/m]
abort 'FAIL: unsupported sequence method signature' unless signature.include?('for playInfo: PlayInfo, detail: VideoDetail?')
call = 'await loadEpisodeSequenceIfNeeded(for: info, detail: nil'
call += ', generation: generation' if signature.match?(/generation:\s*Int/)
call += ')'
runtime = <<~SWIFT
  import Foundation

  struct PlayInfo {
      let aid: Int
      let cid: Int
      var epid: Int? = nil
      var seasonId: Int? = nil
      var subType: Int? = nil
      var title: String = ""
      var coverURL: URL? = nil
      var isBangumi: Bool { seasonId != nil }
      var sequenceKey: String { "\\(aid):\\(cid):\\(epid ?? 0)" }
  }
  struct VideoDetail {
      struct Page { let cid: Int; let part: String }
      struct ViewData { let pages: [Page] }
      let View: ViewData
      let pic: URL?
  }
  struct Season {
      struct Episode {
          let aid: Int; let cid: Int; let ep_id: Int
          var section_type: Int = 0
          var index: String = "1"
          var index_title: String? = nil
          var cover: URL? = nil
      }
      let episodes: [Episode]
  }
  struct Bangumi {
      struct Episode {
          let aid: Int; let cid: Int; let id: Int
          var title: String = "fallback"
          var long_title: String = ""
          var cover: URL? = nil
      }
      let episodes: [Episode]
  }
  @MainActor final class VideoSequenceProvider {
      let playSeq: [PlayInfo]
      let currentIndex: Int
      var count: Int { playSeq.count }
      init(seq: [PlayInfo], currentIndex: Int) { playSeq = seq; self.currentIndex = currentIndex }
  }
  enum ProbeError: Error { case failed }
  // Deliberately non-cooperative requests: cancellation does not resume the continuation.
  @MainActor enum WebRequest {
      static var pending = [Int: CheckedContinuation<Season, any Error>]()
      static var fallbackCalls = [Int]()
      static func requestBangumiSeasonView(seasonID: Int) async throws -> Season {
          try await withCheckedThrowingContinuation { pending[seasonID] = $0 }
      }
      static func requestBangumiInfo(seasonID: Int) async throws -> Bangumi {
          fallbackCalls.append(seasonID)
          return Bangumi(episodes: [])
      }
      static func finish(_ id: Int, failure: Bool = false) {
          let continuation = pending.removeValue(forKey: id)!
          if failure { continuation.resume(throwing: ProbeError.failed) }
          else {
              continuation.resume(returning: Season(episodes: [
                  .init(aid: id, cid: id * 10, ep_id: id * 100),
                  .init(aid: id, cid: id * 10 + 1, ep_id: id * 100 + 1)
              ]))
          }
      }
  }
  @MainActor final class Host {
      enum Mode { case regular, preview }
      var playMode = Mode.regular
      var sequenceProvider: VideoSequenceProvider?
      var loadGeneration = 0
      #{method}
      func invoke(_ info: PlayInfo, generation: Int) async {
          #{call}
      }
  }
  @main struct Check {
      @MainActor static func main() async {
          var failures = 0
          func verify(_ condition: Bool, _ message: String) {
              if condition { print("PASS: " + message) }
              else { failures += 1; print("RED: " + message) }
          }
          func awaitRequest(_ id: Int) async -> Bool {
              for _ in 0..<1000 {
                  if WebRequest.pending[id] != nil { return true }
                  await Task.yield()
              }
              return false
          }
          // A remains alive without cancellation: generation alone must reject its late success.
          do {
              let host = Host()
              host.loadGeneration = 1
              let a = Task { await host.invoke(PlayInfo(aid: 1, cid: 10, epid: 100, seasonId: 1), generation: 1) }
              guard await awaitRequest(1) else { fatalError("A did not suspend at real method await") }
              host.loadGeneration = 2
              let b = Task { await host.invoke(PlayInfo(aid: 2, cid: 20, epid: 200, seasonId: 2), generation: 2) }
              guard await awaitRequest(2) else { fatalError("B did not suspend") }
              WebRequest.finish(2)
              await b.value
              verify(host.sequenceProvider?.playSeq.first?.seasonId == 2, "B installs its own sequence")
              let installed = host.sequenceProvider
              WebRequest.finish(1)
              await a.value
              verify(host.sequenceProvider === installed, "late non-cancelled A must not overwrite B provider")
              verify(WebRequest.fallbackCalls.isEmpty, "successful season responses do not use fallback")
          }
          // Cancel A, install B, then let A's transport fail after cancellation.
          do {
              WebRequest.fallbackCalls.removeAll()
              let host = Host()
              host.loadGeneration = 3
              let a = Task { await host.invoke(PlayInfo(aid: 3, cid: 30, epid: 300, seasonId: 3), generation: 3) }
              guard await awaitRequest(3) else { fatalError("Cancelled A did not suspend") }
              a.cancel()
              host.loadGeneration = 4
              let b = Task { await host.invoke(PlayInfo(aid: 4, cid: 40, epid: 400, seasonId: 4), generation: 4) }
              guard await awaitRequest(4) else { fatalError("New B did not suspend") }
              WebRequest.finish(4)
              await b.value
              let installed = host.sequenceProvider
              verify(installed?.playSeq.first?.seasonId == 4, "new B installs before cancelled A failure")
              WebRequest.finish(3, failure: true)
              await a.value
              verify(!WebRequest.fallbackCalls.contains(3), "cancelled failure must not start fallback request")
              verify(host.sequenceProvider === installed, "cancelled failure must not clear/replace new provider")
          }
          print("NOTE: actual production method with host model/network boundary doubles; no UI, AVKit, real HTTP or full performLoad coverage")
          if failures > 0 { print("RED: \\(failures) sequence race contract(s) failed"); exit(1) }
      }
  }
SWIFT
Dir.mktmpdir('atv-season-sequence-race-') do |dir|
  output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library',
                                  '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: runtime)
  puts output unless output.empty?
  abort 'FAIL: host contract compilation (not race evidence)' unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: production episode sequence race contracts' unless status.success?
end
