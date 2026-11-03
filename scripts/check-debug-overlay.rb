root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Player/Plugins/DebugPlugin.swift")

checks = {
  'observable SwiftUI text, not UILabel' => source.include?('@Published var text = ""') && source.include?('@ObservedObject var state: DebugOverlayState') && !source.include?('UILabel'),
  '26pt white multiline text on black 0.8' => ['.system(size: 26)', '.foregroundStyle(.white)', '.lineLimit(nil)', '.fixedSize(horizontal: false, vertical: true)', '.background(.black.opacity(0.8))'].all? { |s| source.include?(s) },
  'original 800pt width and 12pt top/right' => ['make.top.equalToSuperview().offset(12)', 'make.right.equalToSuperview().offset(-12)', 'make.width.equalTo(800)'].all? { |s| source.include?(s) },
  'noninteractive host and stable text AX identifier' => ['.allowsHitTesting(false)', 'host.view.isUserInteractionEnabled = false', 'player.debugOverlay'].all? { |s| source.include?(s) } && !source.match?(/FocusState|focusable\(|setNeedsFocusUpdate/),
  'public responder owner and intrinsic height' => ['responder = current.next', 'guard let owner = responder as? UIViewController', 'host.safeAreaRegions = []', 'host.sizingOptions = .intrinsicContentSize'].all? { |s| source.include?(s) },
  'ordered child containment' => source.match?(/owner.addChild\(host\).*container.addSubview\(host.view\).*host.didMove\(toParent: owner\)/m),
  'ordered host teardown and release' => source.match?(/debugHost\?.willMove\(toParent: nil\).*debugHost\?.view.removeFromSuperview\(\).*debugHost\?.removeFromParent\(\).*debugHost = nil/m),
  'cleanup stops timer and removes host' => source.match?(/func playerWillCleanUp.*?stopDebug\(\).*?removeDebugOverlay\(\).*?containerView = nil.*?player = nil/m),
  'isolated deinit removes host and invalidates timer' => source.match?(/isolated deinit \{\s*debugTimer\?.invalidate\(\)\s*removeDebugOverlay\(\)/),
  'duplicate guard, lazy host reuse and weak one-second timer' => ['guard !debugEnable else { return }', 'if debugHost == nil', 'Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self]'].all? { |s| source.include?(s) }
}
checks.each { |name, passed| puts "#{passed ? 'PASS' : 'FAIL'}: #{name}" }
abort 'FAIL: debug overlay contracts' unless checks.values.all?
puts "PASS: #{checks.length} static overlay contracts (not rendered layout, focus-engine or AVKit integration validation)"
