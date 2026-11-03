import Foundation
import NIOCore
import Synchronization

final class PendingCommands: Sendable {
    private struct State: Sendable {
        var count = 0
        var bytes = 0
    }
    private let state = Mutex(State())
    func reserve(bytes: Int) -> Bool {
        state.withLock { value in
            guard value.count < 64, bytes <= 4_194_304 - value.bytes else { return false }
            value.count += 1
            value.bytes += bytes
            return true
        }
    }
    func release(bytes: Int) {
        state.withLock { value in
            value.count -= 1
            value.bytes -= bytes
        }
    }
}

public final class NVASession: Sendable, Hashable {
    public struct NVAFrame: Sendable {
        public var isCommand = false
        public var paramCount = 0
        public var number: UInt32 = 0
        public var version = 1
        public var commandLength: UInt8 = 0
        public var command = ""
        public var actionLength: UInt8 = 0
        public var action = ""
        public var bodyLength: UInt32 = 0
        public var body = ""
    }
    enum FrameError: Error { case invalidFrame }
    private struct State: Sendable {
        var active = true
        var version: UInt32 = 1
        var pendingBytes = 0
    }
    private let state = Mutex(State())
    private static let pendingCommands = PendingCommands()
    private let channel: Channel
    init(channel: Channel) { self.channel = channel }
    public var isActive: Bool { state.withLock { $0.active } }
    // Reserve before capturing a frame on the main queue, across all casting sessions.
    public func enqueueCommand(frame: NVAFrame, processor: @escaping @MainActor @Sendable () -> Void) {
        let size = frame.body.utf8.count + frame.action.utf8.count + frame.command.utf8.count
        guard isActive else { return }
        guard Self.pendingCommands.reserve(bytes: size) else { finish(); return }
        DispatchQueue.main.async { [self] in
            defer { Self.pendingCommands.release(bytes: size) }
            guard isActive else { return }
            processor()
        }
    }
    public func finish() {
        let close = state.withLock { value in
            let wasActive = value.active
            value.active = false
            return wasActive
        }
        if close { channel.close(promise: nil) }
    }
    public static func == (lhs: NVASession, rhs: NVASession) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    static func decode(_ input: inout ByteBuffer) throws -> NVAFrame? {
        var bytes = input
        guard let prefix: UInt8 = bytes.readInteger(), let count: UInt8 = bytes.readInteger(),
              let version: UInt32 = bytes.readInteger() else { return nil }
        guard count <= 3 else { throw FrameError.invalidFrame }
        var frame = NVAFrame()
        frame.isCommand = prefix == 0xe0
        frame.paramCount = Int(count)
        frame.version = Int(version)
        if count > 0 {
            guard let _: UInt8 = bytes.readInteger(), let length: UInt8 = bytes.readInteger(),
                  let command = bytes.readBytes(length: Int(length)) else { return nil }
            guard let text = String(bytes: command.reversed(), encoding: .utf8) else { throw FrameError.invalidFrame }
            frame.commandLength = length; frame.command = text
            if frame.isCommand && count > 1 {
                guard let actionLength: UInt8 = bytes.readInteger(),
                      let action = bytes.readBytes(length: Int(actionLength)) else { return nil }
                guard let text = String(bytes: action, encoding: .utf8) else { throw FrameError.invalidFrame }
                frame.actionLength = actionLength; frame.action = text
                if count == 3 {
                    guard let bodyLength: UInt32 = bytes.readInteger() else { return nil }
                    guard bodyLength <= 1_048_576 else { throw FrameError.invalidFrame }
                    guard let body = bytes.readBytes(length: Int(bodyLength)) else { return nil }
                    guard let text = String(bytes: body, encoding: .utf8) else { throw FrameError.invalidFrame }
                    frame.bodyLength = bodyLength; frame.body = text
                }
            }
        }
        input = bytes
        return frame
    }
    func receive(_ frame: NVAFrame) { state.withLock { $0.version = UInt32(frame.version) } }
    private func write(prefix: [UInt8], suffix: Data = Data()) {
        let size = prefix.count + 4 + suffix.count
        let accepted = state.withLock { value in
            guard value.active, size <= 1_048_576, value.pendingBytes <= 1_048_576 - size else { return false }
            value.pendingBytes += size
            return true
        }
        guard accepted else { finish(); return }
        channel.eventLoop.execute { [self] in
            guard isActive, channel.isActive, channel.isWritable else {
                state.withLock { $0.pendingBytes -= size }; finish(); return
            }
            let version = state.withLock { value in value.version &+= 1; return value.version }
            var bytes = channel.allocator.buffer(capacity: size)
            bytes.writeBytes(prefix); bytes.writeInteger(version); bytes.writeBytes(suffix)
            channel.writeAndFlush(bytes).whenComplete { [self] result in
                state.withLock { $0.pendingBytes -= size }
                if case .failure = result { finish() }
            }
        }
    }
    public func sendReply(content: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(content), let body = try? JSONSerialization.data(withJSONObject: content) else { return }
        var suffix = ByteBufferAllocator().buffer(capacity: body.count + 4)
        guard body.count <= 1_048_576 else { finish(); return }
        suffix.writeInteger(UInt32(body.count)); suffix.writeBytes(body)
        write(prefix: [0xc0, 1], suffix: Data(suffix.readableBytesView))
    }
    public func sendCommand(action: String, content: [String: Any]) {
        guard let action = action.data(using: .ascii), action.count <= 255,
              JSONSerialization.isValidJSONObject(content), let body = try? JSONSerialization.data(withJSONObject: content) else { return }
        guard body.count <= 1_048_576 else { finish(); return }
        var suffix = ByteBufferAllocator().buffer(capacity: body.count + action.count + 13)
        suffix.writeBytes([1, 7]); suffix.writeString("Command")
        suffix.writeInteger(UInt8(action.count)); suffix.writeBytes(action)
        suffix.writeInteger(UInt32(body.count)); suffix.writeBytes(body)
        write(prefix: [0xe0, 3], suffix: Data(suffix.readableBytesView))
    }
    public func sendPing() { write(prefix: [0xe4, 0]) }
    public func sendEmpty() { write(prefix: [0xc0, 0]) }
}

