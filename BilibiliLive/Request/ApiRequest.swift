//
//  ApiRequest.swift
//  BilibiliLive
//
//  Created by yicheng on 2021/4/25.
//

import Alamofire
import CryptoKit
import Foundation
import SwiftyJSON

struct LoginToken: Codable, Equatable, Sendable {
    let mid: Int
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    var expireDate: Date?
}

enum ApiRequest {
    static let appkey = "5ae412b53418aac5"
    static let appsec = "5b9cf6c9786efd204dcf0c1ce2d08436"

    enum EndPoint {
        static let loginQR = "https://passport.bilibili.com/x/passport-tv-login/qrcode/auth_code"
        static let verifyQR = "https://passport.bilibili.com/x/passport-tv-login/qrcode/poll"
        static let refresh = "https://passport.bilibili.com/api/v2/oauth2/refresh_token"
        static let ssoCookie = "https://passport.bilibili.com/api/login/sso"
        static let feed = "https://app.bilibili.com/x/v2/feed/index"
        static let season = "https://api.bilibili.com/pgc/view/v2/app/season"
    }

    enum LoginState {
        case success(token: LoginToken, cookies: [HTTPCookie])
        case fail
        case expire
        case waiting
    }

    static func getToken() -> LoginToken? {
        return AccountManager.currentToken
    }

    static func isLogin() -> Bool {
        return AccountManager.currentToken != nil
    }

    static func sign(for param: Parameters) -> Parameters {
        var newParam = param
        newParam["appkey"] = appkey
        newParam["ts"] = "\(Int(Date().timeIntervalSince1970))"
        newParam["local_id"] = "0"
        newParam["mobi_app"] = "iphone"
        newParam["device"] = "pad"
        newParam["device_name"] = "iPad"
        var rawParam = newParam
            .sorted(by: { $0.0 < $1.0 })
            .map({ "\($0.key)=\($0.value)" })
            .joined(separator: "&")
        rawParam.append(appsec)

        let md5 = Insecure.MD5
            .hash(data: rawParam.data(using: .utf8)!)
            .map { String(format: "%02hhx", $0) }
            .joined()
        newParam["sign"] = md5
        return newParam
    }

    @MainActor
    static func logout(complete: ((Result<Bool, Error>) -> Void)? = nil) {
        do {
            let remaining = try AccountManager.shared.activeAccount.map { try AccountManager.shared.removeAccount($0) } ?? false
            complete?(.success(remaining))
        } catch {
            complete?(.failure(error))
        }
    }

