//
//  WebRequest.swift
//  BilibiliLive
//
//  Created by yicheng on 2021/4/29.
//  ## [2026-12-30]
//  - Bootstrap each logged-in web session without sharing its temporary cookie jar.
//

import Alamofire
import Foundation
import SwiftProtobuf
import SwiftyJSON
import Synchronization

enum RequestError: LocalizedError {
    case networkFail
    case statusFail(code: Int, message: String)
    case decodeFail(message: String)

    var errorDescription: String? {
        switch self {
        case .networkFail: return "网络请求失败，请检查网络后重试"
        case let .statusFail(code, message): return "\(message)（\(code)）"
        case let .decodeFail(message): return message
        }
    }
}

enum ValidationError: Error {
    case argumentInvalid(message: String)
}

struct PlayURLRequestOptions: Hashable, Sendable {
    let qn: Int
    let fnval: Int
    let enableFourK: Bool
    let supportMultiAudio: Bool

    var requestedFnval: Int { Settings.disableAV1 ? fnval & ~1024 : fnval }

    static let regular = PlayURLRequestOptions(qn: 127,
                                               fnval: 976,
                                               enableFourK: true,
                                               supportMultiAudio: true)
    static let featuredPreview = PlayURLRequestOptions(qn: 64,
                                                       fnval: 16,
                                                       enableFourK: false,
                                                       supportMultiAudio: false)
}

enum NoCookieSession {
    static let session: Session = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 10
        config.timeoutIntervalForRequest = 10
        return Session(configuration: config)
    }()
}

enum WebSession {
    static let session: Session = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForResource = 10
        config.timeoutIntervalForRequest = 10
        return Session(configuration: config)
    }()
}

final class RequestCancellation: Sendable {
    private struct State {
        var cancelled = false
        var finished = false
        var action: (@Sendable () -> Void)?
    }
    private let state = Mutex(State())

    var isCancelled: Bool {
        state.withLock { $0.cancelled }
    }

    func install(_ action: @escaping @Sendable () -> Void) {
        let immediateAction: (@Sendable () -> Void)? = state.withLock {
            if $0.cancelled { return action }
            if !$0.finished { $0.action = action }
            return nil
        }
        immediateAction?()
    }

    func cancel() {
        // Invoke outside the lock: cancellation can synchronously complete a request.
        let action = state.withLock {
            $0.cancelled = true
            let action = $0.action
            $0.action = nil
            return action
        }
        action?()
    }

    func finish() {
        state.withLock {
            $0.finished = true
            $0.action = nil
        }
    }
}

