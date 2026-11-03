require 'open3'
require 'tmpdir'

source = File.read(File.expand_path('../BilibiliLive/Component/Video/VideoDetailViewController.swift', __dir__))

def check(condition, message)
  abort "FAIL: #{message}" unless condition
end

check(source.include?('private var fetchTask: Task<Void, Never>?'), 'retain request handle')
check(source.match?(/screenHost\?\.view\.isHidden = true\s*directPlayLoadingHost = PlayerLoadingHost/m), 'direct playback shows loading before presenting the transparent detail container')
check(source.match?(/override func viewDidDisappear.*?directPlayLoadingHost\?\.remove\(\).*?directPlayLoadingHost = nil/m), 'handoff or dismissal removes the detail loading overlay')
check(source.match?(/private func exit\(with error: Error\).*?directPlayPending = false.*?screenHost\?\.view\.isHidden = false/m), 'failed direct playback restores a visible detail surface')
check(source.match?(/override func viewWillAppear.*?if !directPlayPending \{\s*screenHost\?\.view\.isHidden = false/m), 'returning from direct playback restores detail without flashing it before playback')
check(source.scan('startFetchingData()').length == 4, 'all three loading entry points use the coordinator')
check(!source.include?('Task { await fetchData() }'), 'no untracked detail request tasks')
start = source[/private func startFetchingData\(\).*?(?=private func checkFetch)/m]
check(start&.match?(/fetchTask\?\.cancel\(\).*fetchGeneration \+= 1.*Task \{ \[weak self\].*fetchData\(generation: generation\)/m), 'cancel superseded task and weakly capture owner')
exit_path = source[/override func viewDidDisappear.*?(?=private func startFetchingData)/m]
check(exit_path&.match?(/guard isBeingDismissed \|\| isMovingFromParent \|\| navigationController\?\.isBeingDismissed == true else \{ return \}/), 'presenting a child must not cancel requests')
check(exit_path&.match?(/fetchGeneration \+= 1.*fetchTask\?\.cancel\(\).*fetchTask = nil.*directPlayPending = false/m), 'real exit invalidates callbacks and cancels direct playback')
check(source.match?(/deinit \{\s*fetchTask\?\.cancel\(\)/), 'deinit cancellation fallback')
check(source.match?(/private func checkFetch.*Task\.checkCancellation\(\).*generation == fetchGeneration/m), 'validate cancellation and generation together')

requests = source[/private func fetchData\(generation: Int\).*?(?=private func update\(with data:)/m]
check(requests, 'request implementation exists')
awaits = requests.lines.each_cons(2).select { |line, _| line.match?(/await (WebRequest|ApiRequest|prefetchCache)\./) }
check(awaits.length == 9, 'cover every detail and area-unlock await')
awaits.each do |line, following|
  check(following.include?('try checkFetch(generation)'), "missing post-await guard: #{line.strip}")
end
check(requests.scan('self.fetchGeneration == generation, self.aid == statusAid').length == 4, 'all status callbacks reject stale generations, including same-aid reloads')
check(requests.scan('!(err is CancellationError)').length == 2, 'cancellation must not show failure UI or trigger fallback')
check(requests.include?('if generation == fetchGeneration { fetchTask = nil }'), 'old completion cannot clear the newer task handle')
check(source.include?('} else if Settings.showRelatedVideoInCurrentVC {'), 'preserve recommendation navigation policy')
puts 'PASS: detail request lifecycle source regression (9 awaits, 4 callbacks, 3 entry points); no build or runtime memory verification'

validation = source[/private func checkFetch\(_ generation: Int\) throws \{.*?^    \}/m]
fetch_prefix = source[/private func fetchData\(generation: Int\) async \{(.*?)        directPlayDataReady = false/m, 1]
fields = source.lines.grep(/private var (fetchTask|fetchGeneration)\b/).join
check(validation && fetch_prefix && fields.lines.length == 2, 'extract production coordination and completion cleanup')

swift = <<~SWIFT
  import Foundation

  @MainActor final class Fixture {
      private var mediaWarmupTask: Task<Void, Never>?
      #{fields}
      #{start}
      #{validation}

      private var suspended: [Int: CheckedContinuation<Void, Never>] = [:]
      private(set) var accepted: [Int] = []
      private(set) var rejected: [Int] = []

      // Only the network body is replaced; entry, validation and defer are production code.
      private func fetchData(generation: Int) async {
          #{fetch_prefix}
          await withCheckedContinuation { suspended[generation] = $0 }
          do {
              try checkFetch(generation)
              accepted.append(generation)
          } catch {
              rejected.append(generation)
          }
      }

      func run() async {
          startFetchingData()
          let firstGeneration = fetchGeneration
          guard let first = fetchTask else { fatalError("first handle missing") }
          for _ in 0..<10_000 {
              if suspended[firstGeneration] != nil { break }
              await Task.yield()
          }
          assert(suspended[firstGeneration] != nil, "first request must suspend")

          startFetchingData()
          let secondGeneration = fetchGeneration
          guard let second = fetchTask else { fatalError("second handle missing") }
          for _ in 0..<10_000 {
              if suspended[secondGeneration] != nil { break }
              await Task.yield()
          }
          assert(suspended[secondGeneration] != nil, "second request must suspend")
          assert(first.isCancelled && !second.isCancelled, "superseded task must be cancelled")
          assert(secondGeneration == firstGeneration + 1, "generation must advance")

          // This caller is not cancelled: failure here proves the generation guard independently.
          assert(!Task.isCancelled)
          do {
              try checkFetch(firstGeneration)
              fatalError("stale generation accepted in uncancelled task")
          } catch is CancellationError {} catch { fatalError("unexpected validation error") }
          do { try checkFetch(secondGeneration) } catch { fatalError("current generation rejected") }

          // Continuations deliberately do not observe cancellation until manually resumed.
          assert(accepted.isEmpty && rejected.isEmpty && suspended.count == 2)
          suspended.removeValue(forKey: firstGeneration)!.resume()
          await first.value
          assert(rejected == [firstGeneration] && accepted.isEmpty, "cancelled old result must not write")
          assert(fetchTask == second && suspended[secondGeneration] != nil, "old completion must preserve the exact new handle")
          assert(!second.isCancelled, "old completion must not cancel new task")

          suspended.removeValue(forKey: secondGeneration)!.resume()
          await second.value
          assert(accepted == [secondGeneration], "current result must write")
          assert(fetchTask == nil, "current completion must clear its handle")
          assert(suspended.isEmpty)
          print("PASS: extracted production Swift 6 MainActor coordinator: cancel, generation isolation, old/new handle cleanup")
      }
  }

  @main struct Check {
      @MainActor static func main() async { await Fixture().run() }
  }
SWIFT

Dir.mktmpdir('atv-detail-request-lifecycle-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library',
                                 '-module-cache-path', "#{dir}/module-cache", '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: production detail request coordinator fixture' unless status.success?
end
puts 'NOTE: fixture execution is not an app build, UI acceptance or runtime memory measurement'
