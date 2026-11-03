require 'open3'
require 'tmpdir'
root = File.expand_path('..', __dir__)
def run_probe(name, source)
  Dir.mktmpdir("atv-audit-#{name}-") do |dir|
    File.write("#{dir}/check.swift", source)
    out, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', '/tmp/atv-audit-probe-cache', "#{dir}/check.swift", '-o', "#{dir}/check")
    abort "#{name} compile: #{out}" unless status.success?
    out, status = Open3.capture2e("#{dir}/check")
    puts out
    abort "#{name} failed: #{status.exitstatus}" unless status.success?
  end
end
vm = File.read("#{root}/BilibiliLive/Component/Video/VideoPlayerViewModel.swift")
callback = vm[/            episodes.onSelectSeason = \{.*?\n            }/m] or abort 'season callback missing'
run_probe('season-selection', <<~SWIFT)
  import Foundation
  struct PlayInfo { let aid: Int; let cid: Int; let epid: Int; let seasonId: Int; let subType: Int?; let title: String; let coverURL: URL? }
  struct Episode { let aid: Int; let cid: Int; let id: Int; let title = "ep"; let long_title = ""; let cover: URL? = nil }
  struct Info { let episodes: [Episode] }
  @MainActor enum WebRequest {
    static var pending = [Int: CheckedContinuation<Info, Never>]()
    static func requestBangumiInfo(seasonID: Int) async throws -> Info {
      await withCheckedContinuation { pending[seasonID] = $0 }
    }
    static func finish(_ id: Int) { pending.removeValue(forKey:id)!.resume(returning: Info(episodes:[Episode(aid:id,cid:id,id:id)])) }
  }
  @MainActor final class Picker { var onSelectSeason: ((Int)->Void)? }
  @MainActor final class Host {
    var playInfo = PlayInfo(aid:1,cid:1,epid:1,seasonId:1,subType:nil,title:"",coverURL:nil)
    var seasonTask: Task<Void, Never>?
    var seasonGeneration = 0
    var loadTask: Task<Void, Never>?
    var loadGeneration = 0
    #{vm[/    private func cancelSeasonSelection\(\).*?(?=\n    private func)/m]}
    #{vm[/    func cancelLoading\(\).*?(?=\n    private func)/m]}
    var applied = [Int]()
    let episodes = Picker()
    func updatePlayInfo(_ info: PlayInfo) { cancelSeasonSelection(); playInfo=info; applied.append(info.seasonId) }
    func install() { #{callback} }
  }
  @main struct Check {
    @MainActor static func main() async {
      let host=Host(); host.install()
      host.episodes.onSelectSeason?(2)
      while WebRequest.pending[2] == nil { await Task.yield() }
      let older = host.seasonTask!
      host.episodes.onSelectSeason?(3)
      while WebRequest.pending[3] == nil { await Task.yield() }
      WebRequest.finish(3)
      while host.applied.isEmpty { await Task.yield() }
      WebRequest.finish(2)
      await older.value
      assert(host.applied == [3])
      host.episodes.onSelectSeason?(4)
      while WebRequest.pending[4] == nil { await Task.yield() }
      let exiting = host.seasonTask!
      host.cancelLoading()
      WebRequest.finish(4)
      await exiting.value
      assert(exiting.isCancelled && host.applied == [3])
      host.episodes.onSelectSeason?(5)
      while WebRequest.pending[5] == nil { await Task.yield() }
      let obsolete = host.seasonTask!
      host.episodes.onSelectSeason?(3)
      WebRequest.finish(5)
      await obsolete.value
      assert(obsolete.isCancelled && host.applied == [3])
      host.episodes.onSelectSeason?(6)
      while WebRequest.pending[6] == nil { await Task.yield() }
      let stale = host.seasonTask!
      host.seasonGeneration += 1
      WebRequest.finish(6)
      await stale.value
      assert(!stale.isCancelled && host.applied == [3])
      print("PASS: latest season wins; exit and selecting current season cancel pending selection")
    }
  }
SWIFT
resolver=File.read("#{root}/BilibiliLive/Component/Video/PlayInfoResolver.swift").sub('import Foundation','')
run_probe('bonus-episode', <<~SWIFT)
  import Foundation
  struct PlayInfo { var aid:Int; var cid:Int?; var epid:Int?; var seasonId:Int?; var subType:Int?; var playTimeInSecond:Int?; var lastPlayCid:Int?; var coverURL:URL?; var title:String?; var isBangumi:Bool { (epid ?? 0)>0 || (seasonId ?? 0)>0 }; var isCidVaild:Bool { (cid ?? 0)>0 } }
  enum ValidationError:Error { case argumentInvalid(message:String) }
  struct BangumiInfo:Sendable {
    struct Episode:Sendable { let id:Int; let aid:Int; let cid:Int; let title:String; let long_title:String; let cover:URL? }
    struct UserStatus:Sendable { struct Progress:Sendable { let last_ep_id:Int; let last_time:Int }; let progress:Progress? }
    struct Section:Sendable { let episodes:[Episode] }
    #{File.read("#{root}/BilibiliLive/Request/WebRequest.swift")[/    func findEpisodeById\(_ epid: Int\).*?\n    }/m]}
    let season_id:Int; let type:Int; let episodes:[Episode]; let user_status:UserStatus?; let section:[Section]?
  }
  enum WebRequest {
    static func requestCid(aid:Int) async throws -> Int { 99 }
    static func requestBangumiInfo(epid:Int) async throws -> BangumiInfo { info() }
    static func requestBangumiInfo(seasonID:Int) async throws -> BangumiInfo { info() }
    static func info() -> BangumiInfo { BangumiInfo(season_id:1,type:1,episodes:[.init(id:10,aid:100,cid:1000,title:"main",long_title:"",cover:nil)],user_status:nil,section:[.init(episodes:[.init(id:20,aid:200,cid:2000,title:"bonus",long_title:"",cover:nil)])]) }
  }
  #{resolver}
  @main struct Check {
    static func main() async throws {
      let requested=PlayInfo(aid:200,cid:2000,epid:20,seasonId:1,subType:nil,playTimeInSecond:nil,lastPlayCid:nil,coverURL:nil,title:nil)
      let actual=try await PlayInfoResolver.resolve(requested)
      assert(actual.epid==20 && actual.aid==200 && actual.cid==2000)
      var missing = requested; missing.epid = 999
      do { _ = try await PlayInfoResolver.resolve(missing); fatalError("missing episode accepted") }
      catch is ValidationError { }
      print("PASS: bonus episode resolves exactly and missing explicit episode throws")
    }
  }
SWIFT
live = File.read("#{root}/BilibiliLive/Module/Live/LivePlayerViewModel.swift")
sorts=live.scan(/        allPlayInfos.sort \{ a, b in.*?\n        }/m).join("\n")
abort 'live sorting missing' if sorts.empty?
comparison = sorts.sub('allPlayInfos.sort { a, b in', 'let precedes: (Stream, Stream) -> Bool = { a, b in')
run_probe('live-order', <<~SWIFT)
  import Foundation
  struct Stream { let formate:String?; let current_qn:Int? }
  @main struct Check {
    static func main() {
      #{comparison}
      let candidates = [Stream(formate: nil, current_qn: nil), Stream(formate: "flv", current_qn: 80), Stream(formate: "fmp4", current_qn: nil), Stream(formate: "fmp4", current_qn: 80), Stream(formate: "fmp4", current_qn: 10000)]
      for a in candidates {
        assert(!precedes(a, a))
        for b in candidates {
          assert(!(precedes(a, b) && precedes(b, a)))
          for c in candidates where precedes(a, b) && precedes(b, c) {
            assert(precedes(a, c))
          }
        }
      }
      var allPlayInfos=[Stream(formate:"fmp4",current_qn:10000),Stream(formate:"fmp4",current_qn:400),Stream(formate:"fmp4",current_qn:80),Stream(formate:"flv",current_qn:10000)]
      #{sorts}
      assert(allPlayInfos.map { $0.current_qn! } == [10000,400,80,10000])
      let expected = allPlayInfos.map { $0.current_qn! }
      #{sorts}
      assert(allPlayInfos.map { $0.current_qn! } == expected)
      print("PASS: preferred format then descending quality; repeated sorting preserves order")
    }
  }
SWIFT

