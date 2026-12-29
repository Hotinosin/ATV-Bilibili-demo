require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
loader = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
def method(source, signature)
  first = source.index(signature) or abort "Missing #{signature}"
  cursor = source.index('{', first) + 1
  depth = 1
  while depth > 0
    depth += 1 if source[cursor] == '{'
    depth -= 1 if source[cursor] == '}'
    cursor += 1
  end
  source[first...cursor]
end

swift = <<~'SWIFT'
  import Foundation
  import Synchronization
  enum Keys { static let userAgent = "integration" }
  enum Logger { static func info(_ value: String) {} }
  enum VideoPlayURLInfo {
      enum DashInfo {
          struct DashMediaInfo: Hashable, Sendable {
              struct SegmentBase: Hashable, Sendable {
                  let initialization = "0-9"
                  let index_range = "10-13"
              }
              let playableURLs: [String]
              let segment_base = SegmentBase()
          }
      }
  }
  struct SidxFixture: Sendable {
      struct Segment: Sendable { let size = 10; let duration = 2 }
      let firstOffset = 0
      let timescale = 1
      let segments = [Segment(), Segment()]
      func maxSegmentDuration() -> Int? { 2 }
  }
  struct IndexCache: Sendable {
      struct Result: Sendable {
          let sidx = SidxFixture()
          let url: String
          let indexBytes = Data("sidx".utf8)
          let totalLength: Int64?
      }
      let result: Result?
      func sidx(from info: VideoPlayURLInfo.DashInfo.DashMediaInfo, preferredHost: String?) async -> Result? { result }
  }
  struct HttpRequest {
      let method: String
      let headers: [String: String]
      let queryParams: [(String, String)]
  }
  enum HttpResponse {
      enum Body { case binary(Data); case text(String) }
      case ok(Body), notFound, badRequest(Body?)
      case response(status: Int, headers: [String: String])
      case stream(status: Int, headers: [String: String], contentLength: Int64?, body: @Sendable () -> AsyncThrowingStream<Data, Error>)
      static func notFound() -> Self { .notFound }
  }
  final class HttpServer: @unchecked Sendable {
      var handlers = [String: @Sendable (HttpRequest) -> HttpResponse]()
      subscript(path: String) -> (@Sendable (HttpRequest) -> HttpResponse)? {
          get { handlers[path] }
          set { handlers[path] = newValue }
      }
  }
