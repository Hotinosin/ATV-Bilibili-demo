require 'open3'
require 'tmpdir'
source = File.read(File.expand_path('../BilibiliLive/Module/Personal/SearchResultViewController.swift', __dir__))
state = source[/@MainActor final class SearchResultsState:.*?(?=struct SearchResultsScreen:)/m]
abort 'FAIL: production search state missing' unless state
swift = <<~SWIFT
  import Foundation
  import Combine
  struct SearchResult: Sendable { let result: [String] }
  struct SearchLiveResult: Sendable { let result: String }
  struct SearchResultSection {
      let title: String
      static func sections(search: SearchResult?, live: SearchLiveResult?) -> [Self] {
          (search?.result ?? []).map { Self(title: $0) } + (live.map { [Self(title: $0.result)] } ?? [])
      }
  }
  @MainActor enum WebRequest {
      static var fail = false
      static var requests: [String] = []
      static func requestSearchResult(key: String) async throws -> SearchResult {
          requests.append(key)
          // Deliberately ignore cancellation to exercise the publication guard.
          try? await Task.sleep(for: .milliseconds(key == "old" ? 100 : 10))
          if fail { throw NSError(domain: "fixture", code: 1) }
          return SearchResult(result: [key])
      }
      static func requestSearchLiveResult(key: String) async throws -> SearchLiveResult {
          try? await Task.sleep(for: .milliseconds(10))
          if fail { throw NSError(domain: "fixture", code: 1) }
          return SearchLiveResult(result: key + " live")
      }
  }
  #{state}
  @main struct Check {
      @MainActor static func main() async {
          let state = SearchResultsState()
          state.search("old", debounce: .zero)
          try? await Task.sleep(for: .milliseconds(5))
          state.search("new", debounce: .zero)
          while state.loading { await Task.yield() }
          try? await Task.sleep(for: .milliseconds(120))
          assert(state.sections.map { $0.title } == ["new", "new live"])
          state.search("", debounce: .zero)
          assert(state.sections.isEmpty && !state.loading)
          state.search("cancel", debounce: .milliseconds(100))
          state.stop()
          try? await Task.sleep(for: .milliseconds(120))
          assert(state.sections.isEmpty && !state.loading && !WebRequest.requests.contains("cancel"))
          WebRequest.fail = true
          state.search("failure", debounce: .zero)
          while state.loading { await Task.yield() }
          assert(state.failed)
          WebRequest.fail = false
          state.search("failure", debounce: .zero)
          while state.loading { await Task.yield() }
          assert(!state.failed && state.sections.count == 2)
          print("PASS: search cancels debounced work, rejects stale responses, clears empty queries and retries failures")
      }
  }
SWIFT
Dir.mktmpdir('atv-search-state-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: search state' unless status.success?
end
