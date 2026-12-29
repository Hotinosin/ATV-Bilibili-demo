// ## [2026-12-30]
// - Combine recent server history, cached entries and incoming danmaku for one broadcast.

import Foundation
import SwiftUI
import SwiftyJSON

struct LiveDanmuHistoryEntry: Codable, Hashable, Sendable {
    let sender: String
    let text: String
    let time: Int64
    let highlighted: Bool

    init?(sender: String, text: String?, timestamp: Double?, highlighted: Bool = false) {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.sender = String(sender.prefix(80))
        self.text = String(text.prefix(500))
        let stamp = timestamp ?? 0
        self.time = Int64((1...4_102_444_800).contains(stamp) ? stamp : Date().timeIntervalSince1970)
        self.highlighted = highlighted
    }
}

@MainActor final class LiveDanmuHistory: ObservableObject {
    @Published private(set) var entries: [LiveDanmuHistoryEntry] = []
    private var seen = Set<LiveDanmuHistoryEntry>()

    func merge(_ incoming: [LiveDanmuHistoryEntry]) {
        let unique = incoming.filter { seen.insert($0).inserted }
        guard !unique.isEmpty else { return }
        entries = Array((entries + unique).sorted { $0.time < $1.time }.suffix(500))
        seen = Set(entries)
    }

    nonisolated static func broadcastStart(_ value: String?) -> Int64? {
        guard let value, !value.hasPrefix("0000") else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: value).map { Int64($0.timeIntervalSince1970) }
    }
}

actor LiveDanmuHistoryCache {
    static let shared = LiveDanmuHistoryCache()
    private struct Archive: Codable {
        let start: Int64
        let entries: [LiveDanmuHistoryEntry]
    }

    private func file(account: Int, room: Int) -> URL {
        URL.cachesDirectory.appending(path: "LiveDanmuHistory", directoryHint: .isDirectory)
            .appending(path: "\(account)-\(room).json")
    }

    func load(account: Int, room: Int, start: Int64) -> [LiveDanmuHistoryEntry] {
        let url = file(account: account, room: room)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_000_000,
              let data = try? Data(contentsOf: url),
              let archive = try? JSONDecoder().decode(Archive.self, from: data),
              archive.start == start else { return [] }
        return archive.entries
    }

    func save(_ entries: [LiveDanmuHistoryEntry], account: Int, room: Int, start: Int64) {
        guard !entries.isEmpty else { return }
        let url = file(account: account, room: room)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Archive(start: start, entries: entries)).write(to: url, options: .atomic)
        } catch {
            Logger.warn("Can't save live danmaku history: \(error)")
        }
    }
}

extension WebRequest {
    static func requestLiveDanmuHistory(roomID: Int) async throws -> [LiveDanmuHistoryEntry] {
        let json = try await requestJSON(url: "https://api.live.bilibili.com/xlive/web-room/v1/dM/gethistory",
                                         parameters: ["roomid": roomID, "room_type": 0])
        return json["room"].arrayValue.compactMap { message in
            LiveDanmuHistoryEntry(sender: message["nickname"].string ?? message["user"]["base"]["name"].stringValue,
                                  text: message["text"].string,
                                  timestamp: message["check_info"]["ts"].double ??
                                    LiveDanmuHistory.broadcastStart(message["timeline"].string).map { Double($0) })
        }
    }
}

struct LiveDanmuHistoryScreen: View {
    @ObservedObject var history: LiveDanmuHistory
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("直播弹幕历史").font(.title2.bold())
            if history.entries.isEmpty {
                Text("暂无弹幕").foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(history.entries.reversed(), id: \.self) { entry in
                            VStack(alignment: .leading, spacing: 5) {
                                if !entry.sender.isEmpty { Text(entry.sender).font(.caption).foregroundStyle(.secondary) }
                                Text(entry.text).foregroundStyle(entry.highlighted ? Color.yellow : Color.primary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .focusable()
                        }
                    }
                }
                .scrollViewportFade(reservesVerticalSpace: false)
            }
            Button("关闭", action: close)
                .accessibilityIdentifier("live.danmuHistory.close")
        }
        .padding(32)
        .frame(width: 650)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(alignment: .leading) { Color.black.opacity(0.86).frame(width: 650).ignoresSafeArea() }
        .onExitCommand(perform: close)
        .accessibilityIdentifier("live.danmuHistory")
    }
}
