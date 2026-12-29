//
//  LiveDanMuProvider.swift
//  BilibiliLive
//
//  Created by Etan on 2021/3/28.
//

// ## [2026-12-30]
// - Capture history before overlay deduplication.
import Combine
import Foundation
@_spi(WebSocket) import Alamofire
import SwiftyJSON

@MainActor
final class LiveDanMuProvider: DanmuProviderProtocol {
    let observerPlayerTime = false
    let enableDanmuRemoveDup: Bool
    var onSendTextModel = PassthroughSubject<DanmakuTextCellModel, Never>()
    weak var history: LiveDanmuHistory?

    private var websocket: WebSocketRequest?
    private var generation = 0
    private var heartBeatTimer: Timer?
    private let roomID: Int
    private var token = ""
    private var danmuSet = Set<String>()
    private var danmuSetClearTimer: Timer?
    private let decoder = LiveDanmuDecoder()
    private var incomingData: AsyncStream<Data>.Continuation?
    private var decodeTask: Task<Void, Never>?

    init(roomID: Int, removeDup: Bool) {
        self.roomID = roomID
        enableDanmuRemoveDup = removeDup
    }

    isolated deinit {
        stop()
    }

    func playerTimeChange(time: TimeInterval) {}

    func start() async throws {
        stop()
        let requestedGeneration = generation
        let info = try await WebRequest.requestDanmuServerInfo(roomID: roomID)
        guard !Task.isCancelled, generation == requestedGeneration else { return }
        guard let server = info.host_list.first else {
            Logger.info("Get room server info Fail")
            return
        }
        Logger.info("Get room server info \(server.host):\(server.wss_port)")
        token = info.token
        var afheaders = HTTPHeaders()
        afheaders.add(.userAgent(Keys.userAgent))
        afheaders.add(HTTPHeader(name: "Referer", value: Keys.referer))

        // Keep recent live messages rather than retaining an unbounded backlog.
        let stream = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(32))
        incomingData = stream.continuation
        let decoder = decoder
        decodeTask = Task { @MainActor [weak self] in
            for await data in stream.stream {
                guard !Task.isCancelled else { return }
                let messages = await decoder.decode(data)
                guard !Task.isCancelled, let self, self.generation == requestedGeneration else { return }
                self.history?.merge(messages.compactMap(\.historyEntry))
                for message in messages {
                    let model = DanmakuTextCellModel(str: message.text)
                    if message.superChat {
                        model.type = .top
                        model.displayTime = 60
                    }
                    self.sentDanmuModel(model)
                }
            }
        }

        websocket = AF.webSocketRequest(to: "wss://\(server.host):\(server.wss_port)/sub", headers: afheaders).streamMessageEvents(on: .main) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.generation == requestedGeneration else { return }
                self.handleWebsocketEvent(event: event)
            }
        }

        if enableDanmuRemoveDup {
            danmuSetClearTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    self?.danmuSet.removeAll(keepingCapacity: true)
                }
            }
        }
    }

    func stop() {
        generation += 1
        incomingData?.finish()
        incomingData = nil
        decodeTask?.cancel()
        decodeTask = nil
        websocket?.close(sending: .normalClosure)
        websocket = nil
        heartBeatTimer?.invalidate()
        heartBeatTimer = nil
        danmuSet.removeAll()
        danmuSetClearTimer?.invalidate()
        danmuSetClearTimer = nil
    }

    private func setupHeartBeat() {
        heartBeatTimer?.invalidate()
        heartBeatTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true, block: { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sendHeartBeat()
            }
        })
        sendHeartBeat()
    }

    private func getHeartbeatPackage() -> Data {
        let data = "[object Object]".data(using: .utf8)!
        let header = LiveWSHeader.encode(operatorType: .heartBeat, data: data)
        return header
    }

    @objc private func sendHeartBeat() {
        websocket?.send(.data(getHeartbeatPackage()), completionHandler: { _ in })
    }

    private func sendJoinLiveRoom() {
        let mid = ApiRequest.getToken()?.mid ?? 0
        let package = AuthPackage(uid: mid, roomid: roomID, buvid: CookieHandler.shared.buvid3(), key: token)
        let data = LiveWSHeader.encode(operatorType: .auth, data: package.encode())
        websocket?.send(.data(data), completionHandler: { _ in })
    }
}

// MARK: Data parse

private struct LiveDanmuMessage: Sendable {
    let text: String
    let superChat: Bool
    var historyEntry: LiveDanmuHistoryEntry? = nil
}