enum WebRequest {
    private static func cancellableRequest<T: Sendable>(
        _ operation: (RequestCancellation, @escaping @Sendable (Result<T, RequestError>) -> Void) -> Void
    ) async throws -> T {
        let cancellation = RequestCancellation()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result: Result<T, RequestError> = await withCheckedContinuation { continuation in
                operation(cancellation) { continuation.resume(returning: $0) }
            }
            try Task.checkCancellation()
            return try result.get()
        } onCancel: {
            cancellation.cancel()
        }
    }

    enum EndPoint {
        static let related = "https://api.bilibili.com/x/web-interface/archive/related"
        static let topFeedRecommend = "https://api.bilibili.com/x/web-interface/wbi/index/top/feed/rcmd"
        static let logout = "https://passport.bilibili.com/login/exit/v2"
        static let info = "https://api.bilibili.com/x/web-interface/view"
        static let fav = "https://api.bilibili.com/x/v3/fav/resource/list"
        static let favList = "https://api.bilibili.com/x/v3/fav/folder/created/list-all"
        static let favFolderCollectedList = "https://api.bilibili.com/x/v3/fav/folder/collected/list"
        static let favSeason = "https://api.bilibili.com/x/space/fav/season/list"
        static let reportHistory = "https://api.bilibili.com/x/v2/history/report"
        static let heartbeat = "https://api.bilibili.com/x/click-interface/web/heartbeat"
        static let upSpace = "https://api.bilibili.com/x/space/wbi/arc/search"
        static let like = "https://api.bilibili.com/x/web-interface/archive/like"
        static let likeStatus = "https://api.bilibili.com/x/web-interface/archive/has/like"
        static let coin = "https://api.bilibili.com/x/web-interface/coin/add"
        static let playerInfo = "https://api.bilibili.com/x/player/wbi/v2"
        static let playUrl = "https://api.bilibili.com/x/player/wbi/playurl"
        static let pcgPlayUrl = "https://api.bilibili.com/pgc/player/web/playurl"
        static let bangumiSeason = "https://bangumi.bilibili.com/view/web_api/season"
        static let userEpisodeInfo = "https://api.bilibili.com/pgc/season/episode/web/info"
        static let danmuWebView = "https://api.bilibili.com/x/v2/dm/web/view"
        static let danmuList = "https://api.bilibili.com/x/v2/dm/list/seg.so"
//        static let spi = "https://api.bilibili.com/x/frontend/finger/spi"
    }

    static func requestData(method: HTTPMethod = .get,
                            url: URLConvertible,
                            parameters: Parameters = [:],
                            headers: [String: String]? = nil,
                            noCookie: Bool = false,
                            cancellation: RequestCancellation? = nil,
                            complete: (@Sendable (Result<Data, RequestError>) -> Void)? = nil)
    {
        var parameters = parameters
        if method != .get {
            parameters["biliCSRF"] = CookieHandler.shared.csrf()
            parameters["csrf"] = CookieHandler.shared.csrf()
        }

        var afheaders = HTTPHeaders()
        if let headers {
            for (k, v) in headers {
                afheaders.add(HTTPHeader(name: k, value: v))
            }
        }

        if !afheaders.contains(where: { $0.name == "User-Agent" }) {
            afheaders.add(.userAgent(Keys.userAgent))
        }

        if !afheaders.contains(where: { $0.name == "Referer" }) {
            afheaders.add(HTTPHeader(name: "Referer", value: Keys.referer))
        }

        let session = noCookie ? NoCookieSession.session : WebSession.session

        let completionHandler: @Sendable (AFDataResponse<Data>) -> Void = { response in
            cancellation?.finish()
            guard cancellation?.isCancelled != true else {
                complete?(.failure(.networkFail))
                return
            }
            switch response.result {
            case let .success(data):
                complete?(.success(data))
            case let .failure(err):
                print(err)
                complete?(.failure(.networkFail))
            }
        }

        let requestHeaders = afheaders
        let unsignedRequest: URLRequest
        do {
            unsignedRequest = try URLEncoding.default.encode(
                URLRequest(url: url, method: method, headers: requestHeaders), with: parameters
            )
        } catch {
            cancellation?.finish()
            complete?(.failure(.networkFail))
            return
        }
        addWbiSign(method: method, url: url, parameters: parameters, cancellation: cancellation ?? RequestCancellation()) { wbiSign in
            guard cancellation?.isCancelled != true else {
                complete?(.failure(.networkFail))
                return
            }
            let request: DataRequest
            if let wbiSign {
                request = session.request(wbiSign,
                                method: method,
                                encoding: URLEncoding.default,
                                headers: requestHeaders)
                    .validate(statusCode: 200..<300)
                    .responseData(completionHandler: completionHandler)
            } else {
                request = session.request(unsignedRequest)
                    .validate(statusCode: 200..<300)
                    .responseData(completionHandler: completionHandler)
            }
            cancellation?.install { request.cancel() }
        }
    }

    static func requestJSON(method: HTTPMethod = .get,
                            url: URLConvertible,
                            parameters: Parameters = [:],
                            headers: [String: String]? = nil,
                            dataObj: String = "data",
                            noCookie: Bool = false,
                            cancellation: RequestCancellation? = nil,
                            complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)? = nil)
    {
        let requestDescription = String(describing: url)
        requestData(method: method, url: url, parameters: parameters, headers: headers, noCookie: noCookie, cancellation: cancellation) { response in
            MainActor.callSafely {
                switch response {
                case let .success(data):
                    do {
                        complete?(.success(try parseJSONResponse(data, dataObj: dataObj, requestDescription: requestDescription)))
                    } catch let error as RequestError {
                        complete?(.failure(error))
                    } catch {
                        complete?(.failure(.decodeFail(message: error.localizedDescription)))
                    }
                case let .failure(err):
                    complete?(.failure(err))
                }
            }
        }
    }

    private static func parseJSONResponse(_ data: Data, dataObj: String, requestDescription: String) throws -> sending JSON {
        let json = JSON(data)
        guard json["code"].type == .number,
              let errorCode = json["code"].int,
              json["code"].double == Double(errorCode) else {
            throw RequestError.decodeFail(message: "响应缺少有效的业务状态码")
        }
        if errorCode != 0 {
            let message = json["message"].stringValue
            print(errorCode, message)
            if errorCode == -352 {
                Logger.warn("WbiSign error (code=-352), clearing cache. URL: \(requestDescription)")
                WbiKeysCache.shared.clear()
            }
            throw RequestError.statusFail(code: errorCode, message: message)
        }
        #if DEBUG
            print("\(requestDescription) response: \(json)")
        #endif
        return json[dataObj]
    }

    static func request<T: Decodable & SendableMetatype>(method: HTTPMethod = .get,
                                      url: URLConvertible,
                                      parameters: Parameters = [:],
                                      headers: [String: String]? = nil,
                                      decoder: JSONDecoder? = nil,
                                      dataObj: String = "data",
                                      noCookie: Bool = false,
                                      cancellation: RequestCancellation? = nil,
                                      complete: (@MainActor @Sendable (Result<T, RequestError>) -> Void)?)
    {
        requestJSON(method: method, url: url, parameters: parameters, headers: headers, dataObj: dataObj, noCookie: noCookie, cancellation: cancellation) { response in
            switch response {
            case let .success(data):
                do {
                    let data = try data.rawData()
                    let object = try (decoder ?? JSONDecoder()).decode(T.self, from: data)
                    complete?(.success(object))
                } catch let err {
                    Logger.warn("decode fail: \(err)")
                    complete?(.failure(.decodeFail(message: err.localizedDescription + String(describing: err))))
                }
            case let .failure(err):
                Logger.warn("request fail: \(err)")
                complete?(.failure(err))
            }
        }
    }

    @MainActor static func requestIndex(completion: (@MainActor () -> Void)? = nil) {
        guard let account = AccountManager.shared.activeAccount else {
            completion?()
            return
        }
        let generation = VideoActionAccount.sessionGeneration
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 4
        configuration.timeoutIntervalForResource = 4
        guard let storage = configuration.httpCookieStorage else {
            completion?()
            return
        }
        account.cookies.compactMap { $0.makeHTTPCookie() }.forEach { storage.setCookie($0) }
        let initialNames = Set((storage.cookies ?? []).map(\.name))
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: URL(string: "https://www.bilibili.com/")!)
        request.setValue(Keys.userAgent, forHTTPHeaderField: "User-Agent")
        Task { @MainActor in
            defer {
                session.finishTasksAndInvalidate()
                completion?()
            }
            guard let (_, response) = try? await session.data(for: request),
                  let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  VideoActionAccount.sessionGeneration == generation else { return }
            let updates = (storage.cookies ?? []).map(StoredCookie.init).filter {
                let domain = $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                return (domain == "bilibili.com" || domain.hasSuffix(".bilibili.com")) && !initialNames.contains($0.name)
            }
            AccountManager.shared.saveIndexCookies(updates, for: account.token)
        }
    }

    static func requestPB<T: SwiftProtobuf.Message>(method: HTTPMethod = .get,
                                                    url: URLConvertible,
                                                    parameters: Parameters = [:],
                                                    headers: [String: String]? = nil,
                                                    noCookie: Bool = false,
                                                    cancellation: RequestCancellation? = nil,
                                                    complete: (@Sendable (Result<T, RequestError>) -> Void)? = nil)
    {
        requestData(method: method, url: url, parameters: parameters, headers: headers, noCookie: noCookie, cancellation: cancellation) { response in
            switch response {
            case let .success(data):
                do {
                    let protobufObject = try T(serializedBytes: data)
                    complete?(.success(protobufObject))
                } catch let err {
                    Logger.warn("Protobuf parsing error: \(err.localizedDescription)")
                    complete?(.failure(.decodeFail(message: "probobuf decode error: \(err)")))
                }
            case let .failure(err):
                complete?(.failure(err))
            }
        }
    }

    static func requestJSON(method: HTTPMethod = .get,
                            url: URLConvertible,
                            parameters: Parameters = [:],
                            headers: [String: String]? = nil) async throws -> sending JSON
    {
        return try await requestJSONValue(method: method, url: url, parameters: parameters, headers: headers, dataObj: "data", noCookie: false)
    }

    private static func requestJSONValue(method: HTTPMethod, url: URLConvertible, parameters: Parameters,
                                         headers: [String: String]?, dataObj: String, noCookie: Bool) async throws -> sending JSON
    {
        let data: Data = try await cancellableRequest { cancellation, completion in
            requestData(method: method, url: url, parameters: parameters, headers: headers, noCookie: noCookie, cancellation: cancellation, complete: completion)
        }
        return try parseJSONResponse(data, dataObj: dataObj, requestDescription: String(describing: url))
    }

    static func request<T: Decodable & SendableMetatype>(method: HTTPMethod = .get,
                                      url: URLConvertible,
                                      parameters: Parameters = [:],
                                      headers: [String: String]? = nil,
                                      decoder: JSONDecoder? = nil,
                                      noCookie: Bool = false,
                                      dataObj: String = "data") async throws -> sending T
    {
        let json: JSON
        do {
            json = try await requestJSONValue(method: method, url: url, parameters: parameters, headers: headers, dataObj: dataObj, noCookie: noCookie)
        } catch {
            Logger.warn("request fail: \(error)")
            throw error
        }
        do {
            return try (decoder ?? JSONDecoder()).decode(T.self, from: json.rawData())
        } catch {
            Logger.warn("decode fail: \(error)")
            throw RequestError.decodeFail(message: error.localizedDescription + String(describing: error))
        }
    }

    static func requestPB<T: SwiftProtobuf.Message>(method: HTTPMethod = .get,
                                                    url: URLConvertible,
                                                    parameters: Parameters = [:],
                                                    headers: [String: String]? = nil,
                                                    noCookie: Bool = false,
                                                    dataObj _: String = "data") async throws -> T
    {
        return try await cancellableRequest { cancellation, completion in
            requestPB(method: method, url: url, parameters: parameters, headers: headers, noCookie: noCookie, cancellation: cancellation, complete: completion)
        }
    }
}