    static func requestJSON(_ url: URLConvertible,
                            method: HTTPMethod = .get,
                            parameters: Parameters = [:],
                            auth: Bool = true,
                            encoding: ParameterEncoding = URLEncoding.default,
                            cancellation: RequestCancellation? = nil,
                            session: Session = .default,
                            complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)? = nil)
    {
        var parameters = parameters
        let requestToken = auth ? getToken() : nil
        if auth {
            parameters["access_key"] = requestToken?.accessToken
        }
        parameters = sign(for: parameters)
        let request = session.request(url, method: method, parameters: parameters, encoding: encoding).validate(statusCode: 200..<300).responseData { response in
            MainActor.callSafely {
            cancellation?.finish()
            guard cancellation?.isCancelled != true else {
                complete?(.failure(.networkFail))
                return
            }
            switch response.result {
            case let .success(data):
                let json = JSON(data)
                guard json["code"].type == .number,
                      let errorCode = json["code"].int,
                      json["code"].double == Double(errorCode) else {
                    complete?(.failure(.decodeFail(message: "响应缺少有效的业务状态码")))
                    return
                }
                if errorCode != 0 {
                    if errorCode == -101, let requestToken {
                        AccountManager.shared.handleAuthenticationFailure(for: requestToken)
                        if !AccountManager.shared.isLoggedIn {
                            AppDelegate.shared.showLogin()
                        }
                    }
                    let message = json["message"].stringValue
                    print(errorCode, message)
                    complete?(.failure(.statusFail(code: errorCode, message: message)))
                    return
                }
                complete?(.success(json))
            case let .failure(err):
                print(err)
                complete?(.failure(.networkFail))
            }
            }
        }
        cancellation?.install { request.cancel() }
    }

    static func request<T: Decodable & SendableMetatype>(_ url: URLConvertible,
                                      method: HTTPMethod = .get,
                                      parameters: Parameters = [:],
                                      auth: Bool = true,
                                      encoding: ParameterEncoding = URLEncoding.default,
                                      decoder: JSONDecoder = JSONDecoder(),
                                      session: Session = .default,
                                      complete: (@MainActor @Sendable (Result<T, RequestError>) -> Void)?)
    {
        requestJSON(url, method: method, parameters: parameters, auth: auth, encoding: encoding, session: session) { result in
            switch result {
            case let .success(data):
                do {
                    let data = try data["data"].rawData()
                    let object = try decoder.decode(T.self, from: data)
                    complete?(.success(object))
                } catch let err {
                    print(err)
                    complete?(.failure(.decodeFail(message: err.localizedDescription + String(describing: err))))
                }
            case let .failure(err):
                complete?(.failure(err))
            }
        }
    }

    static func request<T: Decodable & SendableMetatype>(_ url: URLConvertible,
                                      method: HTTPMethod = .get,
                                      parameters: Parameters = [:],
                                      auth: Bool = true,
                                      encoding: ParameterEncoding = URLEncoding.default,
                                      decoder: JSONDecoder = JSONDecoder()) async throws -> sending T
    {
        let cancellation = RequestCancellation()
        let data: Data = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result: Result<Data, RequestError> = await withCheckedContinuation { continuation in
                requestJSON(url, method: method, parameters: parameters, auth: auth, encoding: encoding, cancellation: cancellation) { response in
                    switch response {
                    case let .success(json):
                        do {
                            continuation.resume(returning: .success(try json["data"].rawData()))
                        } catch {
                            continuation.resume(returning: .failure(.decodeFail(message: error.localizedDescription + String(describing: error))))
                        }
                    case let .failure(error):
                        continuation.resume(returning: .failure(error))
                    }
                }
            }
            try Task.checkCancellation()
            return try result.get()
        } onCancel: {
            cancellation.cancel()
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw RequestError.decodeFail(message: error.localizedDescription + String(describing: error))
        }
    }

    static func requestLoginQR(handler: (@MainActor @Sendable (String, String) -> Void)? = nil) {
        struct Resp: Codable, Sendable {
            let authCode: String
            let url: String
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        request(EndPoint.loginQR, method: .post, auth: false, decoder: decoder) {
            (result: Result<Resp, RequestError>) in
            switch result {
            case let .success(res):
                handler?(res.authCode, res.url)
            case let .failure(error):
                print(error)
            }
        }
    }

    struct LoginResp: Codable, Sendable {
        struct CookieInfo: Codable, Sendable {
            let domains: [String]
            let cookies: [Cookie]
            func toCookies() -> [HTTPCookie] {
                domains.map { domain in
                    cookies.compactMap { $0.toCookie(domain: domain) }
                }.reduce([], +)
            }
        }

        struct Cookie: Codable, Sendable {
            let name: String
            let value: String
            let httpOnly: Int
            let expires: Int

            func toCookie(domain: String) -> HTTPCookie? {
                HTTPCookie(properties: [.domain: domain,
                                        .name: name,
                                        .value: value,
                                        .expires: Date(timeIntervalSince1970: TimeInterval(expires)),
                                        HTTPCookiePropertyKey("HttpOnly"): httpOnly,
                                        .path: ""])
            }
        }

        var tokenInfo: LoginToken
        let cookieInfo: CookieInfo
    }

    static func verifyLoginQR(code: String, handler: (@MainActor @Sendable (LoginState) -> Void)? = nil) {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase

        request(EndPoint.verifyQR,
                method: .post, parameters: ["auth_code": code], auth: false, decoder: decoder, session: NoCookieSession.session)
        {
            (result: Result<LoginResp, RequestError>) in
            switch result {
            case var .success(res):
                res.tokenInfo.expireDate = Date().addingTimeInterval(TimeInterval(res.tokenInfo.expiresIn))
                let cookies = res.cookieInfo.toCookies()
                handler?(.success(token: res.tokenInfo, cookies: cookies))
            case let .failure(error):
                switch error {
                case let .statusFail(code, _):
                    switch code {
                    case 86038: handler?(.expire)
                    case 86039: handler?(.waiting)
                    default:
                        break
                    }
                default:
                    break
                }
            }
        }
    }

    static func refreshToken() {
        guard let original = getToken() else { return }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        request(EndPoint.refresh, method: .post, parameters: ["refresh_token": original.refreshToken, "access_key": original.accessToken], auth: false, decoder: decoder, session: NoCookieSession.session) {
            (result: Result<LoginResp, RequestError>) in
            switch result {
            case var .success(res):
                res.tokenInfo.expireDate = Date().addingTimeInterval(TimeInterval(res.tokenInfo.expiresIn))
                let cookies = res.cookieInfo.toCookies()
                AccountManager.shared.updateAccount(token: res.tokenInfo, replacing: original, cookies: cookies)
            case let .failure(err):
                print(err)
            }
        }
    }

    struct FeedResp: Codable {
        let items: [Items]

        struct Items: DisplayData, Codable {
            let can_play: Int?
            let title: String
            let param: String
            let args: Args
            let avatar_info: Avatar
            let player_args: PlayerArgs?
            let idx: Int
            let cover: String
            let goto: String
            let top_rcmd_reason: String?
            let bottom_rcmd_reason: String?
            let desc: String?
            let cover_left_text_1: String?
            let cover_left_text_2: String?
            let cover_left_text_3: String?
            let cover_right_text: String?

            static func == (lhs: Self, rhs: Self) -> Bool { lhs.param == rhs.param }

            func hash(into hasher: inout Hasher) { hasher.combine(param) }

            enum CodingKeys: String, CodingKey {
                case can_play, title, param, args, idx, cover, goto, top_rcmd_reason, bottom_rcmd_reason, desc, player_args
                case cover_left_text_1, cover_left_text_2, cover_left_text_3, cover_right_text
                case avatar_info = "avatar"
            }

            var ownerName: String {
                return args.up_name ?? ""
            }

            var pic: URL? {
                return URL(string: cover)
            }

            var date: String? {
                if let top_rcmd_reason {
                    return top_rcmd_reason
                }
                if let bottom_rcmd_reason {
                    return bottom_rcmd_reason
                }
                if let desc, desc.contains("·") {
                    return desc.components(separatedBy: "·").last?.trimmingCharacters(in: .whitespaces)
                }
                return nil
            }

            var avatar: URL? { URL(string: avatar_info.cover ?? "") }
            var overlay: DisplayOverlay? {
                var leftItems = [DisplayOverlay.DisplayOverlayItem]()
                var rightItems = [DisplayOverlay.DisplayOverlayItem]()
                if let text = cover_left_text_1 {
                    leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "play.rectangle", text: text))
                }
                if let text = cover_left_text_2 {
                    leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "list.bullet.rectangle", text: text))
                }
                if let text = cover_right_text ?? cover_left_text_3 {
                    rightItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: text))
                }
                return DisplayOverlay(leftItems: leftItems, rightItems: rightItems)
            }
        }

        struct Args: Codable, Hashable {
            let up_name: String?
//            let aid: Int?
        }

        struct Avatar: Codable, Hashable {
            let cover: String?
        }

        struct PlayerArgs: Codable, Hashable {
            let aid: Int?
            let cid: Int?
            let duration: Int?
            let type: String?

            enum CodingKeys: String, CodingKey {
                case aid, cid, duration, type
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                aid = Self.decodeInt(forKey: .aid, from: container)
                cid = Self.decodeInt(forKey: .cid, from: container)
                duration = Self.decodeInt(forKey: .duration, from: container)
                type = try? container.decodeIfPresent(String.self, forKey: .type)
            }

            private static func decodeInt(forKey key: CodingKeys, from container: KeyedDecodingContainer<CodingKeys>) -> Int? {
                if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
                    return value
                }
                if let value = try? container.decodeIfPresent(String.self, forKey: key) {
                    return Int(value)
                }
                return nil
            }
        }
    }

    static func getFeedsPage(lastIdx: Int = 0) async throws -> (items: [FeedResp.Items], nextIdx: Int?) {
        let idx = "\(lastIdx)"
        let resp: FeedResp = try await request(EndPoint.feed, parameters: ["idx": idx, "flush": "0", "column": "4", "device": "pad", "pull": idx == "0" ? "1" : "0"])
        return (resp.items.filter { $0.goto == "av" }.uniqued(), resp.items.last?.idx)
    }

    static func getFeeds(lastIdx: Int = 0) async throws -> [FeedResp.Items] {
        try await getFeedsPage(lastIdx: lastIdx).items
    }

    static func requestDislike(aid: Int, dislike: Bool) {
        requestJSON("https://app.biliapi.net/x/v2/view/dislike", method: .post, parameters: ["aid": aid, "dislike": dislike ? 0 : 1])
    }

    struct BangumiInfo: Codable, Hashable {
        struct Stat: Codable, Hashable {
            let coins, danmakus, favorite, favorites: Int
            let likes, reply, share, views: Int
        }

        struct Rights: Codable, Hashable {
            let area_limit: Int
            let ban_area_show: Int
        }

        struct UserStatus: Codable, Hashable {
            let follow: Int
            let follow_status: Int
        }

        let title: String
        let cover: String
        let evaluate: String?
        let season_id: Int
        let season_title: String
        let user_status: UserStatus
        let stat: Stat
        let rights: Rights
    }

    static func requestBangumiInfo(epid: Int) async throws -> BangumiInfo {
        let info: BangumiInfo = try await request(EndPoint.season, parameters: ["ep_id": "\(epid)"])
        return info
    }

    static func requestBangumiInfo(seasonID: Int) async throws -> BangumiInfo {
        let info: BangumiInfo = try await request(EndPoint.season, parameters: ["season_id": "\(seasonID)"])
        return info
    }

    struct UpSpaceListData: Codable, Hashable, DisplayData, PlayableData {
        let title: String
        let author: String
        let param: String
        let cover: URL?
        let play: Int
        let danmaku: Int
        let duration: Int
        let ctime: Int

        // PlayableData
        var aid: Int { return Int(param) ?? 0 }
        var cid: Int { return 0 }

        // DisplayData
        var ownerName: String {
            return author
        }

        var pic: URL? { return cover }
        var date: String? { DateFormatter.stringFor(timestamp: ctime) }
        var overlay: DisplayOverlay? {
            var leftItems = [DisplayOverlay.DisplayOverlayItem]()
            var rightItems = [DisplayOverlay.DisplayOverlayItem]()
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "play.rectangle", text: play == 0 ? "-" : play.numberString()))
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "list.bullet.rectangle", text: danmaku == 0 ? "-" : danmaku.numberString()))
            rightItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: TimeInterval(duration).timeString()))
            return DisplayOverlay(leftItems: leftItems, rightItems: rightItems)
        }
    }

    static func requestUpSpaceVideo(mid: Int, lastAid: Int?, pageSize: Int = 20, order: String = "pubdate") async throws -> [UpSpaceListData] {
        struct Resp: Codable {
            let item: [UpSpaceListData]
        }

        var param: Parameters = ["vmid": mid, "ps": pageSize, "actionKey": "appkey", "disable_rcmd": 0, "fnval": 976, "fnver": 0, "force_host": 0, "fourk": 1, "order": order, "player_net": 1, "qn": 120]
        if let lastAid {
            param["aid"] = lastAid
        }
        let resp: Resp = try await request("https://app.bilibili.com/x/v2/space/archive/cursor", parameters: param)
        return resp.item
    }
}
