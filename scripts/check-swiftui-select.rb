root = File.expand_path('..', __dir__)
menu = File.read("#{root}/BilibiliLive/Component/Feed/FeedContextMenu.swift")
card = File.read("#{root}/BilibiliLive/Component/Feed/FeedCardView.swift")
grid = File.read("#{root}/BilibiliLive/Component/Feed/FeedCollectionViewController.swift")
flow = File.read("#{root}/BilibiliLive/Module/ViewController/FeedFlowScreen.swift")

abort 'FAIL: long Select must use the SwiftUI system menu' unless menu.include?('contextMenu {')
abort 'FAIL: do not replace native button activation with an exclusive Select gesture' if
  [menu, grid, flow].any? { |source| source.match?(/PrimitiveButtonStyle|FeedSelectGesture|UIGestureRecognizer|TapGesture\(\)/) }
abort 'FAIL: grid must keep native Select, focus zoom, and card frame' unless grid.match?(
  /Button \{ onSelect\(item.data, cardFrames\[entry.uiKey\]\) \} label: \{\s*FeedCardView\(.*?focused: focused == entry.uiKey.*?\.feedContextMenu \{ contextActions\?\(item.data\) \?\? \[\] \}.*?\.focused\(\$focused, equals: entry.uiKey\)/m)
abort 'FAIL: immersive row and collapsed preview must both use native Select' unless
  flow.match?(/if listCollapsed \{\s*Button \{\s*if let identity = state.selectedIdentity \{ onSelect\(identity\) \}.*?\.feedContextMenu \{ state.selectedIdentity.map\(contextActions\) \?\? \[\] \}.*?\.focused\(\$focusedIdentity, equals: previewFocusIdentity\)/m) &&
  flow.match?(/Button \{ onSelect\(item.identityKey\) \}.*?\.feedContextMenu \{ contextActions\(item.identityKey\) \}/m)
abort 'FAIL: native Select must not add system button styling to feed cards' unless
  card.match?(/struct FeedCardButtonStyle: ButtonStyle \{\s*func makeBody\(configuration: Configuration\) -> some View \{\s*configuration\.label\s*\}/) &&
  grid.scan('.buttonStyle(FeedCardButtonStyle())').length == 1 &&
  flow.scan('.buttonStyle(FeedCardButtonStyle())').length == 2 &&
  [grid, flow].none? { |source| source.include?('.buttonStyle(.plain)') }
puts 'PASS: feed and immersive use native SwiftUI Buttons; system context menu owns long Select'
puts 'NOTE: actual remote event delivery and focus restoration require UI acceptance'