// MARK: - Video

extension WebRequest {
    static func requestBangumiInfo(epid: Int) async throws -> BangumiInfo {
        let info: BangumiInfo = try await request(url: "https://api.bilibili.com/pgc/view/web/season", parameters: ["ep_id": epid], dataObj: "result")
        return info
    }

    static func requestBangumiInfo(seasonID: Int) async throws -> BangumiInfo {
        let res: BangumiInfo = try await request(url: "https://api.bilibili.com/pgc/view/web/season", parameters: ["season_id": seasonID], dataObj: "result")
        return res
    }

    static func requestBangumiSeasonView(epid: Int) async throws -> BangumiSeasonView {
        let info: BangumiSeasonView = try await request(url: EndPoint.bangumiSeason, parameters: ["ep_id": epid], dataObj: "result")
        return info
    }

    static func requestBangumiSeasonView(seasonID: Int) async throws -> BangumiSeasonView {
        let info: BangumiSeasonView = try await request(url: EndPoint.bangumiSeason, parameters: ["season_id": seasonID], dataObj: "result")
        return info
    }

    static func requestUserEpisodeInfo(epid: Int) async throws -> UserEpisodeInfo {
        try await request(url: EndPoint.userEpisodeInfo, parameters: ["ep_id": epid])
    }

    static func requestHistory(complete: (@MainActor @Sendable ([HistoryData]) -> Void)?) {
        request(url: "https://api.bilibili.com/x/v2/history") {
            (result: Result<[HistoryData], RequestError>) in
            if let data = try? result.get() {
                complete?(data)
            }
        }
    }

    static func requestTopFeedRecommend(pageIndex: Int, pageSize: Int = 12) async throws -> WebTopFeedRecommendResponse {
        let pageIndex = max(pageIndex, 1)
        let pageSize = min(max(pageSize, 1), 30)
        let fetchRow = 1 + (pageIndex - 1) * pageSize

        return try await request(url: EndPoint.topFeedRecommend,
                                 parameters: ["fresh_type": 4,
                                              "ps": pageSize,
                                              "fresh_idx": pageIndex,
                                              "fresh_idx_1h": pageIndex,
                                              "brush": pageIndex,
                                              "fetch_row": fetchRow,
                                              "web_location": 1430650])
    }

    static func requestPlayerInfo(aid: Int, cid: Int) async throws -> PlayerInfo {
        try await request(url: EndPoint.playerInfo, parameters: ["aid": aid, "cid": cid])
    }

    struct OnlineCount: Decodable {
        struct Visibility: Decodable {
            let total: Bool
        }
        let total: String
        let show_switch: Visibility
    }

    static func requestOnlineCount(aid: Int, cid: Int) async throws -> OnlineCount {
        try await request(url: "https://api.bilibili.com/x/player/online/total",
                          parameters: ["aid": aid, "cid": cid])
    }

    static func requestRelatedVideo(aid: Int, complete: (@MainActor @Sendable ([VideoDetail.Info]) -> Void)? = nil) {
        request(method: .get, url: EndPoint.related, parameters: ["aid": aid]) {
            (result: Result<[VideoDetail.Info], RequestError>) in
            if let details = try? result.get() {
                complete?(details)
            }
        }
    }

    static func requestDetailVideo(aid: Int) async throws -> VideoDetail {
        try await request(url: "https://api.bilibili.com/x/web-interface/view/detail", parameters: ["aid": aid])
    }

    static func requestFavVideosList() async throws -> [FavListData] {
        guard let mid = ApiRequest.getToken()?.mid else { return [] }
        struct Resp: Codable {
            let list: [FavListData]
        }
        let res: Resp = try await request(method: .get, url: EndPoint.favList, parameters: ["up_mid": mid])
        return res.list.map {
            $0.createBySelf = true
            return $0
        }
    }

