require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
model = File.join(root, 'BilibiliLive/Request/FollowingDynamicPage.swift')
policy = File.join(root, 'BilibiliLive/Component/Feed/FeedRefreshPolicy.swift')
abort 'FAIL: unfiltered following timeline model is missing' unless File.file?(model)
submissions = File.read(File.join(root, 'BilibiliLive/Module/ViewController/FollowsViewController.swift'))
submissions = submissions.lines.reject { |line| line.start_with?('import ') }.join
standard = File.read(File.join(root, 'BilibiliLive/Component/Feed/StandardVideoCollectionViewController.swift'))
lifecycle = standard[/    func reloadData\(\).*?(?=    @objc private func didBecomeActive)/m]
pending_refresh = standard[/    var hasPendingRefresh: Bool \{.*?\n    }/m]
screen = File.read(File.join(root, 'BilibiliLive/Module/ViewController/FollowingDynamicsViewController.swift'))
timeline_state = screen[/@MainActor private final class FollowingDynamicsState: ObservableObject.*?(?=private struct FollowingDynamicsScreen)/m]
abort 'FAIL: missing production timeline state' unless timeline_state
timeline_state = timeline_state.sub('private final class FollowingDynamicsState: ObservableObject', 'final class FollowingDynamicsState').gsub('@Published ', '')
request = File.read(File.join(root, 'BilibiliLive/Request/WebRequest+FollowingDynamics.swift'))
abort 'FAIL: request needs the web opus format to get captions and original picture sizes' unless
  request.include?('"features": "itemOpusStyle"')
abort 'FAIL: manual refresh needs visible feedback outside the scroll content' unless
  screen.include?('func reloadData() { state.load(refreshing: true, reportsRefresh: true) }') &&
  screen.include?('.overlay(alignment: .topTrailing) { refreshIndicator }')
