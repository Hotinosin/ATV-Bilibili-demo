import SwiftUI

// Keep native Select handling without adding system chrome to the card's own focus appearance.
struct FeedCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

extension View {
    func videoThumbnailAppearance(focused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: lessBigSornerRadius)
        return clipShape(shape)
            .overlay {
                if focused {
                    if #available(tvOS 26.0, *) { Color.clear.glassEffect(.clear, in: shape).opacity(0.55) }
                    else { shape.fill(.white.opacity(0.18)) }
                    shape.strokeBorder(.white.opacity(0.4), lineWidth: 2)
                }
            }
            .scaleEffect(focused ? prominentFocusScale : 1)
            .animation(.easeOut(duration: 0.18), value: focused)
    }
}

struct FeedCardView: View {
    let data: any DisplayData
    let width: CGFloat
    let focused: Bool
    var rank: Int? = nil
    var style: FeedDisplayStyle = Settings.displayStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CachedRemoteImage(url: data.pic?.addSchemeIfNeed(), downsampleSize: CGSize(width: 720, height: 404), contentMode: .scaleAspectFill, focusParallax: true)
                .frame(width: width, height: width * 9 / 16)
                .overlay {
                    if let overlay = data.overlay {
                        FeedCardOverlay(overlay: overlay)
                    }
                }
                .videoThumbnailAppearance(focused: focused)
            HStack(alignment: .top, spacing: 10) {
                if let rank, rank <= 99 {
                    Text(String(rank)).font(Font(style.sortFont))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(data.title).font(Font(style.titleFont)).lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: style.titleFont.lineHeight * 2, alignment: .topLeading)
                    Text([data.ownerName, data.date].compactMap { $0 }.joined(separator: " · "))
                        .font(Font(style.upFont)).lineLimit(1).foregroundStyle(Color("upTitleColor"))
                }
            }
            .foregroundStyle(Color("titleColor"))
            .opacity(focused ? 1 : 0.8)
        }
        .frame(width: width, alignment: .topLeading)
        .animation(.easeOut(duration: 0.18), value: focused)
    }
}

private struct FeedCardOverlay: View {
    let overlay: DisplayOverlay

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                .frame(height: 60).frame(maxHeight: .infinity, alignment: .bottom)
            HStack(spacing: 12) {
                items(overlay.leftItems)
                Spacer(minLength: 8)
                items(overlay.rightItems)
            }
            .font(.system(size: 21)).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.bottom, 6)
        }
        .overlay(alignment: .topTrailing) {
            if let badge = overlay.badge, !badge.text.isEmpty {
                Text(badge.text).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color(badge.color ?? .systemPink), in: UnevenRoundedRectangle(bottomLeadingRadius: 12))
            }
        }
        .allowsHitTesting(false)
    }

    private func items(_ items: [DisplayOverlay.DisplayOverlayItem]) -> some View {
        ForEach(items.indices, id: \.self) { index in
            HStack(spacing: 2) {
                if let icon = items[index].icon { Image(systemName: icon) }
                Text(items[index].text).lineLimit(1)
            }
        }
    }
}
