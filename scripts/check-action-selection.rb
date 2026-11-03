require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
shared = File.read("#{root}/BilibiliLive/Component/View/ActionSelectionScreen.swift")
choices = File.read("#{root}/BilibiliLive/Component/View/HorizontalChoiceRow.swift")
detail = File.read("#{root}/BilibiliLive/Component/Video/VideoDetailViewController.swift")
player = File.read("#{root}/BilibiliLive/Component/Video/Plugins/VideoPlayerActionInfoViewController.swift")
coin = detail[/    private func actionCoin\(\).*?(?=    private func actionFavorite)/m]
follow = detail[/    private func actionFollow\(\).*?(?=    private func actionPlay)/m]
favorite = detail[/    private func actionFavorite\(\).*?(?=    private func actionDislike)/m]
picker = player[/    private func presentFavoritePicker\(.*?(?=    private func activePresenterForFavoritePicker)/m]
player_handlers = player[/    private func handleFollow\(\).*?(?=    private func presentFavoritePicker)/m]
action_state = File.read("#{root}/BilibiliLive/Component/Video/DetailActionsView.swift")[/@MainActor final class DetailActionsState:.*?(?=struct DetailActionsView:)/m]
state = shared[/@MainActor final class ActionSelectionState:.*?(?=struct ActionSelectionScreen:)/m]
abort 'FAIL: production methods/state missing' unless coin && favorite && picker && state
abort 'FAIL: synopsis and selections must share their centered backdrop' unless shared.include?('func detailModalStyle()') && detail.include?('.detailModalStyle()') && shared.include?('.detailModalStyle()') && detail.include?('vc.modalPresentationStyle = .overFullScreen')
abort 'FAIL: cancel must fill the content width' unless shared.include?('Text("取消").font(.system(size: 32, weight: .medium)).frame(maxWidth: .infinity')
abort 'FAIL: cancel must align with coin row or padded favorite grid' unless shared.include?('.frame(width: state.layout == .row ? 600 : nil)') && shared.include?('.padding(.horizontal, state.layout == .grid ? 24 : 0)')
abort 'FAIL: compact centered coins and four-column faded favorites required' unless coin.include?('layout: .row') && shared.include?('.frame(width: 600)') && shared.include?('count: 4') && shared.include?('.scrollViewportFade()') && shared.include?('size: 32')
abort 'FAIL: selection must retain its presenting page and provide a readable backdrop' unless shared.include?('modalPresentationStyle = .overFullScreen') && shared.include?('.background(.thickMaterial)')
abort 'FAIL: legacy action sheets remain' if [coin, favorite, picker].any? { |method| method.include?('UIAlertController') }
abort 'FAIL: today-coins callback must be weak and generation/aid/active guarded' unless coin.include?('[weak self, weak state]') && coin.include?('self.fetchGeneration == generation, state.isActive') && coin.include?('self.aid == aid')
abort 'FAIL: preserve coin capacity and confirmation guard' unless coin.include?('actionsState.sentCoins < 2') && coin.include?('sentCoins == 0 ? [1, 2] : [1]') && coin.include?('recordCoins(count)')
abort 'FAIL: preserve favorite removal/count/aid guards' unless favorite.include?('removeFavorite') && favorite.include?('favoriteCount += 1') && favorite.include?('self.aid == aid, self.fetchGeneration == generation')
abort 'FAIL: player selection/cancel must clear in-flight state' unless picker.scan('inFlightKinds.remove(.favorite)').length == 3 && picker.include?('locallyMutatedKinds.insert(.favorite)') && picker.include?('self.aid == aid')
abort 'FAIL: preserve system Menu and native focus restoration' unless shared.include?('.onExitCommand(perform: cancel)') && shared.include?('restoresFocusAfterTransition = true') && shared.include?('rootView.onCancel()')

compile = <<~SWIFT
  import UIKit
  import SwiftUI
  #{File.read("#{root}/BilibiliLive/Component/View/CommentListView.swift")[/extension View \{.*?(?=@MainActor)/m]}
  enum BangumiInfo { struct Season { let season_id: Int; let season_title: String? } }
  #{choices}
  #{shared}
  struct FavListData { let id: Int; let title: String }
  extension Int { func numberString() -> String { String(self) } }
  #{action_state}
  @MainActor enum WebRequest {
      static func requestTodayCoins(_ completion: @escaping @MainActor @Sendable (Int) -> Void) {}
      static func requestCoin(aid: Int, num: Int, complete: (@MainActor @Sendable (Result<Int, NSError>) -> Void)? = nil) {}
      static func requestFavVideosList() async throws -> [FavListData] { [] }
      static func removeFavorite(aid: Int, mid: [Int], complete: (@MainActor @Sendable (Result<Int, NSError>) -> Void)? = nil) {}
      static func requestFavorite(aid: Int, mid: Int, complete: (@MainActor @Sendable (Result<Int, NSError>) -> Void)? = nil) {}
      static func follow(mid: Int, follow: Bool, complete: (@MainActor @Sendable (Result<Int, NSError>) -> Void)? = nil) {}
      static func requestLike(aid: Int, like: Bool) async -> Bool { false }
  }
  final class VideoDetailViewController: UIViewController {
      struct Owner { let mid: Int }
      struct Video { let owner: Owner }
      struct Detail { let View: Video }
      struct Synopsis { var followed = false }
      var data: Detail?
      var synopsisState = Synopsis()
      var aid = 1
      var fetchGeneration = 0
      let actionsState = DetailActionsState()
      #{follow}
      #{coin}
      #{favorite}
  }
  final class VideoPlayerActionInfoViewController: UIViewController {
      enum Kind { case favorite, follow, like }
      struct Entry { let kind: Kind; var isOn: Bool }
      let aid = 1
      let ownerMid = 1
      let state = DetailActionsState()
      var entries: [Entry] = []
      var inFlightKinds: Set<Kind> = []
      var locallyMutatedKinds: Set<Kind> = []
      func updateCount(for kind: Kind, delta: Int) {}
      func updateState(for kind: Kind, isOn: Bool) {}
      func activePresenterForFavoritePicker() -> UIViewController? { self }
      #{player_handlers}
      #{picker}
  }
SWIFT
runtime = <<~SWIFT
  import Foundation
  import Combine
  struct HorizontalChoice: Equatable { let id: String; let title: String }
  #{state}
  @MainActor func check() {
      let state = ActionSelectionState(title: "Coins", options: ["1", "2"])
      assert(state.choices.map(\\.id) == ["0", "1"] && state.choices.map(\\.title) == ["1", "2"])
      var updates = 0
      let subscription = state.$message.dropFirst().sink { _ in updates += 1 }
      state.updateMessage("Today: 1")
      assert(state.message == "Today: 1" && updates == 1)
      assert(state.finish() && !state.finish(), "confirm/cancel/Menu must complete only once")
      state.updateMessage("Stale")
      assert(state.message == "Today: 1" && updates == 1, "closed picker must reject late message updates")
      subscription.cancel()
      weak var weakState: ActionSelectionState?
      do {
          let temporary = ActionSelectionState(title: "Favorites", options: ["Same", "Same"])
          weakState = temporary
          assert(temporary.choices.map(\\.id) == ["0", "1"], "duplicate titles must remain distinct choices")
      }
      assert(weakState == nil, "state must not retain itself")
      print("PASS: production observable message, late-update rejection, one-shot completion and distinct option identity")
  }
  check()
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-action-selection-') do |dir|
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, 'xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library',
                                 '-sdk', sdk.strip, '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', "#{dir}/tv-cache",
                                 '-c', '-o', "#{dir}/check.o", '-', stdin_data: compile)
  abort output unless status.success?
  puts 'PASS: shared SwiftUI selection/native host and detail/player mutation handlers compile under Swift 6'
  output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', "#{dir}/host-cache", '-', stdin_data: runtime)
  puts output
  abort 'FAIL: action selection state contracts' unless status.success?
end
puts 'NOTE: compile-only tvOS and host state fixture; no network mutation, app build, simulator or focus acceptance'
