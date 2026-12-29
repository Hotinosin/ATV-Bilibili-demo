require 'open3'
require 'tmpdir'
root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Feed/StandardVideoCollectionViewController.swift")
methods = source[source.index('    func reloadData() {')...source.index('    @objc private func didBecomeActive')]
methods = methods.gsub('private func', 'func')
cleanup = source[/    override func viewDidDisappear.*?\n    }/m].sub('override ', '')
cleanup = cleanup.lines.reject { |line| line.include?('super.viewDidDisappear') }.join
swift = <<~SWIFT
  import Foundation
  @MainActor enum VideoActionAccount { static var sessionGeneration = UUID() }
  @MainActor final class Feed {
      var isLoading = false
      var items: [Int] = []
      var loadMore: (() -> Void)?
      func finishLoading() { isLoading = false }
      func appendData(displayData: [Int], replacing: Bool = false) {
          isLoading = false
          items = replacing ? displayData : items + displayData
          if replacing { loadMore?() }
      }
  }
  struct UIAlertAction { enum Style { case cancel }; init(title: String, style: Style) {} }
  final class UIAlertController {
      enum Style { case alert }
      init(title: String, message: String, preferredStyle: Style) {}
      func addAction(_ action: UIAlertAction) {}
  }
  enum Logger { static func warn(_ error: Error) {} }
  @MainActor final class Probe {
      typealias T = Int
      let collectionVC = Feed()
      var lastReloadDate = Date(), reloadInterval: TimeInterval = 3600
      var reloading = false, reloadRequested = false, reloadVersion = 0, page = 1
      var refreshTask: Task<Void, Never>?, paginationTask: Task<Void, Never>?
      var isViewLoaded = true
      var isBeingDismissed = false, isMovingFromParent = false
      struct Navigation { var isBeingDismissed = false }
      var navigationController: Navigation?
      var presentedViewController: Int?
      func clearPrefetch() {}
      struct View { let window: Int? = 1 }; let view = View()
      var fail = false, requests: [Int] = [], alerts = 0, extras = 0
      func supportPullToLoad() -> Bool { true }
      func request(page: Int) async throws -> [Int] {
          requests.append(page)
          try await Task.sleep(for: .milliseconds(30))
          if fail { throw NSError(domain: "test", code: 1) }
          return [page]
      }
      func present(_ alert: UIAlertController, animated: Bool) { alerts += 1 }
      #{cleanup}
      #{methods}
  }
  @main struct Check {
      @MainActor static func main() async {
          let p = Probe()
          let shortFeed = Probe()
          shortFeed.collectionVC.loadMore = { [weak shortFeed] in shortFeed?.loadMore() }
          shortFeed.reloadData()
          while shortFeed.refreshTask != nil { await Task.yield() }
          await shortFeed.paginationTask?.value
          assert(shortFeed.requests == [1, 2] && shortFeed.collectionVC.items == [1, 2], "short first page must load page two")
          p.fail = true
          p.collectionVC.isLoading = true
          p.loadMore()
          await p.paginationTask?.value
          assert(!p.collectionVC.isLoading && p.page == 1 && p.paginationTask == nil)
          p.fail = false
          p.loadMore()
          p.loadMore()
          await p.paginationTask?.value
          assert(p.requests == [2, 2] && p.page == 2 && p.collectionVC.items == [2])
          p.loadMore()
          await Task.yield()
          p.reloadData()
          p.reloadData()
          while p.refreshTask != nil { await Task.yield() }
          assert(p.page == 1 && p.collectionVC.items == [1] && p.alerts == 0)
          assert(p.paginationTask == nil && !p.collectionVC.isLoading)
          p.fail = true
          let lastSuccess = p.lastReloadDate
          p.reloadData()
          while p.refreshTask != nil { await Task.yield() }
          assert(p.alerts == 1 && p.lastReloadDate == lastSuccess)
          p.fail = false
          p.reloadData()
          await Task.yield()
          let pending = p.refreshTask
          p.viewDidDisappear(false)
          assert(p.refreshTask != nil, "opening details must not cancel refresh")
          p.isBeingDismissed = true
          p.viewDidDisappear(false)
          await pending?.value
          assert(p.refreshTask == nil && !p.reloading && p.alerts == 1)
          let oldItems = p.collectionVC.items
          p.isBeingDismissed = false
          p.reloadData()
          await Task.yield()
          VideoActionAccount.sessionGeneration = UUID()
          while p.refreshTask != nil { await Task.yield() }
          assert(p.collectionVC.items == oldItems && p.alerts == 1, "old-account refresh is discarded")
          p.loadMore()
          await Task.yield()
          VideoActionAccount.sessionGeneration = UUID()
          await p.paginationTask?.value
          assert(p.collectionVC.items == oldItems && p.paginationTask == nil && !p.collectionVC.isLoading,
                 "old-account pagination is discarded and releases loading")
          print("PASS: production feed methods recover failed pagination, serialize refresh, reject cancelled pages and preserve successful refresh time")
      }
  }
SWIFT
Dir.mktmpdir('feed-lifecycle-') do |dir|
  output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: compilation' unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: feed lifecycle' unless status.success?
end