private actor LiveDanmuDecoder {
    private let brotliDcompressor = BrotliDecompressor()

    func decode(_ data: Data) -> [LiveDanmuMessage] {
        var messages = [LiveDanmuMessage]()
        parseData(data: data, depth: 0, messages: &messages)
        return messages
    }

    private func parseData(data: Data, depth: Int, messages: inout [LiveDanmuMessage]) {
        guard depth < 16 else { return }
        var data = data
        while data.count >= 16 {
            guard !Task.isCancelled else { return }
            guard let header = LiveWSHeader.decode(data: data) else { return }
            let contentData = data.subdata(in: Int(header.headerSize)..<Int(header.size))
            let operatorType = OperatorType(rawValue: header.operatorType)
            switch operatorType {
            case .normal:
                if header.protocolType == 0 {
                    messages.append(contentsOf: parseNormalData(data: contentData))
                } else if let data = brotliDcompressor.decompressed(compressed: contentData) {
                    parseData(data: data, depth: depth + 1, messages: &messages)
                } else {
                    messages.append(contentsOf: parseNormalData(data: contentData))
                }
            default:
                break
            }
            data = Data(data.dropFirst(Int(header.size)))
        }
    }

    private func parseNormalData(data: Data) -> [LiveDanmuMessage] {
        var messages = [LiveDanmuMessage]()
        guard let dataStr = String(data: data, encoding: .utf8) else {
            print("decode fail")
            return []
        }
        dataStr.components(separatedBy: CharacterSet.controlCharacters)
            .map { JSON(parseJSON: $0) }
            .forEach { json in
                let cmd = json["cmd"].stringValue
                switch cmd {
                case "DANMU_MSG":
                    if let str = json["info"][1].string {
                        let info = json["info"]
                        let entry = LiveDanmuHistoryEntry(sender: info[0][15]["user"]["base"]["name"].string ?? info[2][1].stringValue,
                                                          text: str, timestamp: info[0][4].double.map { $0 / 1000 })
                        messages.append(LiveDanmuMessage(text: str, superChat: false, historyEntry: entry))
                    }
                case "DM_INTERACTION":
                    guard let data = json["data"]["data"].string else { return }
                    let comboArr = JSON(parseJSON: data)["combo"]
                    for combo in comboArr.arrayValue {
                        if let str = combo["content"].string {
                            messages.append(LiveDanmuMessage(text: str, superChat: false))
                        }
                    }
                case "SUPER_CHAT_MESSAGE":
                    if let str = json["data"]["message"].string {
                        let entry = LiveDanmuHistoryEntry(sender: json["data"]["user_info"]["uname"].stringValue,
                                                          text: str, timestamp: json["data"]["start_time"].double, highlighted: true)
                        messages.append(LiveDanmuMessage(text: str, superChat: true, historyEntry: entry))
                    }
                default:
                    break
                }
            }
        return messages
    }
}

extension LiveDanMuProvider {
    private func sentDanmuModel(_ model: DanmakuTextCellModel) {
        if enableDanmuRemoveDup {
            if danmuSet.contains(model.text) {
                return
            }
            danmuSet.insert(model.text)
        }
        onSendTextModel.send(model)
    }
}

// MARK: WebSocketDelegate

extension LiveDanMuProvider {
    func handleWebsocketEvent(event: WebSocketRequest.Event<URLSessionWebSocketTask.Message, Never>) {
        switch event.kind {
        case .connected:
            Logger.info("websocket connected")
            sendJoinLiveRoom()
            setupHeartBeat()
        case .disconnected:
            Logger.info("websocket disconnected")
        case let .receivedMessage(message):
            if case let .data(data) = message {
                incomingData?.yield(data)
            }
        default:
            Logger.warn(event)
        }
    }
}

private struct LiveWSHeader {
    var size: UInt32
    var headerSize: UInt16 = .init(UInt16(16).bigEndian)
    var protocolType: UInt16 = .init(UInt16(1).bigEndian)
    var operatorType: UInt32
    var sequence: UInt32 = .init(UInt32(1).bigEndian)

    static func encode(operatorType: OperatorType, data: Data) -> Data {
        let size = UInt32(data.count) + UInt32(MemoryLayout<LiveWSHeader>.size)
        let header = LiveWSHeader(size: size.bigEndian, operatorType: operatorType.value)
        var headerData = withUnsafePointer(to: header) { p in
            return Data(bytes: p, count: MemoryLayout<LiveWSHeader>.size)
        }
        headerData.append(data)
        return headerData
    }

    static func decode(data: Data) -> LiveWSHeader? {
        guard data.count >= 16 else { return nil }
        var header = data.withUnsafeBytes { $0.loadUnaligned(as: LiveWSHeader.self) }
        header.headerSize = header.headerSize.bigEndian
        header.protocolType = header.protocolType.bigEndian
        header.operatorType = header.operatorType.bigEndian
        header.sequence = header.sequence.bigEndian
        header.size = header.size.bigEndian
        guard header.headerSize >= 16,
              header.size >= header.headerSize,
              Int(header.size) <= data.count else { return nil }
        return header
    }
}

private enum OperatorType: UInt32 {
    case heartBeat = 2
    case heaerBeatReply = 3
    case normal = 5
    case auth = 7
    case authReply = 8

    var value: UInt32 { rawValue.bigEndian }
}

private struct AuthPackage: Encodable {
    let uid: Int
    let roomid: Int
    let protover = 3
    let buvid: String
    let platform = "web"
    let type = 2
    let key: String

    func encode() -> Data {
        try! JSONEncoder().encode(self)
    }
}

extension WebRequest.EndPoint {
    static let getDanmuInfo = "https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo"
}

extension WebRequest {
    struct DanmuServerInfo: Codable {
        struct Host: Codable {
            let host: String
            let port: Int
            let wss_port: Int
            let ws_port: Int
        }

        let token: String
        let host_list: [Host]
    }

    static func requestDanmuServerInfo(roomID: Int) async throws -> DanmuServerInfo {
        let resp: DanmuServerInfo = try await request(url: EndPoint.getDanmuInfo, parameters: ["id": roomID])
        return resp
    }
}
