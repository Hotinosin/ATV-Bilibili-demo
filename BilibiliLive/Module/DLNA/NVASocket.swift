//
//  NVASocket.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/11/25.
//

import Foundation
import Swifter
import SwiftyJSON
import Synchronization

public func nvasocket(
    uuid: String,
    didConnect: (@Sendable (NVASession) -> Void)? = nil,
    didDisconnect: (@Sendable (NVASession) -> Void)? = nil,
    processor: (@Sendable (NVASession, NVASession.NVAFrame) -> Void)? = nil
) -> (@Sendable (HttpRequest) -> HttpResponse) {
    return { request in
        guard request.method == "SETUP", let connectSession = request.headers["session"] else {
            return .badRequest(.text("No setup"))
        }

        let protocolSessionClosure: ((Socket) -> Void) = { socket in
            let session = NVASession(socket)
            func read() throws {
                while true {
                    let frame = try session.readFrame()
                    if frame.paramCount == 0 {
                        print("get pong")
                    } else {
                        if frame.isCommand {
                            processor?(session, frame)
                        }
                    }
                }
            }
            didConnect?(session)
            do {
                try read()
            } catch let err {
                Logger.warn("\(err)")
            }
            session.finish()
            didDisconnect?(session)
        }
        let header = ["Session": connectSession,
                      "NvaVersion": "1",
                      "Connection": "Keep-Alive",
                      "UUID": uuid,
                      "User-Agent": "Linux/3.0.0 UPnP/1.0 Platinum/1.0.5.13"]
        return HttpResponse.rawProtocol(200, "OK", header, "NVA", protocolSessionClosure)
    }
}

// Socket reads/writes use only its immutable descriptor: one protocol reader,
// serial writes, Mutex-protected state. Swifter alone owns Socket.close().
public final class NVASession: @unchecked Sendable, Hashable, Equatable {
    public static func == (lhs: NVASession, rhs: NVASession) -> Bool {
        lhs.socket == rhs.socket
    }

    private let currentVersion = Mutex<UInt32>(1)
    private let socketQueue = DispatchQueue(label: "nva-socket")
    private let active = Mutex(true)

    var isActive: Bool { active.withLock { $0 } }

    func finish() { active.withLock { $0 = false } }

    private func nextVersion() -> UInt32 {
        currentVersion.withLock { version in
            version &+= 1
            return version
        }
    }

    public struct NVAFrame: Sendable {
        // e0
        var isCommand = false
        var paramCount: Int = 0 // 2 or 3  0 menans ping
        var number: UInt32 = 0
        var version = 0x01
        var commandLength: UInt8 = 0
        var command: String = ""
        var actionLength: UInt8 = 0
        var action: String = ""
        var bodyLength: UInt32 = 0
        var body: String = ""
    }

    private enum FrameError: Error { case invalidFrame }

    private func readText(length: Int, reversed: Bool = false) throws -> String {
        let bytes = try socket.read(length: length)
        guard bytes.count == length,
              let text = String(bytes: reversed ? Array(bytes.reversed()) : bytes, encoding: .utf8)
        else { throw FrameError.invalidFrame }
        return text
    }

    func readFrame() throws -> NVAFrame {
        var frame = NVAFrame()
        let fst = try socket.read()
        frame.isCommand = fst == 0xe0
        frame.paramCount = try Int(socket.read())
        guard frame.paramCount <= 3 else { throw FrameError.invalidFrame }

        let versions = try socket.read(length: 4)
        guard versions.count == 4 else { throw FrameError.invalidFrame }
        let version = Data(versions).reversed().withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) })
        frame.version = Int(version)
        currentVersion.withLock { $0 = version }

        if frame.paramCount == 0 {
            // is ping
            return frame
        }
        _ = try socket.read() // 0x01
        frame.commandLength = try socket.read()
        frame.command = try readText(length: Int(frame.commandLength), reversed: true)

        if fst != 0xe0 || frame.paramCount == 1 {
            Logger.debug("reply: \(frame.command)")
            return frame
        }

        frame.actionLength = try socket.read()
        frame.action = try readText(length: Int(frame.actionLength))

        if frame.paramCount == 3 {
            let p3L = try socket.read(length: 4)
            guard p3L.count == 4 else { throw FrameError.invalidFrame }
            let part3Length = Data(p3L).reversed().withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) })
            frame.bodyLength = part3Length
            // NVA control JSON must not allocate unbounded memory from peer input.
            guard frame.bodyLength <= 1_048_576 else { throw FrameError.invalidFrame }
            frame.body = try readText(length: Int(frame.bodyLength))
        }

        return frame
    }

    private func writeData(prefix: Data, suffix: Data = Data()) {
        socketQueue.async { [weak self] in
            guard let self, self.isActive else { return }
            var data = prefix
            data.append(contentsOf: self.nextVersion().toUInt8s)
            data.append(suffix)
            do {
                try self.socket.writeData(data)
            } catch {
                Logger.warn("NVA write failed: \(error)")
            }
        }
    }

    func sendReply(content: [String: Any]) {
        guard let str = try? JSON(content).rawData(), str.count <= Int(UInt32.max) else {
            Logger.warn("Unable to encode NVA reply")
            return
        }
        let length = UInt32(str.count)
        var data = Data(length.toUInt8s)
        data.append(str)
        writeData(prefix: Data([0xc0, 0x01]), suffix: data)
    }

    func sendPing() {
        writeData(prefix: Data([0xe4, 0x00]))
    }

    func sendCommand(action: String, content: [String: Any]) {
        guard let str = try? JSON(content).rawData(), str.count <= Int(UInt32.max),
              let actionData = action.data(using: .ascii), actionData.count <= Int(UInt8.max)
        else {
            Logger.warn("Unable to encode NVA command")
            return
        }
        let length = UInt32(str.count)
        var arr = Data()
        let command = "Command".data(using: .ascii)!
        arr.append(0x01)
        arr.append(UInt8(command.count))
        arr.append(command)
        arr.append(UInt8(actionData.count))
        arr.append(actionData)

        arr.append(contentsOf: length.toUInt8s)
        arr.append(str)
        writeData(prefix: Data([0xe0, 0x03]), suffix: arr)
    }

    func sendEmpty() {
        writeData(prefix: Data([0xc0, 0x00]))
    }

    private let socket: Socket

    init(_ socket: Socket) {
        self.socket = socket
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(socket)
    }
}
