import Foundation
import Synchronization

/// Only session-owned, signed media candidates can be addressed by the loopback endpoint.
final class MediaProxyRegistry: Sendable {
    final class Entry: Sendable {
        let id: String
        let downloader: MediaRangeDownloader
        private let length = Mutex<Int64?>(nil)

        init(id: String, downloader: MediaRangeDownloader) {
            self.id = id
            self.downloader = downloader
        }

        var totalLength: Int64? { length.withLock { $0 } }

        func setTotalLength(_ total: Int64?) {
            guard let total, total > 0 else { return }
            length.withLock { $0 = total }
        }
    }

    private struct State {
        var mediaIDs: [VideoPlayURLInfo.DashInfo.DashMediaInfo: String] = [:]
        var entries: [String: Entry] = [:]
    }
    private let state = Mutex(State())

    func register(_ media: VideoPlayURLInfo.DashInfo.DashMediaInfo, referer: String, mode: MediaTransportMode) {
        let candidates = media.playableURLs.filter {
            guard let url = URL(string: $0) else { return false }
            return ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
        }
        guard !candidates.isEmpty else { return }
        state.withLock { value in
            guard value.mediaIDs[media] == nil else { return }
            let id = UUID().uuidString
            value.mediaIDs[media] = id
            value.entries[id] = Entry(id: id,
                                      downloader: MediaRangeDownloader(candidates: candidates, referer: referer, mode: mode))
        }
    }

    func snapshot(id: String) -> Entry? { state.withLock { $0.entries[id] } }

    func snapshot(for media: VideoPlayURLInfo.DashInfo.DashMediaInfo) -> Entry? {
        state.withLock { value in value.mediaIDs[media].flatMap { value.entries[$0] } }
    }

    func cancelAll() {
        let downloaders = state.withLock { value in
            let downloaders = value.entries.values.map(\.downloader)
            value.entries.removeAll()
            value.mediaIDs.removeAll()
            return downloaders
        }
        Task { for downloader in downloaders { await downloader.cancel() } }
    }
}