SWIFT
swift << <<~SWIFT
  final class Probe: Sendable {
      struct PlaybackInfo {
          let info: VideoPlayURLInfo.DashInfo.DashMediaInfo
          let url: String
          let duration = 4
      }
      let httpServer = HttpServer()
      let mediaRegistry = MediaProxyRegistry()
      let warmSegments = Mutex<[String: Data]>([:])
      let subtitles = Mutex<[String: String]>([:])
      let segmentHost = Mutex<String?>(nil)
      let publishedMediaTransport = Mutex<MediaTransportMode?>(nil)
      let preferredHost: String? = nil
      let segmentInfoCache: IndexCache
      let httpPort = 9876
      let effectiveTransportMode: MediaTransportMode
      init(_ mode: MediaTransportMode, index: IndexCache.Result? = nil) {
          effectiveTransportMode = mode
          segmentInfoCache = IndexCache(result: index)
      }
      #{method(loader, 'func bindHttpServer()')}
      #{method(loader, 'func mediaTransportURL(for')}
      #{method(loader, 'func cachedSegmentURL(')}
      #{method(loader, 'func getVideoPlayList(')}
      #{loader[/var playbackTransportMode: MediaTransportMode \{[^\n]+\}/]}
      #{method(loader, 'func recordMediaPlaylistTransport(')}
  }
  @main struct Check {
      static func main() async throws {
          let primary = "https://first.example/video?signature=primary"
          let backup = "https://cdn.example/video?signature=test"
          let media = VideoPlayURLInfo.DashInfo.DashMediaInfo(playableURLs: ["file:///tmp/no", primary, backup])
          let info = Probe.PlaybackInfo(info: media, url: primary)
          let unknown = Probe(.accelerated, index: .init(url: backup, totalLength: nil))
          unknown.mediaRegistry.register(media, referer: "", mode: .accelerated)
          precondition(unknown.playbackTransportMode == .accelerated)
          let directPlaylist = await unknown.getVideoPlayList(info: info)
          precondition(directPlaylist.contains("#EXT-X-MAP:URI=\\"\\(backup)\\""), "unknown length MAP must use the probed CDN")
          precondition(directPlaylist.components(separatedBy: "\\n\\(backup)").count == 3, "unknown length segments must use the probed CDN")
          precondition(!directPlaylist.contains("/media?") && !directPlaylist.contains(primary))
          precondition(unknown.playbackTransportMode == .direct, "direct playlists must not trigger proxy recovery")
          unknown.warmSegments.withLock {
              $0[backup + "|0-9"] = Data([1])
              $0[backup + "|14-23"] = Data([2])
          }
          let warmPlaylist = await unknown.getVideoPlayList(info: info)
          precondition(warmPlaylist.contains("#EXT-X-MAP:URI=\\"http://127.0.0.1:9876/warm-segment?"))
          precondition(warmPlaylist.contains("\\nhttp://127.0.0.1:9876/warm-segment?"))
          precondition(warmPlaylist.components(separatedBy: "\\n\\(backup)").count == 2)

          let probe = Probe(.accelerated, index: .init(url: backup, totalLength: 1024))
          probe.mediaRegistry.register(media, referer: "https://www.bilibili.com", mode: .accelerated)
          let entry = probe.mediaRegistry.snapshot(for: media)!
          probe.mediaRegistry.register(media, referer: "https://www.bilibili.com", mode: .accelerated)
          precondition(probe.mediaRegistry.snapshot(for: media)!.id == entry.id)
          let direct = Probe(.direct, index: .init(url: backup, totalLength: 1024))
          direct.mediaRegistry.register(media, referer: "", mode: .direct)
          let knownDirectPlaylist = await direct.getVideoPlayList(info: info)
          precondition(knownDirectPlaylist == directPlaylist)
          precondition(direct.mediaTransportURL(for: media) == nil)
          probe.bindHttpServer()
          let handler = probe.httpServer["/media"]!
          func request(_ method: String = "GET", range: String? = nil, id: String? = nil) -> HttpResponse {
              handler(HttpRequest(method: method, headers: range.map { ["range": $0] } ?? [:], queryParams: [("id", id ?? entry.id)]))
          }
          if case .notFound = request(id: "https://untrusted.invalid") {} else { preconditionFailure("arbitrary URL accepted") }
          if case let .response(status, _) = request("POST") { precondition(status == 405) } else { preconditionFailure() }
          if case let .stream(status, _, length, _) = request("HEAD") { precondition(status == 200 && length == nil) } else { preconditionFailure() }
          for range in [nil, "bytes=10-13", "bytes=10-", "bytes=-10"] {
              if case let .response(status, headers) = request(range: range) {
                  precondition(status == 503 && headers["Location"] == nil)
              } else { preconditionFailure("unknown-length request buffered or redirected") }
          }
          let largeMedia = VideoPlayURLInfo.DashInfo.DashMediaInfo(playableURLs: ["https://cdn.example/large"])
          probe.mediaRegistry.register(largeMedia, referer: "", mode: .accelerated)
          let largeEntry = probe.mediaRegistry.snapshot(for: largeMedia)!
          largeEntry.setTotalLength(33554432)
          if case let .stream(status, _, length, _) = request(range: "bytes=0-16777216", id: largeEntry.id) {
              precondition(status == 206 && length == 16777217, "large ranges must use bounded streaming windows")
          } else { preconditionFailure("large media request redirected") }
          let proxiedPlaylist = await probe.getVideoPlayList(info: info)
          let url = URLComponents(string: probe.mediaTransportURL(for: media)!)!
          precondition(url.host == "127.0.0.1" && url.queryItems?.count == 1)
          precondition(!proxiedPlaylist.contains("signature"))
          precondition(proxiedPlaylist.contains("#EXT-X-MAP:URI=\\"\\(url.string!)\\""))
          precondition(proxiedPlaylist.components(separatedBy: "\\n\\(url.string!)").count == 3)
          precondition(probe.playbackTransportMode == .accelerated)
          probe.recordMediaPlaylistTransport(usesProxy: false)
          precondition(probe.playbackTransportMode == .accelerated, "a direct rendition must not hide another proxied rendition")
          unknown.recordMediaPlaylistTransport(usesProxy: true)
          precondition(unknown.playbackTransportMode == .accelerated, "a later proxied rendition must enable proxy recovery")
          if case let .stream(status, headers, length, _) = request(range: "bytes=10-13") {
              precondition(status == 206 && length == 4 && headers["Content-Range"] == "bytes 10-13/1024")
          } else { preconditionFailure("bounded request not streamed") }
          if case let .stream(status, headers, length, _) = request(range: "bytes=1000-2047") {
              precondition(status == 206 && length == 24 && headers["Content-Range"] == "bytes 1000-1023/1024")
          } else { preconditionFailure("cross-EOF range not normalized") }
          if case let .response(status, headers) = request(range: "bytes=1024-2047") {
              precondition(status == 416 && headers["Content-Range"] == "bytes */1024")
          } else { preconditionFailure("past-EOF range not rejected") }
          if case let .stream(status, _, length, _) = request("HEAD") {
              precondition(status == 200 && length == 1024)
          } else { preconditionFailure() }
          for range in ["bytes=1000-", "bytes=-24"] {
              if case let .stream(status, _, length, _) = request(range: range) {
                  precondition(status == 206 && length == 24)
              } else { preconditionFailure("known-length range not normalized") }
          }
          if case let .stream(status, _, length, _) = request() {
              precondition(status == 200 && length == 1024)
          } else { preconditionFailure("known-length whole response not streamed") }
          if case .badRequest = request(range: "bytes=no") {} else { preconditionFailure() }
          if case let .response(status, _) = request(range: "bytes=0-1,4-5") { precondition(status == 416) } else { preconditionFailure() }
          probe.mediaRegistry.cancelAll()
          precondition(probe.mediaRegistry.snapshot(for: media) == nil)
          if case .notFound = request() {} else { preconditionFailure("old session ID remained usable") }
          print("PASS: DASH known/unknown-length routing, warm map, signed URL isolation, stable session IDs, direct mode, HEAD, bounded 206, invalid ranges and teardown")
      }
  }
SWIFT

Dir.mktmpdir('multi-cdn-integration') do |dir|
  sources = %w[MediaRangeTransport.swift MediaRangeDownloader.swift MediaProxyRegistry.swift].map { |f| "#{root}/BilibiliLive/Component/Player/#{f}" }
  combined = sources.map { |file| File.read(file) }.join("\n") + "\n" + swift
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-multi-cdn-check', '-', '-o', "#{dir}/check", stdin_data: combined)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: multi-CDN integration' unless status.success?
end
