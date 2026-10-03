import BiliNetwork

public typealias NVASession = BiliNetwork.NVASession

public func nvasocket(
    uuid: String,
    didConnect: (@Sendable (NVASession) -> Void)? = nil,
    didDisconnect: (@Sendable (NVASession) -> Void)? = nil,
    processor: (@Sendable (NVASession, NVASession.NVAFrame) -> Void)? = nil
) -> (@Sendable (HttpRequest) -> HttpResponse) {
    { request in
        guard request.method == "SETUP", request.headers["session"] != nil else {
            return .badRequest(.text("No setup"))
        }
        return .nva(NVAConfiguration(uuid: uuid, didConnect: didConnect,
            didDisconnect: didDisconnect, processor: processor))
    }
}