    static func requestFavVideos(mid: String, page: Int) async throws -> [FavData] {
        struct Resp: Codable {
            let medias: [FavData]?
        }
        let res: Resp = try await request(method: .get, url: EndPoint.fav, parameters: ["media_id": mid, "ps": "20", "pn": page, "platform": "web"])
        return res.medias ?? []
    }

    @MainActor static func requestFavFolderCollectedList(
        onListReady: (@MainActor @Sendable ([FavListData]) -> Void)? = nil,
        onTitle: (@MainActor @Sendable (Int, String) -> Void)? = nil
    ) async throws -> [FavListData] {
        guard let mid = ApiRequest.getToken()?.mid else { return [] }
        struct Resp: Codable {
            let list: [FavListData]
            let has_more: Bool?
        }
        var result: [FavListData] = []
        var seen = Set<Int>()
        var page = 1
        while true {
            try Task.checkCancellation()
            let res: Resp = try await request(method: .get, url: EndPoint.favFolderCollectedList,
                parameters: ["up_mid": mid, "pn": page, "ps": 100, "platform": "web"])
            let added = res.list.filter { seen.insert($0.id).inserted }
            result.append(contentsOf: added)
            guard !added.isEmpty, res.has_more ?? (res.list.count == 100) else { break }
            page += 1
        }
        try Task.checkCancellation()
        onListReady?(result)
        let unresolved = result.filter { $0.title == "该合集已失效" }.map(\.id)
        let titles = await withTaskGroup(of: (Int, String?).self) { group in
            var iterator = unresolved.makeIterator()
            var titles: [Int: String] = [:]
            for _ in 0..<4 {
                if let id = iterator.next() {
                    group.addTask { (id, await requestFavSeasonTitle(id: id)) }
                }
            }
            for await (id, title) in group {
                if let title {
                    titles[id] = title
                    if !Task.isCancelled { onTitle?(id, title) }
                }
                if !Task.isCancelled, let next = iterator.next() {
                    group.addTask { (next, await requestFavSeasonTitle(id: next)) }
                }
            }
            return titles
        }
        try Task.checkCancellation()
        for folder in result {
            if let title = titles[folder.id] { folder.title = title }
        }
        return result
    }

    private static func requestFavSeasonTitle(id: Int) async -> String? {
        struct Metadata: Decodable, Sendable {
            struct Info: Decodable, Sendable { let title: String }
            let info: Info
        }
        do {
            let metadata: Metadata = try await request(url: EndPoint.favSeason,
                parameters: ["season_id": id, "pn": 1, "ps": 1, "platform": "web"])
            let title = metadata.info.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? nil : title
        } catch {
            Logger.warn("[favorites] collection metadata failed for \(id): \(error)")
            return nil
        }
    }

    static func requestFavSeason(seasonId: String, page: Int) async throws -> [FavData] {
        struct Resp: Codable {
            let medias: [FavData]?
        }
        let res: Resp = try await request(method: .get, url: EndPoint.favSeason, parameters: ["season_id": seasonId, "ps": "20", "pn": page, "platform": "web"])
        return res.medias ?? []
    }

    static func reportWatchHistory(aid: Int, cid: Int, currentTime: Int, epid: Int? = nil, seasonId: Int? = nil, subType: Int? = nil) {
        var parameters: Parameters = [
            "aid": aid,
            "cid": cid,
            "played_time": currentTime,
        ]

        if epid ?? 0 > 0 || seasonId ?? 0 > 0 {
            // 番剧类型标识
            parameters["type"] = 4
            parameters["sub_type"] = subType ?? 1

            // 番剧ID
            if let epid = epid {
                parameters["epid"] = epid
            }
            if let seasonId = seasonId {
                parameters["sid"] = seasonId
            }

            // Web平台标识（关键：用于正确识别番剧历史记录）
            parameters["mobi_app"] = "web"
            parameters["device"] = "web"
            parameters["platform"] = "web"
        } else {
            parameters["type"] = 3
            parameters["sub_type"] = 0
        }

        requestJSON(method: .post,
                    url: EndPoint.heartbeat,
                    parameters: parameters,
                    complete: nil)
    }

    static func requestUpSpaceVideo(mid: Int, page: Int, pageSize: Int = 50) async throws -> [UpSpaceReq.List.VListData] {
        let resp: UpSpaceReq = try await request(url: EndPoint.upSpace, parameters: ["mid": mid, "pn": page, "ps": pageSize, "platform": "web", "web_location": "1550101"])
        return resp.list.vlist
    }

    static func requestLike(aid: Int, like: Bool) async -> Bool {
        do {
            _ = try await requestJSON(method: .post, url: EndPoint.like, parameters: ["aid": aid, "like": like ? "1" : "2"])
            return true
        } catch {
            return false
        }
    }

    static func requestLikeStatus(aid: Int, complete: (@MainActor @Sendable (Bool) -> Void)?) {
        requestJSON(url: EndPoint.likeStatus, parameters: ["aid": aid]) {
            response in
            switch response {
            case let .success(data):
                complete?(data.intValue == 1)
            case .failure:
                complete?(false)
            }
        }
    }

