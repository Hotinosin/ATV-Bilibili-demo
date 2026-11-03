import SwiftUI

struct DiscoveryDisplayData: DisplayData {
    let title: String
    let ownerName: String
    let pic: URL?
}

struct DiscoveryCardStyle: ButtonStyle {
    static let playerWidth: CGFloat = 360
    static let playerHeight: CGFloat = 250
    static let thumbnailTitleSize: CGFloat = 24
    let data: DiscoveryDisplayData
    var width: CGFloat = playerWidth
    var height: CGFloat = playerHeight
    var titleSize: CGFloat = thumbnailTitleSize
    var singleLine = true
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CachedRemoteImage(url: data.pic, downsampleSize: CGSize(width: 640, height: 360), contentMode: .scaleAspectFill, focusParallax: true)
                .frame(width: width, height: width * 9 / 16)
                .videoThumbnailAppearance(focused: focused)
            if singleLine {
                FocusedMarquee(text: data.title, focused: focused, fontSize: titleSize)
                    .frame(height: titleSize + 6)
            } else {
                Text(data.title).font(.system(size: titleSize, weight: .semibold)).lineLimit(2)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .foregroundStyle(.white)
        .animation(.easeOut(duration: 0.18), value: focused)
    }
}
