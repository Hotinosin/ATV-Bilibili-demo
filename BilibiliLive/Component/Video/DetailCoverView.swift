import SwiftUI

@MainActor final class DetailCoverState: ObservableObject {
    @Published var url: URL?
}

@MainActor final class DetailBackgroundState: ObservableObject {
    @Published private(set) var url: URL?
    @Published var isLoading = true
    private(set) var image: UIImage?

    func setCover(_ url: URL?) {
        guard let url, self.url != url else { return }
        image = nil
        self.url = url
    }

    func received(_ image: UIImage, for url: URL) {
        guard self.url == url else { return }
        self.image = image
    }
}

struct DetailBackgroundView: View {
    @ObservedObject var state: DetailBackgroundState

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                CachedRemoteImage(url: state.url, contentMode: .scaleAspectFill, fadesIn: true,
                                  onImageLoaded: { image, url in state.received(image, for: url) })
                    .frame(width: geometry.size.width, height: geometry.size.height)
                Rectangle().fill(.thickMaterial)
                if state.isLoading {
                    Color.black.opacity(0.48)
                    ProgressView().controlSize(.large).tint(.white)
                        .accessibilityIdentifier("detail.loading")
                }
            }
            .environment(\.colorScheme, .dark)
        }
        .allowsHitTesting(false)
    }
}

struct DetailCoverView: View {
    @ObservedObject var state: DetailCoverState

    var body: some View {
        GeometryReader { geometry in
            CachedRemoteImage(url: state.url, contentMode: .scaleAspectFill, fadesIn: true)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .mask {
                    LinearGradient(stops: [
                        .init(color: .white, location: 0),
                        .init(color: .white, location: 0.78),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
