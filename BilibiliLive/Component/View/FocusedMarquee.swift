import SwiftUI

private struct MarqueeWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct MarqueeRun: Hashable {
    let text: String
    let fontSize: CGFloat
    let textWidth: CGFloat
    let availableWidth: CGFloat
    let focused: Bool
    let reduceMotion: Bool

    var scrolls: Bool {
        focused && !reduceMotion && availableWidth > 0 && textWidth > availableWidth
    }
}

// MarqueeLabel's default continuous cycle: 1s at home, 7s linear travel.
enum FocusedMarqueeTiming {
    static let delay = 1.0
    static let duration = 7.0
    static let gap: CGFloat = 60

    static func offset(elapsed: TimeInterval, textWidth: CGFloat) -> CGFloat {
        let phase = max(0, elapsed).truncatingRemainder(dividingBy: duration + delay)
        guard phase < duration else { return 0 }
        return -(textWidth + gap) * CGFloat(phase / duration)
    }
}

struct FocusedMarquee: View {
    let text: String
    let focused: Bool
    var fontSize: CGFloat = 30

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var startedAt: Date?

    var body: some View {
        GeometryReader { geometry in
            let run = MarqueeRun(text: text, fontSize: fontSize, textWidth: textWidth,
                                 availableWidth: geometry.size.width, focused: focused,
                                 reduceMotion: reduceMotion)
            TimelineView(.animation(paused: !run.scrolls || startedAt == nil)) { timeline in
                let offset = run.scrolls ? startedAt.map {
                    FocusedMarqueeTiming.offset(elapsed: timeline.date.timeIntervalSince($0), textWidth: textWidth)
                } ?? 0 : 0
                HStack(spacing: FocusedMarqueeTiming.gap) {
                    title
                        .background {
                            GeometryReader { measurement in
                                Color.clear.preference(key: MarqueeWidthKey.self, value: measurement.size.width)
                            }
                        }
                    if run.scrolls { title.accessibilityHidden(true) }
                }
                .offset(x: offset)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                .clipped()
                .mask {
                    if textWidth > geometry.size.width {
                        let fade = min(FocusedMarqueeTiming.gap, geometry.size.width / 2)
                        HStack(spacing: 0) {
                            LinearGradient(colors: offset < 0 ? [.clear, .white] : [.white, .white],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: fade)
                            Color.white
                            LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: fade)
                        }
                    } else { Color.white }
                }
            }
            .onPreferenceChange(MarqueeWidthKey.self) { textWidth = $0 }
            .task(id: run) {
                startedAt = nil
                guard run.scrolls else { return }
                do {
                    try await Task.sleep(for: .seconds(FocusedMarqueeTiming.delay))
                    guard !Task.isCancelled else { return }
                    startedAt = Date()
                } catch { return }
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private var title: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}