abort 'FAIL: dynamics must check freshness on appearance and foreground' unless
  screen.match?(/override func viewDidAppear\(_ animated: Bool\) \{.*?state\.reloadIfNeeded\(\)/m) &&
  screen.include?('name: UIApplication.didBecomeActiveNotification') &&
  screen.match?(/func didBecomeActive\(\) \{\s*guard viewIfLoaded\?\.window != nil.*?state\.reloadIfNeeded\(\)/m)
abort 'FAIL: single-image previews must stay within the right media column and height limit' unless
  screen.include?('case .single: isLong ? 204 : min(FollowingDynamicCard.mediaWidth, 340 * ratio)') &&
  screen.include?('case .single: min(340, width / ratio)') &&
  screen.include?('.frame(width: width, height: height, alignment: .top)')
abort 'FAIL: timeline galleries must be in the right column without moving full-size detail images' unless
  screen.match?(/HStack\(alignment: \.top, spacing: 24\)\s*\{.*?if !fullText, !content\.gallery\.isEmpty \{\s*VStack\(alignment: \.trailing, spacing: 10\) \{\s*cover\(content\)\s*gallery\(content\.gallery\)/m) &&
  screen.match?(/if fullText \{\s*pictures\(content\.images\)/) &&
  screen.include?('let tileSize = (Self.mediaWidth - CGFloat(columns - 1) * 10) / CGFloat(columns)')
abort 'FAIL: the timeline fade must sit below the fixed tab bar' unless
  screen.match?(/\.scrollViewportFade\(reservesVerticalSpace: false, fadeLength: 12\)\s+\.padding\(\.top, SegmentViewController.contentTopInset\)/)
abort 'FAIL: timeline spacing must be independent of the animated card size' unless
  screen.include?('LazyVStack(spacing: 18)') &&
  screen.include?('let scale: CGFloat = focused ? prominentFocusScale : 1') &&
  screen.include?('FollowingDynamicCardLayout(scale: scale)') &&
  screen.include?('.scaleEffect(scale)') &&
  screen.include?('var animatableData: CGFloat') &&
  screen.include?('height: size.height * scale')

stubs = <<~'SWIFT'
  import Foundation

  protocol PlayableData: Hashable, Sendable {}
  struct DisplayOverlay {
      struct DisplayOverlayItem { let icon: String?; let text: String }
      let leftItems: [DisplayOverlayItem]
      let rightItems: [DisplayOverlayItem]
  }
  @MainActor enum VideoActionAccount { static var sessionGeneration = UUID() }
  @MainActor enum SegmentViewController { static let contentTopInset = 64 }
  @MainActor struct Button {
      let title: String
      let action: () -> Void
      init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
      func accessibilityIdentifier(_ id: String) -> Self { self }
  }
  @MainActor final class Feed<T: PlayableData> {
      struct Insets { var top = 0 }
      var contentInset = Insets()
      var pageSize = 20, showHeader = true
      var header: Button?
      var loadMore: (() -> Void)?
      var displayDatas: [T] = []
      func setHeader(_ header: Button) { self.header = header }
      func loadViewIfNeeded() {}
      func finishLoading() {}
      func appendData(displayData videos: [T], replacing: Bool = false) {
          if replacing { displayDatas = [] }
          displayDatas += videos
          // The shared grid may synchronously load again after applying a short page.
          if !videos.isEmpty && displayDatas.count < 12 { loadMore?() }
      }
  }
  struct UIAlertAction { enum Style { case cancel }; init(title: String, style: Style) {} }
  struct UIAlertController {
      enum Style { case alert }
      init(title: String, message: String, preferredStyle: Style) {}
      func addAction(_ action: UIAlertAction) {}
  }
  enum Logger { static func warn(_ error: Error) {} }
  @MainActor class StandardVideoCollectionViewController<T: PlayableData> {
      let collectionVC = Feed<T>()
      var pending: Task<Void, Never>? { refreshTask ?? paginationTask }
      private var refreshTask: Task<Void, Never>?, paginationTask: Task<Void, Never>?
      private var page = 0, reloadVersion = 0
      private var reloading = false, reloadRequested = false
      var lastReloadDate = Date(), reloadInterval = FeedRefreshPolicy.defaultInterval
      let isViewLoaded = true
      var view = (window: Optional(true), placeholder: false)
      private func clearPrefetch() {}
      private func present(_ alert: UIAlertController, animated: Bool) {}
      init(nibName: String?, bundle: Bundle?) {}
      required init?(coder: NSCoder) { fatalError() }
      func setupCollectionView() { collectionVC.loadMore = { [weak self] in self?.loadMore() } }
      func viewDidAppear(_ animated: Bool) { autoReloadIfNeed() }
      func supportPullToLoad() -> Bool { true }
      func request(page: Int) async throws -> [T] { [] }
      func goDetail(with feed: T) {}
      func configurePrefetch(for detail: VideoDetailViewController, record: T) {}
      // SHARED_FEED_LIFECYCLE
  }
  @MainActor final class VideoDetailViewController {
      static func create(aid: Int, cid: Int, epid: Int?) -> VideoDetailViewController { .init() }
      func present<T>(from controller: T) {}
  }
SWIFT
stubs.sub!('// SHARED_FEED_LIFECYCLE', [pending_refresh, lifecycle].compact.join("\n"))

fixture = <<~'SWIFT'
  @main enum Check {
      @MainActor static func main() async throws {
          let json = Data(#"""
          {"has_more":true,"offset":"cursor:2","items":[
            {"id_str":"10","modules":{"module_author":{"name":"First","pub_time":"now","face":"//i0.hdslb.com/avatar.jpg"},"module_dynamic":{"desc":{"text":"video note"},"major":{"archive":{"aid":"42","title":"Video","cover":"//i0.hdslb.com/cover.jpg","duration_text":"01:00"}}}}},
            {"id_str":"11","modules":{"module_author":{"name":"Second"},"module_dynamic":{"major":{"opus":{"title":"Article","summary":{"rich_text_nodes":[{"text":"line 1\n"},{"text":"line 2"}]},"pics":[{"url":"//i0.hdslb.com/opus.jpg","width":800,"height":600},{"url":"file:///tmp/no"}]}}}}},
            {"id_str":"12","modules":{"module_author":{"name":"Third"},"module_dynamic":{"desc":{"text":"repost note"}}},"orig":{"modules":{"module_author":{"name":"Original"},"module_dynamic":{"desc":{"text":"original post"},"major":{"draw":{"items":[{"src":"https://i0.hdslb.com/draw.jpg"}]}}}}}},
            {"id_str":"13","modules":{"module_author":{"name":"Fourth"},"module_dynamic":{"major":{"pgc":{"epid":17,"title":"Episode"}}}}},
            {"id_str":"14","modules":{"module_author":{"name":"Fifth"},"module_dynamic":{"major":{"article":{"title":"Column","desc":"preview","covers":["//i0.hdslb.com/article.jpg"]}}}}},
            {"id_str":"15","modules":{"module_author":{"name":"Sixth"},"module_dynamic":{"desc":{"text":"text only"}}}},
            {"id_str":"16","modules":{"module_author":{"name":"Seventh"},"module_dynamic":{"major":{"type":"MAJOR_TYPE_COMMON","common":{"title":"Shared link","desc":"Link summary","cover":"//i0.hdslb.com/link.jpg"}}}}},
            {"id_str":"17","modules":{"module_author":{"name":"Eighth"},"module_dynamic":{"major":{"type":"MAJOR_TYPE_LIVE_RCMD","live_rcmd":{"content":"{\"live_play_info\":{\"title\":\"Live now\",\"cover\":\"//i0.hdslb.com/live.jpg\",\"room_id\":23,\"live_status\":1}}"}}}}},
            {"id_str":"18","modules":{"module_author":{"name":"Ninth"},"module_dynamic":{"additional":{"reserve":{"title":"Upcoming stream","desc1":{"text":"Starts tomorrow"}}}}}},
            {"id_str":"19","modules":{"module_author":{"name":"Tenth"},"module_dynamic":{"major":{"type":"MAJOR_TYPE_NONE","none":{"tips":"Original post was removed"}}}}},
            {"id_str":"20","modules":{"module_author":{"name":"Eleventh"},"module_dynamic":{"major":{"archive":{"title":"Video without playable ID","cover":"//i0.hdslb.com/unplayable.jpg"}}}}},
            {"id_str":"21","modules":{"module_author":{"name":"Twelfth"},"module_dynamic":{"desc":{"text":"Keep the post"},"major":{"type":"MAJOR_TYPE_LIVE_RCMD","live_rcmd":{"content":"not JSON"}}}}},
            {"id_str":"22","modules":{"module_author":{"name":"Poster"},"module_dynamic":{"desc":null,"major":{"type":"MAJOR_TYPE_OPUS","opus":{"title":"Poster title","summary":{"text":"Poster caption"},"pics":[{"url":"//i0.hdslb.com/poster.jpg","width":1080,"height":4380}]}},"additional":{"reserve":{"title":"Live reservation","desc1":{"text":"Tomorrow"},"desc2":{"text":"320 reserved"}}}}}},
            {"id_str":"23","modules":{"module_author":{"name":"Offline"},"module_dynamic":{"major":{"live":{"id":"24","title":"Offline","live_state":0}}}}},
            {"id_str":"24","modules":{"module_author":{"name":"Direct"},"module_dynamic":{"major":{"live":{"jump_url":"//live.bilibili.com/25?from=dynamic","title":"Direct room","live_state":1}}}}},
            null, {"id_str":"invalid"}
          ]}
          """#.utf8)
          let payload = try JSONSerialization.jsonObject(with: json) as! [String: Any]
          let first = FollowingDynamicPage(payload: payload)!
          precondition(first.posts.map(\.id) == (10...24).map(String.init))
          precondition(first.posts[0].content.video?.aid == 42 && first.posts[0].content.text == "video note")
          precondition(first.posts[0].content.video?.cover?.scheme == "https")
          precondition(first.posts[1].content.title == "Article" && first.posts[1].content.text == "line 1\nline 2")
          precondition(first.posts[1].content.images.count == 1)
          precondition(first.posts[2].original?.text == "original post" && first.posts[2].original?.images.count == 1)
          precondition(first.posts[3].content.video?.episodeID == 17)
          precondition(first.posts[4].content.text == "preview" && first.posts[4].content.images.count == 1)
          precondition(first.posts[5].content.text == "text only")
          precondition(first.posts[6].content.title == "Shared link", "A shared link must not render as empty")
          precondition(first.posts[6].content.text == "Link summary" && first.posts[6].content.images.first?.url.lastPathComponent == "link.jpg")
          precondition(first.posts[7].content.live?.roomID == 23 && first.posts[7].content.live?.cover?.lastPathComponent == "live.jpg")
          precondition(first.posts[8].content.reservation?.title == "Upcoming stream" && first.posts[8].content.reservation?.details == ["Starts tomorrow"])
          precondition(first.posts[9].content.text == "Original post was removed")
          precondition(first.posts[10].content.title == "Video without playable ID" && first.posts[10].content.images.count == 1 && first.posts[10].content.video == nil)
          precondition(first.posts[11].content.text == "Keep the post")
          let poster = first.posts[12].content
          precondition(poster.text == "Poster caption" && poster.title == "Poster title" && poster.gallery.first?.isLong == true)
          precondition(poster.reservation?.details == ["Tomorrow", "320 reserved"] && poster.live == nil)
          precondition(first.posts[13].content.live == nil && first.posts[14].content.live?.roomID == 25)
          precondition(first.posts.compactMap { $0.content.video }.count == 2)
          precondition(FollowingDynamicPage(payload: [:]) == nil)

          var timeline = FollowingDynamicTimeline()
          timeline.apply(first, refreshing: true)
          precondition(timeline.nextOffset == "cursor:2")
          timeline.apply(first, refreshing: false)
          precondition(timeline.nextOffset == nil && timeline.posts.count == 15)
          let empty = FollowingDynamicPage(payload: ["has_more": false, "items": []])!
          timeline.apply(empty, refreshing: true)
          precondition(timeline.nextOffset == nil && timeline.posts.isEmpty)

          var requests = 0
          var session = UUID()
          let source = FollowingDynamicSource(session: { session }) { offset, _ in
              requests += 1
              await Task.yield()
              return offset == nil ? first : empty
          }
          async let dynamics = source.page(offset: nil, page: 1)
          async let videos = source.page(offset: nil, page: 1)
          let (dynamicPage, videoPage) = try await (dynamics, videos)
          precondition(dynamicPage.posts.count == videoPage.posts.count && requests == 1)
          _ = try await source.page(offset: "cursor:2", page: 2)
          _ = try await source.page(offset: "cursor:2", page: 2)
          precondition(requests == 2)
          _ = try await source.page(offset: nil, page: 1, refreshing: true)
          _ = try await source.page(offset: "cursor:2", page: 2)
          precondition(requests == 4)
          session = UUID()
          _ = try await source.page(offset: nil, page: 1)
          precondition(requests == 5)
          print("PASS: mixed following cards, live routing, shared page reuse, refresh and pagination")

          await checkSubmissionBatches()
          await checkSubmissionReentry(whileStaleRefreshIsPending: false)
          await checkSubmissionReentry(whileStaleRefreshIsPending: true)
          try await checkTimelineRefresh(interruptingPagination: false)
          try await checkTimelineRefresh(interruptingPagination: true)
          try await checkAutomaticRefresh()
          print("PASS: submission reentry recovers a cancelled or stale initial batch without duplicating refresh")
      }

      @MainActor static func checkAutomaticRefresh() async throws {
          var now = Date()
          var calls = 0
          var shouldFail = false
          let source = FollowingDynamicSource(session: { VideoActionAccount.sessionGeneration }, now: { now }) { _, _ in
              calls += 1
              if shouldFail { throw NSError(domain: "fixture", code: 1) }
              return FollowingDynamicPage(payload: ["has_more": false, "items": [
                  ["id_str": String(calls), "modules": ["module_author": ["name": "Author"]]]
              ]])!
          }
          let state = FollowingDynamicsState(source: source)
          let submissions = FollowsViewController(source: source)
          submissions.setupCollectionView()
          state.reloadIfNeeded()
          submissions.reloadData()
          await state.waitForLoad()
          while let pending = submissions.pending { await pending.value }
          precondition(calls == 1)
          state.reloadIfNeeded()
          submissions.viewDidAppear(false)
          precondition(!state.loading && submissions.pending == nil, "do not reload fresh tabs")
          now += FeedRefreshPolicy.defaultInterval + 1
          submissions.view.window = nil
          submissions.autoReloadOnForeground()
          precondition(submissions.pending == nil, "hidden tab must not refresh")
          submissions.view.window = true
          submissions.autoReloadOnForeground()
          state.reloadIfNeeded()
          await state.waitForLoad()
          while let pending = submissions.pending { await pending.value }
          precondition(calls == 2 && state.timeline.posts.map(\.id) == ["2"], "expired tabs share one refresh")
          precondition(state.refreshFeedback == nil, "automatic refresh does not show manual feedback")
          now += FeedRefreshPolicy.defaultInterval + 1
          state.reloadIfNeeded()
          await state.waitForLoad()
          submissions.viewDidAppear(false)
          while let pending = submissions.pending { await pending.value }
          precondition(calls == 3 && state.timeline.posts.map(\.id) == ["3"], "submissions reuse refreshed dynamics on reentry")
          now += FeedRefreshPolicy.defaultInterval + 1
          shouldFail = true
          state.reloadIfNeeded()
          await state.waitForLoad()
          precondition(calls == 4 && state.failed && state.timeline.posts.map(\.id) == ["3"], "failure retains displayed data")
          shouldFail = false
          submissions.viewDidAppear(false)
          while let pending = submissions.pending { await pending.value }
          state.reloadIfNeeded()
          await state.waitForLoad()
          precondition(calls == 5 && !state.failed && state.timeline.posts.map(\.id) == ["5"], "retry shares the recovered first page")
          print("PASS: visible following tabs reuse a fresh first page and coalesce automatic refresh")
      }

      @MainActor static func checkTimelineRefresh(interruptingPagination: Bool) async throws {
          func page(_ id: String, next: String? = nil) -> FollowingDynamicPage {
              var payload: [String: Any] = ["has_more": next != nil, "items": [
                  ["id_str": id, "modules": ["module_author": ["name": "Author"]]]
              ]]
              payload["offset"] = next
              return FollowingDynamicPage(payload: payload)!
          }
          var cursorCalls: [String] = []
          var firstCalls = 0
          var stalePage: CheckedContinuation<Void, Never>?
          let account = UUID()
          let source = FollowingDynamicSource(session: { account }) { cursor, _ in
              if let cursor {
                  cursorCalls.append(cursor)
                  if cursor == "old", interruptingPagination {
                      await withCheckedContinuation { stalePage = $0 }
                  }
                  return page(cursor == "old" ? "stale" : "new-more")
              }
              firstCalls += 1
              return firstCalls == 1 ? page("initial", next: "old") : page("refreshed", next: "new")
          }
          let state = FollowingDynamicsState(source: source)
          state.load(refreshing: true)
          await state.waitForLoad()
          if interruptingPagination {
              state.load(refreshing: false)
              while stalePage == nil { await Task.yield() }
          }
          _ = try await source.page(offset: nil, page: 1, refreshing: true)
          if interruptingPagination { stalePage?.resume() }
          else { state.load(refreshing: false) }
          await state.waitForLoad()
          precondition(state.timeline.posts.map(\.id) == ["refreshed"] && !state.failed,
                       "replace the stale timeline without appending its old page or showing a failure")
          state.load(refreshing: false)
          await state.waitForLoad()
          precondition(state.timeline.posts.map(\.id) == ["refreshed", "new-more"] && firstCalls == 2)
          precondition(cursorCalls == (interruptingPagination ? ["old", "new"] : ["new"]))
          print("PASS: timeline adopts shared refresh with an \(interruptingPagination ? "in-flight" : "unused") old cursor")
      }

      @MainActor static func checkSubmissionReentry(whileStaleRefreshIsPending: Bool) async {
          var accounts: [UUID] = []
          var suspended: CheckedContinuation<Void, Never>?
          let source = FollowingDynamicSource(session: { VideoActionAccount.sessionGeneration }) { _, _ in
              accounts.append(VideoActionAccount.sessionGeneration)
              if accounts.count == 1 { await withCheckedContinuation { suspended = $0 } }
              return FollowingDynamicPage(payload: ["has_more": false, "items": []])!
          }
          let controller = FollowsViewController(source: source)
          controller.setupCollectionView()
          controller.reloadData()
          let initial = controller.pending!
          controller.viewDidAppear(false)
          precondition(!initial.isCancelled, "first appearance must not replace the queued initial refresh")
          while suspended == nil && controller.pending != nil { await Task.yield() }
          precondition(suspended != nil)
          controller.viewDidAppear(false)
          precondition(!initial.isCancelled && accounts.count == 1, "same-account appearance must not replace in-flight refresh")
          VideoActionAccount.sessionGeneration = UUID()
          if whileStaleRefreshIsPending {
              controller.viewDidAppear(false)
              precondition(initial.isCancelled, "reentry must replace an in-flight refresh for the old account")
          }
          suspended?.resume()
          await initial.value
          if !whileStaleRefreshIsPending {
              precondition(controller.pending == nil, "first batch was cancelled without a successful commit")
              controller.viewDidAppear(false)
              precondition(controller.pending != nil, "reentry must recover a cancelled initial batch")
          }
          while let pending = controller.pending { await pending.value }
          controller.viewDidAppear(false)
          precondition(accounts.count == 2 && accounts.last == VideoActionAccount.sessionGeneration && controller.pending == nil,
                       "recover once; an exhausted successful first batch must not reload on appearance")
      }

      @MainActor static func checkSubmissionBatches() async {
          func page(_ number: Int, next: String, videos: [Int]) -> FollowingDynamicPage {
              let items = videos.enumerated().map { index, aid in
                  ["id_str": "\(number):\(index)", "modules": ["module_author": ["name": "Author"],
                    "module_dynamic": ["major": ["archive": ["aid": aid, "title": "Video \(aid) from page \(number)"]]]]]
              }
              return FollowingDynamicPage(payload: ["has_more": true, "offset": next, "items": items])!
          }
          var requests: [Int] = []
          var fail = false
          var suspendAt: Int?
          var suspended: CheckedContinuation<Void, Never>?
          let source = FollowingDynamicSource(session: { VideoActionAccount.sessionGeneration }) { offset, number in
              requests.append(number)
              precondition(offset == (number == 1 ? nil : "cursor:\(number)"), "continue must use the saved cursor and page")
              if fail && number == 9 { throw URLError(.timedOut) }
              if number == suspendAt { await withCheckedContinuation { suspended = $0 } }
              let next = number == 15 ? "cursor:2" : "cursor:\(number + 1)"
              let videos = number == 15 ? [42, 43] : (number >= 7 ? [42, 42] : [])
              return page(number, next: next, videos: videos)
          }
          let controller = FollowsViewController(source: source)
          controller.setupCollectionView()
          let feed = controller.collectionVC
          func wait() async { while let pending = controller.pending { await pending.value } }
          func waitForSuspension() async {
              while suspended == nil && controller.pending != nil { await Task.yield() }
              precondition(suspended != nil, "expected the continuation batch to reach its paused page")
          }
          func pressContinue() {
              precondition(feed.showHeader && feed.header?.title == "继续加载投稿", "continue must be a visible, labelled action")
              feed.header?.action()
          }

          controller.reloadData()
          await wait()
          precondition(requests == Array(1...6) && feed.displayDatas.isEmpty, "stop at the scan limit even if there are no cards")
          pressContinue()
          await wait()
          precondition(requests == Array(1...7) && feed.displayDatas.map(\.aid) == [42], "do not auto-chain after a short batch")
          fail = true
          pressContinue()
          await wait()
          precondition(requests == Array(1...9) && feed.displayDatas.map(\.aid) == [42])
          fail = false
          pressContinue()
          await wait()
          let retriedRequests = Array(1...9) + Array(9...13)
          precondition(requests == retriedRequests && feed.displayDatas.map(\.aid) == [42], "retry must reuse cached page eight, retry page nine and stop after six duplicate pages")
          pressContinue()
          await wait()
          precondition(requests == retriedRequests + [14, 15] && feed.displayDatas.map(\.aid) == [42, 43], "keep dedup and still accept new videos on a repeated cursor")
          precondition(!feed.showHeader && !controller.supportPullToLoad(), "repeated cursors must end pagination")

          controller.reloadData()
          await wait()
          precondition(Array(requests.suffix(6)) == Array(1...6) && feed.displayDatas.isEmpty)
          pressContinue()
          await wait()
          precondition(feed.displayDatas.map(\.aid) == [42], "refresh must clear old dedup state")

          suspendAt = 8
          pressContinue()
          await waitForSuspension()
          controller.pending?.cancel()
          suspended?.resume()
          await wait()
          precondition(requests.last == 8 && feed.displayDatas.map(\.aid) == [42], "cancelled continuation must not advance")
          suspended = nil
          suspendAt = nil
          pressContinue()
          await wait()
          precondition(Array(requests.suffix(6)) == Array(8...13), "resume the same batch after cancellation")

          suspendAt = 14
          pressContinue()
          await waitForSuspension()
          VideoActionAccount.sessionGeneration = UUID()
          suspended?.resume()
          await wait()
          precondition(requests.last == 14 && feed.displayDatas.map(\.aid) == [42], "discard an in-flight batch after an account switch")
          pressContinue()
          await wait()
          precondition(Array(requests.suffix(6)) == Array(1...6) && feed.displayDatas.isEmpty, "never send the old cursor under a new account")
          print("PASS: bounded submission scans, explicit continue, duplicate pages, retry, refresh, cancellation, account switch and repeated cursor")
      }
  }
  extension FollowingDynamicsState {
      func waitForLoad() async { while let task { await task.value } }
  }
SWIFT

Dir.mktmpdir('atv-following-dynamics-') do |dir|
  file = File.join(dir, 'Check.swift')
  File.write(file, [stubs, submissions, timeline_state, fixture].join("\n"))
  binary = File.join(dir, 'check')
  output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-module-cache-path', dir, model, policy, file, '-o', binary)
  abort output unless status.success?
  output, status = Open3.capture2e(binary)
  puts output
  abort 'FAIL: following dynamics fixture' unless status.success?
end
