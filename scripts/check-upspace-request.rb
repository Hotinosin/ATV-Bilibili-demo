require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Module/ViewController/UpSpaceViewController.swift")
method = source[/    override func request\(page: Int\).*?\n    \}/m]
abort 'FAIL: production request method missing' unless method
header = File.read("#{root}/BilibiliLive/Component/View/UpSpaceHeaderView.swift")
state = header[/@MainActor final class UpSpaceHeaderState.*?\n\}/m]
abort 'FAIL: production header state missing' unless state
# Strip only SwiftUI observation wrappers; keep production field defaults.
state = state.sub(': ObservableObject', '').gsub('@Published ', '')
swift = <<~SWIFT
  import Foundation
  #{state}
  struct Info: Sendable {
      let name = "fixture"
      let sign = "signature"
      let is_followed = true
      func avatar(size: Int) -> URL? { URL(string: "https://example.invalid/avatar") }
  }
  struct Relation: Sendable { let is_blocked: Bool }
  @MainActor enum WebRequest {
      static var blocked = false
      static func requestUpSpaceInfo(mid: Int) async throws -> Info { Info() }
      static func requestUpSpaceRelation(mid: Int) async throws -> Relation { Relation(is_blocked: blocked) }
  }
  @MainActor enum ApiRequest {
      struct UpSpaceListData: Sendable { let aid: Int }
      struct Call { let mid: Int; let lastAid: Int?; let order: String }
      static var calls: [Call] = []
      static var records: [UpSpaceListData] = []
      static var suspend = false
      static var pending: CheckedContinuation<[UpSpaceListData], Never>?
      static func requestUpSpaceVideo(mid: Int, lastAid: Int?, order: String) async throws -> [UpSpaceListData] {
          calls.append(Call(mid: mid, lastAid: lastAid, order: order))
          if suspend {
              // Deliberately noncooperative service completion after cancellation.
              return await withCheckedContinuation { pending = $0 }
          }
          return records
      }
  }
  @MainActor final class Collection { var overlayMessage: String? }
  @MainActor class StandardVideoCollectionViewController<T: Sendable> {
      func request(page: Int) async throws -> [T] { [] }
  }
  @MainActor final class UpSpaceViewController: StandardVideoCollectionViewController<ApiRequest.UpSpaceListData> {
      var mid: Int! = 123
      private var lastAid: Int?
      private var followRevision = 0
      private let headerState = UpSpaceHeaderState()
      let collectionVC = Collection()
      var cursor: Int? { lastAid }
      func setCursor(_ value: Int?) { lastAid = value }
      func sortByClicks() { headerState.sortByPlayCount = true }
      var blocked: Bool { headerState.blocked }
      #{method}
  }
  @main struct Check {
      @MainActor static func main() async throws {
          let vc = UpSpaceViewController()
          vc.setCursor(999)
          ApiRequest.records = [.init(aid: 10), .init(aid: 20)]
          let first = try await vc.request(page: 1)
          assert(first.map(\\.aid) == [10, 20])
          assert(ApiRequest.calls.last?.lastAid == nil, "first page clears stale cursor")
          assert(ApiRequest.calls.last?.order == "pubdate" && ApiRequest.calls.last?.mid == 123)
          assert(vc.cursor == 20)
          ApiRequest.records = [.init(aid: 30)]
          _ = try await vc.request(page: 2)
          assert(ApiRequest.calls.last?.lastAid == 20 && vc.cursor == 30)
          vc.sortByClicks()
          _ = try await vc.request(page: 1)
          assert(ApiRequest.calls.last?.lastAid == nil && ApiRequest.calls.last?.order == "click")
          WebRequest.blocked = true
          let count = ApiRequest.calls.count
          let blocked = try await vc.request(page: 1)
          assert(blocked.isEmpty && vc.blocked && vc.collectionVC.overlayMessage != nil)
          assert(ApiRequest.calls.count == count, "blocked must never request videos")
          assert(vc.cursor == nil)
          WebRequest.blocked = false
          vc.setCursor(77)
          ApiRequest.suspend = true
          let task = Task { @MainActor in try await vc.request(page: 2) }
          while ApiRequest.pending == nil { await Task.yield() }
          assert(ApiRequest.calls.last?.lastAid == 77)
          task.cancel()
          let completion = ApiRequest.pending!
          ApiRequest.pending = nil
          completion.resume(returning: [.init(aid: 999)])
          do {
              _ = try await task.value
              fatalError("cancelled request returned success")
          } catch is CancellationError {} catch { fatalError("unexpected error: \\(error)") }
          assert(vc.cursor == 77, "late cancelled response must not commit lastAid")
          assert(!vc.blocked && vc.collectionVC.overlayMessage == nil)
          print("PASS: Swift6 extracted production request: first-page reset, pubdate/click, append cursor, blocked bypass, cancelled late response")
      }
  }
SWIFT
Dir.mktmpdir('atv-upspace-request-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: production UpSpace request fixture' unless status.success?
end
puts 'NOTE: host fixture with stub services; no real network, App build, SDK UI, sorting reload/overlapping-request or simulator acceptance verified'
