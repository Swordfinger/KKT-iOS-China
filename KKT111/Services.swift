import Foundation

enum AuthenticationProvider: String, Codable {
    case cloudBase
    case apple
    case weChat
    case development
}

enum AuthenticationOutcome: Equatable {
    case authenticated(provider: AuthenticationProvider)
    case cancelled
    case unavailable(String)
    case failed(String)
}

protocol AuthenticationService: Sendable {
    func signInWithWeChat() async -> AuthenticationOutcome
    func linkWeChat(toAuthenticatedUserID userID: String) async -> AuthenticationOutcome
}

struct WeChatAuthenticationService: AuthenticationService {
    struct Configuration: Sendable {
        let appID: String?
        let universalLink: URL?
        let callbackScheme: String?
        let backendExchangeURL: URL?

        var isComplete: Bool {
            guard let appID, !appID.isEmpty,
                  universalLink != nil,
                  let callbackScheme, !callbackScheme.isEmpty,
                  backendExchangeURL != nil else {
                return false
            }
            return true
        }
    }

    let configuration: Configuration

    func signInWithWeChat() async -> AuthenticationOutcome {
        guard configuration.isComplete else {
            return .unavailable(String(localized: "WeChat Open Platform isn't configured. Set up the AppID, Universal Link, URL Scheme, official OpenSDK, and server code-exchange endpoint.", defaultValue: "微信开放平台尚未配置。请完成 AppID、Universal Link、URL Scheme、官方 OpenSDK 与服务端 code 交换端点。", comment: "WeChat configuration error"))
        }

        // 生产实现边界：
        // 1. OpenSDK 生成带随机 state 的 SendAuthReq；
        // 2. 回调校验 state 后只把一次性 code 发送给本方服务端；
        // 3. 服务端使用 AppSecret 换取微信身份并签发 KKT 会话；
        // 4. AppSecret、access token 与 refresh token 不进入客户端或日志。
        return .unavailable(String(localized: "This build doesn't link the official WeChat OpenSDK, so authorization can't be completed in the simulator.", defaultValue: "当前构建未链接微信官方 OpenSDK，无法在模拟器完成授权。", comment: "WeChat authorization error"))
    }

    func linkWeChat(toAuthenticatedUserID userID: String) async -> AuthenticationOutcome {
        guard !userID.isEmpty else {
            return .failed(String(localized: "Verify your existing KKT account first.", defaultValue: "需要先验证现有 KKT 账户。", comment: "Account verification error"))
        }
        guard configuration.isComplete else {
            return .unavailable(String(localized: "WeChat account linking isn't configured.", defaultValue: "微信账号绑定尚未配置。", comment: "WeChat linking error"))
        }

        // 服务端必须要求近期登录/二次验证，并以微信 openid/unionid 的唯一约束防止重复绑定。
        // 不得依据昵称、头像、邮箱或手机号猜测并自动合并账户。
        return .unavailable(String(localized: "This build doesn't link the official WeChat OpenSDK, so account linking can't be verified on a device.", defaultValue: "当前构建未链接微信官方 OpenSDK，绑定流程无法真机验证。", comment: "WeChat linking error"))
    }
}

struct AIInsightRequest: Codable, Sendable {
    let consentToken: String
    let culturalProfileVersion: String
    let privatePayloadReference: String?
}

struct AIInsightResponse: Codable, Sendable {
    let title: String
    let body: String
    let provider: String
    let generatedAt: Date
}

protocol AIInsightService: Sendable {
    func generateInsight(_ request: AIInsightRequest) async throws -> AIInsightResponse
}

enum AIInsightError: LocalizedError {
    case disabled

    var errorDescription: String? {
        String(localized: "AI cultural insights aren't available yet", defaultValue: "AI 文化洞察尚未开放", comment: "Unavailable AI insight message")
    }
}

struct DisabledAIInsightService: AIInsightService {
    func generateInsight(_ request: AIInsightRequest) async throws -> AIInsightResponse {
        throw AIInsightError.disabled
    }
}

enum FeatureConfiguration {
    static let aiInsightsEnabled = false

    static let weChat = WeChatAuthenticationService.Configuration(
        appID: nil,
        universalLink: nil,
        callbackScheme: nil,
        backendExchangeURL: nil
    )
}
