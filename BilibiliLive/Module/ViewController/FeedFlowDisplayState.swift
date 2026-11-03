import SwiftUI
import UIKit

@MainActor final class FeedFlowDisplayState: ObservableObject {
    @Published var items: [FeedFlowItem] = []
    @Published var selectedIdentity: String?
    @Published var previewTitle = ""
    @Published var previewMeta = ""
    @Published var previewHint = ""
    @Published var coverURL: URL?
    @Published var showsCover = true
    @Published var playbackProgress: Double = 0
    @Published var isLoading = false
    @Published var message: String?
    @Published var safeAreaInsets = UIEdgeInsets.zero
    @Published var scrollRequest = 0
    @Published var focusRequest = 0
}