    static func requestCoin(aid: Int, num: Int, complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)? = nil) {
        requestJSON(method: .post, url: EndPoint.coin, parameters: ["aid": aid, "multiply": num, "select_like": 1], complete: complete)
    }

    static func requestCoinStatus(aid: Int, complete: (@MainActor @Sendable (Int) -> Void)?) {
        requestJSON(url: "https://api.bilibili.com/x/web-interface/archive/coins", parameters: ["aid": aid]) {
            response in
            switch response {
            case let .success(data):
                complete?(data["multiply"].intValue)
            case .failure:
                complete?(0)
            }
        }
    }

    static func requestTodayCoins(complete: (@MainActor @Sendable (Int) -> Void)?) {
        requestData(url: "https://www.bilibili.com/plus/account/exp.php") {
            response in
            switch response {
            case let .success(data):
                let json = JSON(data)
                let count = json["number"].intValue
                MainActor.callSafely { complete?(count) }
            case .failure:
                MainActor.callSafely { complete?(0) }
            }
        }
    }

    static func requestFavorite(aid: Int, mid: Int, complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)? = nil) {
        requestJSON(method: .post, url: "https://api.bilibili.com/x/v3/fav/resource/deal", parameters: ["rid": aid, "type": 2, "add_media_ids": mid], complete: complete)
    }

    static func removeFavorite(aid: Int, mid: [Int], complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)? = nil) {
        requestJSON(method: .post, url: "https://api.bilibili.com/x/v3/fav/resource/deal", parameters: ["rid": aid, "type": 2, "del_media_ids": mid.map { "\($0)" }.joined(separator: ",")], complete: complete)
    }

    static func requestFavoriteStatus(aid: Int, complete: (@MainActor @Sendable (Bool) -> Void)?) {
        requestJSON(url: "https://api.bilibili.com/x/v2/fav/video/favoured", parameters: ["aid": aid]) {
            response in
            switch response {
            case let .success(data):
                complete?(data["favoured"].boolValue)
            case .failure:
                complete?(false)
            }
        }
    }

    static func requestPlayUrl(aid: Int, cid: Int, options: PlayURLRequestOptions = .regular) async throws -> VideoPlayURLInfo {
        var parameters: Parameters = ["avid": aid,
                                      "cid": cid,
                                      "qn": options.qn,
                                      "type": "",
                                      "fnver": 0,
                                      "fnval": options.requestedFnval,
                                      "otype": "json"]
        if options.supportMultiAudio {
            parameters["support_multi_audio"] = true
        }
        if options.enableFourK {
            parameters["fourk"] = 1
        }
        return try await request(url: EndPoint.playUrl, parameters: parameters)
    }

    static func requestPcgPlayUrl(aid: Int, cid: Int, options: PlayURLRequestOptions = .regular) async throws -> VideoPlayURLInfo {
        var parameters: Parameters = ["avid": aid,
                                         "cid": cid,
                                         "qn": options.qn,
                                         "fnver": 0,
                                         "fnval": options.requestedFnval]
        if options.supportMultiAudio {
            parameters["support_multi_audio"] = true
        }
        if options.enableFourK {
            parameters["fourk"] = 1
        }
        return try await request(url: EndPoint.pcgPlayUrl,
                                 parameters: parameters,
                                 dataObj: "result")
    }

    static func requestAreaLimitPcgPlayUrl(epid: Int,
                                           cid: Int,
                                           area: String,
                                           options: PlayURLRequestOptions = .regular) async throws -> VideoPlayURLInfo
    {
        let customServer = Settings.areaLimitCustomServer
        guard !customServer.isEmpty else { throw ValidationError.argumentInvalid(message: "未设置解析服务器") }

        // 解析服务器必须使用ep_id参数，不能使用avid参数，解析服务器一般有缓存，area和ep_id必须保持一致，要不然会被缓存拦截
        let url = EndPoint.pcgPlayUrl.replacingOccurrences(of: "api.bilibili.com", with: customServer)
        var parameters: Parameters = ["ep_id": epid,
                                         "cid": cid,
                                         "qn": options.qn,
                                         "fnver": 0,
                                         "fnval": options.requestedFnval,
                                         "area": area]
        if options.supportMultiAudio {
            parameters["support_multi_audio"] = 1
        }
        if options.enableFourK {
            parameters["fourk"] = 1
        }
        if let access_key = ApiRequest.getToken()?.accessToken {
            parameters["access_key"] = access_key
        }
        parameters["appkey"] = ApiRequest.appkey
        parameters["local_id"] = 0
        parameters["mobi_app"] = "android"

        // 同步b站cookie给代理域
//        var headers: [String: String] = [:]
//        if let cookies = Session.default.sessionConfiguration.httpCookieStorage?.cookies(for: URL(string: "https://api.bilibili.com")!) {
//            headers = HTTPCookie.requestHeaderFields(with: cookies)
//        }

        return try await request(url: url,
                                 parameters: parameters,
                                 dataObj: "result")
    }

    static func requestReplys(aid: Int, complete: (@MainActor @Sendable (Replys) -> Void)?) {
        request(url: "https://api.bilibili.com/x/v2/reply/main", parameters: ["type": 1, "oid": aid, "mode": 3, "next": 0, "ps": 20]) {
            (result: Result<Replys, RequestError>) in
            if let details = try? result.get() {
                complete?(details)
            } else {
                request(url: "https://api.bilibili.com/x/v2/reply", parameters: ["type": 1, "oid": aid, "sort": 1, "pn": 1, "ps": 20]) {
                    (fallback: Result<Replys, RequestError>) in
                    if let details = try? fallback.get() { complete?(details) }
                }
            }
        }
    }

    static func requestChildReplies(aid: Int, root: Int, page: Int, complete: @escaping @MainActor @Sendable (Result<Replys, RequestError>) -> Void) {
        request(url: "https://api.bilibili.com/x/v2/reply/reply",
                parameters: ["type": 1, "oid": aid, "root": root, "pn": page, "ps": 20],
                complete: complete)
    }

    static func requestSubtitle(url: URL) async throws -> [SubtitleContent] {
        struct SubtitlContenteResp: Codable {
            let body: [SubtitleContent]
        }
        let resp = try await AF.request(url).serializingDecodable(SubtitlContenteResp.self).value
        return resp.body
    }

    static func requestCid(aid: Int) async throws -> Int {
        let res = try await requestJSON(url: "https://api.bilibili.com/x/player/pagelist?aid=\(aid)&jsonp=jsonp")
        let cid = res[0]["cid"].intValue
        return cid
    }

    static func requestDanmuWebView(cid: Int) async throws -> DmWebViewReply {
        try await requestPB(url: EndPoint.danmuWebView, parameters: ["type": 1, "oid": cid])
    }

    static func requestDanmuList(cid: Int, segmentIdx: Int) async throws -> DmSegMobileReply {
        try await requestPB(url: EndPoint.danmuList, parameters: ["type": 1, "oid": cid, "segment_index": segmentIdx])
    }
}

struct WebTopFeedRecommendResponse: Codable, Hashable {
    struct Item: Codable, Hashable {
        struct Stat: Codable, Hashable {
            let view: Int?
            let danmaku: Int?
        }