public struct NVAConfiguration: Sendable {
    public let uuid: String
    public let didConnect: (@Sendable (NVASession) -> Void)?
    public let didDisconnect: (@Sendable (NVASession) -> Void)?
    public let processor: (@Sendable (NVASession, NVASession.NVAFrame) -> Void)?
    public init(uuid: String, didConnect: (@Sendable (NVASession) -> Void)? = nil,
                didDisconnect: (@Sendable (NVASession) -> Void)? = nil,
                processor: (@Sendable (NVASession, NVASession.NVAFrame) -> Void)? = nil) {
        self.uuid = uuid; self.didConnect = didConnect; self.didDisconnect = didDisconnect; self.processor = processor
    }
}

final class NVAHandler: ChannelDuplexHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundIn = ByteBuffer
    private let session: NVASession
    private let configuration: NVAConfiguration
    private var bytes = ByteBufferAllocator().buffer(capacity: 1024)
    private let idleTimeout: TimeAmount
    private var deadline: Scheduled<Void>?
    init(channel: Channel, configuration: NVAConfiguration, idleTimeout: TimeAmount = .seconds(120)) {
        self.session = NVASession(channel: channel); self.configuration = configuration
        self.idleTimeout = idleTimeout
    }
    private func resetDeadline(context: ChannelHandlerContext) {
        deadline?.cancel()
        let session = session
        deadline = context.eventLoop.scheduleTask(in: idleTimeout) { session.finish() }
    }
    func handlerAdded(context: ChannelHandlerContext) {
        resetDeadline(context: context)
        configuration.didConnect?(session)
    }
    func handlerRemoved(context: ChannelHandlerContext) { deadline?.cancel(); deadline = nil }
    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        resetDeadline(context: context)
        context.write(data, promise: promise)
    }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var input = unwrapInboundIn(data)
        if input.readableBytes > 0 { resetDeadline(context: context) }
        guard bytes.readableBytes + input.readableBytes <= 1_049_088 else { session.finish(); return }
        bytes.writeBuffer(&input)
        do {
            while session.isActive, let frame = try NVASession.decode(&bytes) {
                session.receive(frame)
                if frame.isCommand && frame.paramCount > 0 { configuration.processor?(session, frame) }
            }
            bytes.discardReadBytes()
        } catch { session.finish() }
    }
    func channelInactive(context: ChannelHandlerContext) {
        deadline?.cancel(); deadline = nil
        session.finish(); configuration.didDisconnect?(session); context.fireChannelInactive()
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) { session.finish() }
}
