require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/View/FocusedMarquee.swift")
def check(name, passed)
  abort "FAIL: #{name}" unless passed
  puts "PASS: #{name}"
end

checks = {
  'original call interface and pure SwiftUI text' => source.include?('struct FocusedMarquee: View') && source.include?('var fontSize: CGFloat = 30') && !source.match?(/import MarqueeLabel|UIViewRepresentable|UILabel|UIKit/),
  'semibold white single-line intrinsic text measurement' => ['weight: .semibold', '.foregroundStyle(.white)', '.lineLimit(1)', '.fixedSize(horizontal: true', 'measurement.size.width', '.onPreferenceChange(MarqueeWidthKey.self)'].all? { |s| source.include?(s) },
  'clipping and 60pt edge gradients' => source.include?('.clipped()') && source.include?('.mask {') && source.include?('LinearGradient') && source.include?('static let gap: CGFloat = 60'),
  'focus, content, font and geometry restart task identity' => ['.task(id: run)', 'MarqueeRun(text: text, fontSize: fontSize, textWidth: textWidth', 'availableWidth: geometry.size.width, focused: focused'].all? { |s| source.include?(s) },
  'cancellable initial wait and paused timeline' => source.include?('try await Task.sleep(for: .seconds(FocusedMarqueeTiming.delay))') && source.include?('guard !Task.isCancelled else { return }') && source.include?('.animation(paused: !run.scrolls || startedAt == nil)'),
  'reduce motion and noninteractive full text accessibility' => ['accessibilityReduceMotion', '.allowsHitTesting(false)', '.accessibilityLabel(text)', 'title.accessibilityHidden(true)'].all? { |s| source.include?(s) }
}
checks.each { |name, passed| check(name, passed) }

sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, 'xcrun', 'swiftc', '-swift-version', '6',
  '-parse-as-library', '-typecheck', '-sdk', sdk.strip, '-target', 'arm64-apple-tvos18.6-simulator',
  '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: source)
puts output unless output.empty?
check('complete production view Swift 6 tvOS 18.6 typecheck (no simulator launch)', status.success?)

policy = source[/private struct MarqueeRun: Hashable \{.*?\n\}/m]
timing = source[/enum FocusedMarqueeTiming \{.*?\n\}/m]
check('production scroll policy and timing extracted', policy && timing)
swift = <<~SWIFT
  import Foundation
  #{policy}
  #{timing}
  private func run(width: CGFloat = 400, available: CGFloat = 300, focused: Bool = true, reduced: Bool = false) -> MarqueeRun {
      MarqueeRun(text: "title", fontSize: 30, textWidth: width, availableWidth: available,
                 focused: focused, reduceMotion: reduced)
  }
  assert(run().scrolls)
  assert(!run(width: 200).scrolls && !run(width: 300).scrolls)
  assert(!run(focused: false).scrolls && !run(reduced: true).scrolls && !run(available: 0).scrolls)
  assert(run() != run(focused: false))
  assert(FocusedMarqueeTiming.delay == 1 && FocusedMarqueeTiming.duration == 7)
  assert(FocusedMarqueeTiming.offset(elapsed: 0, textWidth: 400) == 0)
  assert(FocusedMarqueeTiming.offset(elapsed: 3.5, textWidth: 400) == -230)
  assert(FocusedMarqueeTiming.offset(elapsed: 7.5, textWidth: 400) == 0)
  assert(FocusedMarqueeTiming.offset(elapsed: 8, textWidth: 400) == 0)
  assert(FocusedMarqueeTiming.offset(elapsed: 11.5, textWidth: 400) == -230)
  let waiting = Task {
      try await Task.sleep(for: .seconds(FocusedMarqueeTiming.delay))
      try Task.checkCancellation()
      return true
  }
  waiting.cancel()
  do {
      _ = try await waiting.value
      assertionFailure("cancelled focus wait resumed")
  } catch is CancellationError {} catch { assertionFailure("unexpected error") }
  print("PASS: actual policy covers overflow, focus loss, reduce motion, linear 7s loop/1s pause and cancelled wait")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
check('production timing/policy runtime probe', status.success?)
puts 'LIMIT: static task wiring and isolated policy probes do not replace rendered width, SwiftUI disappearance cancellation, long-title focus or tvOS visual acceptance.'
