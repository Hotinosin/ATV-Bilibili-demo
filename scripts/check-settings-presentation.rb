require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Module/Personal/SettingsViewController.swift")
models = source[/    final class SectionModel:.*?(?=    private var sections:)/m]
helpers = source[/extension SettingsViewController \{\n    func Toggle.*?(?=extension SettingsViewController \{\n    private func createSnapshot)/m]
views = source[/private struct SettingsSelectionState.*?(?=extension FeedDisplayStyle)/m]
states = source[/private struct SettingsSelectionState.*?(?=private struct SettingsSelectionScreen)/m]
cell = source[/    @MainActor\n    final class CellModel:.*?\n    \}/m]
builder = File.read("#{root}/BilibiliLive/Vendor/ArrayBuilder.swift")
fade = File.read("#{root}/BilibiliLive/Component/View/CommentListView.swift")[/extension View \{.*?(?=\n@MainActor)/m]
abort 'FAIL: production presentation source missing' unless models && helpers && views && states && cell
abort 'FAIL: legacy selection/input presentation remains' if helpers.include?('UIAlertController') || helpers.include?('addTextField')
abort 'FAIL: input must read dynamic current value' unless helpers.include?('current: @autoclosure @escaping () -> String') && helpers.include?('current: current()') && helpers.include?('desp: current()')
abort 'FAIL: native host dismissal must restore originating row' unless helpers.scan('dismiss(animated: true, completion: update)').length == 2 && source.include?('focused = true')
abort 'FAIL: both presentations need native hosts and explicit cancellation' unless helpers.scan('present(UIHostingController(rootView: screen), animated: true)').length == 2 && views.scan('.onExitCommand(perform: onCancel)').length == 2
abort 'FAIL: retain native input and existing row style' unless views.include?('.keyboardType(.URL)') && views.include?('SecureField') && views.include?('SwiftUI.TextField') && views.scan('.buttonStyle(SettingsRowButtonStyle())').length >= 4
abort 'FAIL: preserve native status alert' unless source.include?('UIAlertController(title: String(localized: "同步结果")')
abort 'FAIL: close closures must return Void explicitly' unless helpers.scan('let close: () -> Void').length == 2
%w[settings.option. settings.selection settings.input settings.confirm settings.cancel].each do |identifier|
  abort "FAIL: missing accessibility identifier #{identifier}" unless views.include?(identifier)
end
abort 'FAIL: checkmark must not change option label' unless views.include?('.accessibilityLabel(state.options[index])')

compile = <<~SWIFT
  import UIKit
  import SwiftUI
  let EVENT_COLLECTION_TO_TOP = Notification.Name("fixture.top")
  #{fade}
  #{builder}
  @MainActor final class SettingsViewController: UIViewController {
      #{models}
  }
  #{helpers}
  #{views}
  @main struct Check {
      @MainActor static func main() {
          let controller = SettingsViewController()
          var current = "first.example"
          let input = controller.TextField(title: "Server", message: nil, current: current, placeholder: "host") { current = $0 ?? "" }
          current = "second.example"
          assert(input.desp() == current)
          let choice = controller.Actions(title: "Quality", message: nil, current: "B", options: [1, 2], optionString: ["A", "B"])
          assert(choice.desp() == "B")
          let host = UIHostingController(rootView: SettingsInputScreen(title: "Server", message: nil, current: current,
              placeholder: "host", isSecure: false, onSubmit: { _ in }, onCancel: {}))
          host.loadViewIfNeeded()
      }
  }
SWIFT
runtime = <<~SWIFT
  import Foundation
  #{states}
  #{cell}
  var current = "first.example"
  let model = CellModel(title: "Server", desp: current, action: nil)
  current = "latest.example"
  assert(model.desp() == current, "row description must read the latest stored input")
  let options = ["A", "B", "A", "C"]
  private let selected = SettingsSelectionState(options: options, current: "B")
  assert(selected.options == options && selected.selectedIndex == 1)
  assert(SettingsSelectionState(options: options, current: "A").selectedIndex == 0)
  assert(SettingsSelectionState(options: options, current: "missing").selectedIndex == nil)
  assert(SettingsSelectionState(options: [], current: "").options.isEmpty)
  private var first = SettingsInputDraft(current: "first.example")
  first.text = "edited.example"
  private let reopened = SettingsInputDraft(current: current)
  assert(first.text == "edited.example" && reopened.text == "latest.example")
  first.text = ""
  assert(first.text.isEmpty, "empty input remains a valid submitted value")
  print("PASS: production selection preserves order/duplicates/current value; input drafts edit independently and reopen with latest value")
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-settings-presentation-') do |dir|
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, 'xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library',
                                 '-sdk', sdk.strip, '-target', 'arm64-apple-tvos18.6-simulator',
                                 '-module-cache-path', "#{dir}/tv-cache", '-c', '-o', "#{dir}/check.o", '-', stdin_data: compile)
  abort output unless status.success?
  puts 'PASS: production settings helpers, modal SwiftUI screens and shared row styles compile under Swift 6/tvOS'
  output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', "#{dir}/host-cache", '-', stdin_data: runtime)
  puts output
  abort 'FAIL: settings presentation state contracts' unless status.success?
end
puts 'NOTE: compile-only tvOS check plus host state execution; no simulator operation or runtime focus/keyboard acceptance'