        struct RecommendReason: Codable, Hashable {
            let reason_type: Int?
            let content: String?
        }

        let id: Int?
        let bvid: String?
        let cid: Int?
        let goto: String?
        let uri: String?
        let pic: String?
        let title: String?
        let duration: Int?
        let owner: VideoOwner?
        let stat: Stat?
        let rcmd_reason: RecommendReason?
    }

    let item: [Item]
    let mid: Int?
}

// MARK: - User

extension WebRequest {
    static func follow(mid: Int, follow: Bool, complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)? = nil) {
        requestJSON(method: .post, url: "https://api.bilibili.com/x/relation/modify", parameters: ["fid": mid, "act": follow ? 1 : 2, "re_src": 14], complete: complete)
    }

    static func block(mid: Int, block: Bool, complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)? = nil) {
        requestJSON(method: .post, url: "https://api.bilibili.com/x/relation/modify", parameters: ["fid": mid, "act": block ? 5 : 6, "re_src": 14], complete: complete)
    }

    struct UpSpaceInfo: Codable, Hashable {
        let name: String
        let sign: String
        let face: URL?
        let is_followed: Bool
        let is_risk: Bool
    }

    static func requestUpSpaceInfo(mid: Int) async throws -> UpSpaceInfo {
        let param: Parameters = ["mid": mid]
        let resp: UpSpaceInfo = try await request(method: .get, url: "https://api.bilibili.com/x/space/wbi/acc/info", parameters: param)
        return resp
    }

    struct UpSpaceRelation: Codable, Hashable {
        // 0：未关注 1：悄悄关注（已弃用）2：已关注 6：已互粉 128：已拉黑
        let attribute: Int

        var is_blocked: Bool {
            return attribute == 128
        }
    }

    static func requestUpSpaceRelation(mid: Int) async throws -> UpSpaceRelation {
        struct Resp: Codable {
            let relation: UpSpaceRelation
        }

        let param: Parameters = ["mid": mid]
        let resp: Resp = try await request(method: .get, url: "https://api.bilibili.com/x/space/wbi/acc/relation", parameters: param)
        return resp.relation
    }

    static func logout(cookies: [StoredCookie]) {
        let sessionCookies = cookies.compactMap { $0.makeHTTPCookie() }
        var headers = HTTPHeaders(HTTPCookie.requestHeaderFields(with: sessionCookies))
        headers.add(.userAgent(Keys.userAgent))
        headers.add(name: "Referer", value: Keys.referer)
        let csrf = cookies.first(where: { $0.name == "bili_jct" })?.value ?? ""
        // The isolated session cannot accept a logout response into the next account's cookie jar.
        NoCookieSession.session.request(EndPoint.logout, method: .post,
                                        parameters: ["biliCSRF": csrf, "csrf": csrf], headers: headers)
            .responseData { _ in }
    }

    static func requestLoginInfo(accessKey: String? = nil, cookies: [StoredCookie]? = nil, complete: (@MainActor @Sendable (Result<JSON, RequestError>) -> Void)?) {
        var parameters: Parameters = [:]
        if let accessKey {
            parameters["access_key"] = accessKey
        }
        let matchingCookies = cookies?.filter { cookie in
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            return "api.bilibili.com" == domain || "api.bilibili.com".hasSuffix("." + domain)
        }.compactMap { $0.makeHTTPCookie() }
        let headers = matchingCookies.map { HTTPCookie.requestHeaderFields(with: $0) }
        requestJSON(url: "https://api.bilibili.com/x/web-interface/nav", parameters: parameters,
                    headers: headers, noCookie: cookies != nil, complete: complete)
    }
}

extension WebRequest.UpSpaceInfo : AvatarProviding {
    var avatar: URL? { face }
}

struct HistoryData: DisplayData, Codable {
    struct HistoryPage: Codable, Hashable {
        let cid: Int
    }

    struct Bangumi: Codable, Hashable {
        struct Season: Codable, Hashable {
            let season_id: Int?
        }

        let ep_id: Int?
        let season: Season?
    }

    let pic: URL?

    let owner: VideoOwner
    let cid: Int?
    let aid: Int
    let progress: Int
    let duration: Int
    let view_at: Int
    let stat: Stat?
    let bangumi: Bangumi?

    // displayData
    let title: String
    var ownerName: String { owner.name }
    var avatar: URL? {
        if owner.face != nil {
            return URL(string: owner.face!)
        }
        return nil
    }

    var date: String? {
        DateFormatter.relativeTimeStringFor(timestamp: view_at)
    }

    var overlay: DisplayOverlay? {
        let leftItems = [DisplayOverlay.DisplayOverlayItem]()
        var rightItems = [DisplayOverlay.DisplayOverlayItem]()
        rightItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: "\(TimeInterval(progress).timeString())/\(TimeInterval(duration).timeString())"))
        return DisplayOverlay(leftItems: leftItems, rightItems: rightItems)
    }

    struct Stat: Codable, Hashable {
        let view: Int
        let danmaku: Int
    }
}

struct FavData: PlayableData, Codable {
    var cover: String
    var upper: VideoOwner
    var id: Int
    var type: Int?
    var title: String
    var ogv: Ogv?
    var ownerName: String { upper.name }
    var pic: URL? { URL(string: cover) }
    let duration: Int
    let cnt_info: CountInfo?
    let pubtime: Int

    var intro: String?
    struct Ogv: Codable, Hashable {
        let season_id: Int?
    }

    struct CountInfo: Codable, Hashable {
        let play: Int
        let danmaku: Int
    }

    var aid: Int {
        return id
    }

    var cid: Int {
        return 0
    }

    var date: String? {
        return ogv == nil ? DateFormatter.stringFor(timestamp: pubtime) : nil
    }

    var avatar: URL? { URL(string: upper.face ?? "") }
    var overlay: DisplayOverlay? {
        var leftItems = [DisplayOverlay.DisplayOverlayItem]()
        var rightItems = [DisplayOverlay.DisplayOverlayItem]()
        if let stat = cnt_info {
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "play.rectangle", text: stat.play == 0 ? "-" : stat.play.numberString()))
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "list.bullet.rectangle", text: stat.danmaku == 0 ? "-" : stat.danmaku.numberString()))
        }
        rightItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: TimeInterval(duration).timeString()))
        return DisplayOverlay(leftItems: leftItems, rightItems: rightItems)
    }
}

