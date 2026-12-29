import Alamofire
import Foundation
import SwiftyJSON

// A generation also rejects A -> B -> A completions, even when the credentials match again.
@MainActor private final class VideoActionSession: NSObject {
    static let shared = VideoActionSession()
    private(set) var generation = UUID()

    override private init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(accountChanged),
                                               name: AccountManager.didUpdateNotification, object: nil)
    }

    @objc private func accountChanged() { generation = UUID() }
}

@MainActor struct VideoActionAccount {
    static var sessionGeneration: UUID { VideoActionSession.shared.generation }
    private let generation: UUID
    private let token: LoginToken
    private let cookieHeader: String
    private let csrf: String

    static func capture() throws -> VideoActionAccount {
        let generation = sessionGeneration
        guard let account = AccountManager.shared.activeAccount,
              let csrf = CookieHandler.shared.csrf(), !csrf.isEmpty else {
            throw RequestError.statusFail(code: -101, message: String(localized: "请先登录后重试"))
        }
        let cookies = CookieHandler.shared.getCookie(forURL: "https://api.bilibili.com")
        let header = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"] ?? ""
        guard !header.isEmpty else {
            throw RequestError.statusFail(code: -101, message: String(localized: "登录凭据不可用，请重新登录"))
        }
        return VideoActionAccount(generation: generation, token: account.token, cookieHeader: header, csrf: csrf)
    }

    var isCurrent: Bool {
        generation == VideoActionSession.shared.generation &&
            AccountManager.shared.activeAccount?.token == token && CookieHandler.shared.csrf() == csrf
    }

    func requireCurrent() throws {
        try Task.checkCancellation()
        guard isCurrent else { throw CancellationError() }
    }

    fileprivate var headers: [String: String] { ["Cookie": cookieHeader] }
    fileprivate var mid: Int { token.mid }
    fileprivate var accessToken: String { token.accessToken }
}

struct VideoActionFavorite: Decodable, Sendable {
    let id: Int
    let title: String
}

extension WebRequest {
    @MainActor private static func videoActionRequest<Value: Sendable>(
        method: HTTPMethod, url: String, parameters: Parameters, account: VideoActionAccount,
        appAPI: Bool = false, payload: @escaping @MainActor @Sendable (JSON) throws -> Value
    ) async throws -> Value {
        try account.requireCurrent()
        let cancellation = RequestCancellation()
        return try await withTaskCancellationHandler {
            let result: Result<Value, RequestError> = await withCheckedContinuation { continuation in
                let complete: @MainActor @Sendable (Result<JSON, RequestError>) -> Void = { response in
                    continuation.resume(returning: response.flatMap { json in
                        do { return .success(try payload(json)) }
                        catch { return .failure(.decodeFail(message: error.localizedDescription)) }
                    })
                }
                if appAPI {
                    var parameters = parameters
                    parameters["access_key"] = account.accessToken
                    ApiRequest.requestJSON(url, method: method, parameters: parameters, auth: false,
                                           cancellation: cancellation, session: NoCookieSession.session, complete: complete)
                } else {
                    // requestJSON injects CSRF synchronously above any signing suspension. Cookies are pinned.
                    requestJSON(method: method, url: url, parameters: parameters, headers: account.headers,
                                noCookie: true, cancellation: cancellation, complete: complete)
                }
            }
            try account.requireCurrent()
            return try result.get()
        } onCancel: { cancellation.cancel() }
    }

    @MainActor private static func videoActionData(url: String, parameters: Parameters = [:],
                                                   account: VideoActionAccount) async throws -> Data {
        try await videoActionRequest(method: .get, url: url, parameters: parameters, account: account) {
            try $0.rawData()
        }
    }

    @MainActor private static func videoActionWrite(url: String, parameters: Parameters,
                                                    account: VideoActionAccount, appAPI: Bool = false) async throws {
        // The transport has already validated the business code; writes do not require a payload.
        try await videoActionRequest(method: .post, url: url, parameters: parameters, account: account, appAPI: appAPI) { _ in }
    }

    @MainActor static func requestVideoToViewContains(aid: Int, account: VideoActionAccount) async throws -> Bool {
        struct Item: Decodable { let aid: Int }
        struct Response: Decodable { let list: [Item]? }
        let data = try await videoActionData(url: "https://api.bilibili.com/x/v2/history/toview", account: account)
        return try JSONDecoder().decode(Response.self, from: data).list?.contains { $0.aid == aid } ?? false
    }

    @MainActor static func requestToView(account: VideoActionAccount) async throws -> [ToViewData] {
        struct Response: Decodable { let list: [ToViewData]? }
        let data = try await videoActionData(url: "https://api.bilibili.com/x/v2/history/toview", account: account)
        return try JSONDecoder().decode(Response.self, from: data).list ?? []
    }

    @MainActor static func requestAddToView(aid: Int, account: VideoActionAccount) async throws {
        try await videoActionWrite(url: "https://api.bilibili.com/x/v2/history/toview/add",
                                   parameters: ["aid": aid], account: account)
    }

    @MainActor static func requestRemoveToView(aid: Int, account: VideoActionAccount) async throws {
        try await videoActionWrite(url: "https://api.bilibili.com/x/v2/history/toview/del",
                                   parameters: ["aid": aid], account: account)
    }

    @MainActor static func requestClearViewedToView(account: VideoActionAccount) async throws {
        try await videoActionWrite(url: "https://api.bilibili.com/x/v2/history/toview/del",
                                   parameters: ["viewed": "true"], account: account)
    }

    @MainActor static func requestQuickFavoriteList(account: VideoActionAccount) async throws -> [VideoActionFavorite] {
        struct Response: Decodable { let list: [VideoActionFavorite]? }
        let data = try await videoActionData(url: "https://api.bilibili.com/x/v3/fav/folder/created/list-all",
                                            parameters: ["up_mid": account.mid], account: account)
        return try JSONDecoder().decode(Response.self, from: data).list ?? []
    }

    @MainActor static func requestQuickFavorite(aid: Int, folderID: Int, account: VideoActionAccount) async throws {
        try await videoActionWrite(url: "https://api.bilibili.com/x/v3/fav/resource/deal",
                                   parameters: ["rid": aid, "type": 2, "add_media_ids": folderID], account: account)
    }

    @MainActor static func requestQuickDislike(aid: Int, account: VideoActionAccount) async throws {
        try await videoActionWrite(url: "https://app.biliapi.net/x/v2/view/dislike",
                                   parameters: ["aid": aid, "dislike": 0], account: account, appAPI: true)
    }
}
