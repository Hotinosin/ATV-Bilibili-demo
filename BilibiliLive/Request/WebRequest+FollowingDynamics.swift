import Alamofire
import SwiftyJSON

extension WebRequest {
    private static let followingFeedURL = "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all"

    static func requestFollowingDynamics(offset: String?, page: Int) async throws -> FollowingDynamicPage {
        var parameters: Parameters = ["type": "all", "timezone_offset": "-480", "page": page, "features": "itemOpusStyle"]
        if let offset { parameters["offset"] = offset }
        let response = try await requestJSON(url: followingFeedURL, parameters: parameters)
        guard let payload = response.dictionaryObject, let result = FollowingDynamicPage(payload: payload) else {
            throw RequestError.decodeFail(message: "Invalid following dynamics page")
        }
        return result
    }
}