class FavListData: Codable, Hashable {
    var title: String
    let id: Int
    var mid: Int?
    var currentPage = 1
    var end = false
    var loading = false
    // 收藏夹是否为用户自己创建
    var createBySelf = false
    enum CodingKeys: String, CodingKey {
        case title, id, mid
    }

    static func == (lhs: FavListData, rhs: FavListData) -> Bool {
        return lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    init(title: String, id: Int, currentPage: Int = 1) {
        self.title = title
        self.id = id
        self.currentPage = currentPage
    }
}

struct VideoDetail: Codable, Hashable, Sendable {
    struct Info: Codable, Hashable, Sendable {
        let aid: Int
        let cid: Int
        let title: String
        let videos: Int?
        let pic: URL?
        let desc: String?
        let owner: VideoOwner
        let pages: [VideoPage]?
        let dynamic: String?
        let bvid: String?
        let duration: Int
        let pubdate: Int?
        let ugc_season: UgcSeason?
        let redirect_url: URL?
        let stat: Stat
        var ctime: Int?
        struct Stat: Codable, Hashable, Sendable {
            let favorite: Int
            let coin: Int
            let like: Int
            let share: Int
            let danmaku: Int
            let view: Int
        }

        struct UgcSeason: Codable, Hashable, Sendable {
            let id: Int
            let title: String
            let cover: URL
            let mid: Int
            let intro: String
            let attribute: Int
            let sections: [UgcSeasonDetail]

            struct UgcSeasonDetail: Codable, Hashable, Sendable {
                let season_id: Int
                let id: Int
                let title: String
                let episodes: [UgcVideoInfo]
            }

            struct UgcVideoInfo: Codable, Hashable, DisplayData, Sendable {
                var ownerName: String { "" }
                var pic: URL? { arc.pic }
                let id: Int
                let aid: Int
                let cid: Int
                let arc: Arc
                let title: String

                struct Arc: Codable, Hashable, Sendable {
                    let pic: URL
                    let ctime: Int
                }
            }
        }

        var durationString: String {
            let formatter = DateComponentsFormatter()
            formatter.allowedUnits = [.hour, .minute, .second]
            formatter.unitsStyle = .brief
            return formatter.string(from: TimeInterval(duration)) ?? ""
        }
    }

    struct Owner: Hashable, Codable, Sendable {
        let following: Bool
        let follower: Int?
    }

    let View: Info
    let Related: [Info]
    let Card: Owner
}

extension VideoDetail: DisplayData {
    var title: String { View.title }
    var ownerName: String { View.owner.name }
    var pic: URL? { View.pic }
    var avatar: URL? {
        if View.owner.face != nil {
            return URL(string: View.owner.face!)
        }
        return nil
    }

    var date: String? { DateFormatter.stringFor(timestamp: View.pubdate) }
}

extension VideoDetail.Info: DisplayData, PlayableData {
    var ownerName: String { owner.name }
    var avatar: URL? {
        if owner.face != nil {
            return URL(string: owner.face!)
        }
        return nil
    }

    var date: String? { DateFormatter.stringFor(timestamp: pubdate) }

    var overlay: DisplayOverlay? {
        var leftItems = [DisplayOverlay.DisplayOverlayItem]()
        var rightItems = [DisplayOverlay.DisplayOverlayItem]()
        leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "play.rectangle", text: stat.view == 0 ? "-" : stat.view.numberString()))
        leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: "list.bullet.rectangle", text: stat.danmaku == 0 ? "-" : stat.danmaku.numberString()))
        rightItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: TimeInterval(duration).timeString()))
        return DisplayOverlay(leftItems: leftItems, rightItems: rightItems)
    }
}

struct SubtitleResp: Codable, Sendable {
    let subtitles: [SubtitleData]
}

struct SubtitleData: Codable, Hashable, Sendable {
    let lan_doc: String
    let subtitle_url: String?
    let lan: String

    var url: URL? {
        if let subtitle_url, let sub_url = URL(string: subtitle_url) {
            return sub_url.addSchemeIfNeed()
        }
        return nil
    }

    var subtitleContents: [SubtitleContent]?
}

struct Replys: Codable, Hashable {
    struct Reply: Codable, Hashable {
        struct Member: Codable, Hashable {
            let uname: String
            let avatar: String
        }

        struct Emote: Codable, Hashable {
            let text: String
            let url: String
        }

        struct JumpUrl: Codable, Hashable {
            let title: String
        }

        struct Content: Codable, Hashable {
            let message: String
            let pictures: [Picture]?
            let emote: [String: Emote]?
            let jump_url: [String: JumpUrl]?

            struct Picture: Codable, Hashable {
                let img_src: String
            }
        }

        let member: Member
        let content: Content
        let replies: [Reply]?
        let rpid: Int?
        let parent: Int?
        let like: Int?
        let rcount: Int?
        let ctime: Int?
    }

    let replies: [Reply]?
    let hots: [Reply]?
    let top_replies: [Reply]?
}

struct BangumiSeasonInfo: Codable {
    let main_section: BangumiInfo
    let section: [BangumiInfo]
}

struct BangumiInfo: Codable, Hashable {
    struct Season: Codable, Hashable {
        let season_id: Int
        let season_title: String?
    }

    struct Episode: Codable, Hashable {
        let id: Int
        let aid: Int
        let cid: Int
        let cover: URL
        let long_title: String
        let title: String

        enum CodingKeys: String, CodingKey {
            case id, aid, cid, cover, long_title, title
        }

        init(from decoder: Swift.Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(Int.self, forKey: .id)
            aid = try container.decode(Int.self, forKey: .aid)
            cid = try container.decode(Int.self, forKey: .cid)
            cover = try container.decode(URL.self, forKey: .cover)
            long_title = try container.decodeIfPresent(String.self, forKey: .long_title) ?? ""
            title = try container.decode(String.self, forKey: .title)
        }
    }

    struct UserStatus: Codable, Hashable {
        struct Progress: Codable, Hashable {
            let last_time: Int // 最后观看的时间进度 | 单位为秒
            let last_ep_id: Int
            let last_ep_index: String // 最后观看的标题
        }

        let progress: Progress?
    }

    struct Section: Codable, Hashable {
        let episodes: [Episode]
    }

    let type: Int
    let season_id: Int
    let episodes: [Episode] // 正片剧集列表
    let user_status: UserStatus?
    let section: [Section]?
    let seasons: [Season]?

    func findEpisodeById(_ epid: Int) -> Episode? {
        if let epi = episodes.first(where: { $0.id == epid }) {
            return epi
        }

        for sec in section ?? [] {
            if let epi = sec.episodes.first(where: { $0.id == epid }) {
                return epi
            }
        }

        return nil
    }
}

struct BangumiSeasonView: Codable, Hashable {
    struct Episode: Codable, Hashable {
        let ep_id: Int
        let aid: Int
        let cid: Int
        let bvid: String?
        let duration: Int
        let cover: URL
        let index_title: String?
        let index: String
        let pub_real_time: String
        let section_type: Int

        var pubdate: Int? {
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            if let date = dateFormatter.date(from: pub_real_time) {
                return Int(date.timeIntervalSince1970)
            }
            return nil
        }

        var durationSeconds: Int {
            return Int(duration / 1000)
        }
    }

    struct UpInfo: Codable, Hashable {
        let mid: Int
        let uname: String
        let avatar: String
        let follower: Int?
    }

    let up_info: UpInfo
    let episodes: [Episode]
    let title: String
    let series_title: String
    let evaluate: String
}

struct UserEpisodeInfo: Codable, Hashable {
    struct RelatedUp: Codable, Hashable {
        let avatar: String
        let is_follow: Int
        let mid: Int
        let uname: String
    }

    struct Stat: Codable, Hashable {
        let coin: Int
        let dm: Int
        let like: Int
        let reply: Int
        let view: Int
    }

    struct UserCommunity: Codable, Hashable {
        let coin_number: Int
        let favorite: Int
        let is_original: Int
        let like: Int
    }

    let related_up: [RelatedUp]
    let stat: Stat
    let user_community: UserCommunity
}

struct VideoOwner: Codable, Hashable, Sendable {
    let mid: Int
    let name: String
    var face: String?
}

struct VideoPage: Codable, Hashable, Sendable {
    let cid: Int
    let page: Int
    let epid: Int?
    let from: String
    let part: String
}

struct UpSpaceReq: Codable, Hashable {
    let list: List
    struct List: Codable, Hashable {
        let vlist: [VListData]
        struct VListData: Codable, Hashable, DisplayData, PlayableData {
            let title: String
            let author: String
            let aid: Int
            let pic: URL?
            var ownerName: String {
                return author
            }

            var cid: Int { return 0 }
        }
    }
}

struct PlayerInfo: Codable, Sendable {
    let last_play_time: Int
    let subtitle: SubtitleResp?
    let view_points: [ViewPoint]?
    let dm_mask: MaskInfo?
    let last_play_cid: Int
    let is_upower_exclusive: Bool?
    var playTimeInSecond: Int {
        last_play_time / 1000
    }

    struct ViewPoint: Codable, Sendable {
        let type: Int
        let from: TimeInterval
        let to: TimeInterval
        let content: String
        let imgUrl: URL?

        var imageData: Data?

        enum CodingKeys: String, CodingKey {
            case type, from, to, content, imgUrl
        }
    }

    struct MaskInfo: Codable, Sendable {
        let mask_url: URL?
        let fps: Int
    }
}

struct VideoPlayURLInfo: Codable, Sendable {
    let quality: Int
    let format: String
    let timelength: Int
    let accept_format: String
    let accept_description: [String]
    let accept_quality: [Int]
    let video_codecid: Int
    let support_formats: [SupportFormate]
    let dash: DashInfo
    let clip_info_list: [ClipInfo]?

    struct ClipInfo: Codable, Sendable {
        let start: CGFloat
        let end: CGFloat
        let clipType: String?
        let toastText: String?
        var a11Tag: String {
            "\(start)\(end)"
        }

        var customText: String {
            if clipType == "CLIP_TYPE_OP" {
                return "跳过片头"
            } else if clipType == "CLIP_TYPE_ED" {
                return "跳过片尾"
            } else {
                return toastText ?? "跳过"
            }
        }

        init(start: CGFloat, end: CGFloat, clipType: String?, toastText: String?) {
            self.start = start
            self.end = end
            self.clipType = clipType
            self.toastText = toastText
        }
    }

    struct SupportFormate: Codable, Sendable {
        let quality: Int
        let format: String
        let new_description: String
        let display_desc: String
        let codecs: [String]?
    }

    struct DashInfo: Codable, Sendable {
        let duration: Int
        let minBufferTime: CGFloat
        let video: [DashMediaInfo]
        let audio: [DashMediaInfo]?
        let dolby: DolbyInfo?
        let flac: FlacInfo?
        struct DashMediaInfo: Codable, Hashable, Sendable {
            let id: Int
            let base_url: String
            let backup_url: [String]?
            let bandwidth: Int
            let mime_type: String
            let codecs: String
            let width: Int?
            let height: Int?
            let frame_rate: String?
            let sar: String?
            let start_with_sap: Int?
            let segment_base: DashSegmentBase
            let codecid: Int?
        }

        struct DashSegmentBase: Codable, Hashable, Sendable {
            let initialization: String
            let index_range: String
        }

        struct DolbyInfo: Codable, Sendable {
            let type: Int
            let audio: [DashMediaInfo]?
        }

        struct FlacInfo: Codable, Sendable {
            let display: Bool
            let audio: DashMediaInfo?
        }
    }
}

struct SubtitleContent: Codable, Hashable, Sendable {
    let from: CGFloat
    let to: CGFloat
    let location: Int
    let content: String
}

extension URL {
    func addSchemeIfNeed() -> URL {
        if scheme == nil {
            return URL(string: "https:\(absoluteString)")!
        }
        return self
    }
}
