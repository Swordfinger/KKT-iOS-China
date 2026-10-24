import Foundation
import UIKit
import WeChatSDK

@MainActor
protocol WeChatAuthorizing {
    func authorize() async throws -> String
    func cancel()
}

enum WeChatAuthorizationError: LocalizedError, Equatable {
    case configuration, notInstalled, unsupported, launchFailed, denied, invalidCallback, timedOut, busy

    var errorDescription: String? {
        switch self {
        case .configuration: String(localized: "WeChat sign-in is not configured yet. Please use username or phone sign-in.")
        case .notInstalled: String(localized: "Install WeChat on this iPhone, or use another sign-in method.")
        case .unsupported: String(localized: "Update WeChat to continue signing in.")
        case .launchFailed: String(localized: "WeChat could not be opened. Please try again.")
        case .denied: String(localized: "WeChat authorization was declined.")
        case .invalidCallback: String(localized: "WeChat authorization could not be verified. Please try again.")
        case .timedOut: String(localized: "WeChat authorization timed out. Please try again.")
        case .busy: String(localized: "A sign-in request is already in progress.")
        }
    }
}

struct WeChatConfiguration {
    let appID: String
    let universalLink: URL?

    var isValid: Bool {
        appID.range(of: "^wx[0-9a-fA-F]{16}$", options: .regularExpression) != nil
            && universalLink?.scheme == "https"
            && universalLink?.host?.isEmpty == false
            && universalLink?.user == nil && universalLink?.password == nil
            && universalLink?.query == nil && universalLink?.fragment == nil
            && universalLink?.absoluteString.hasSuffix("/") == true
    }

    static var bundled: Self {
        let appID = Bundle.main.object(forInfoDictionaryKey: "WECHAT_APP_ID") as? String ?? ""
        let urlTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        return Self(appID: schemes.contains(appID) ? appID : "",
                    universalLink: (Bundle.main.object(forInfoDictionaryKey: "WECHAT_UNIVERSAL_LINK") as? String).flatMap(URL.init(string:)))
    }
}

@MainActor
protocol WeChatSDKDriving {
    var isInstalled: Bool { get }
    var isSupported: Bool { get }
    func register(appID: String, universalLink: String) -> Bool
    func sendAuthorization(state: String, completion: @escaping @MainActor (Bool) -> Void)
}

@MainActor
private struct OfficialWeChatSDKDriver: WeChatSDKDriving {
    var isInstalled: Bool { WXApi.isWXAppInstalled() }
    var isSupported: Bool { WXApi.isWXAppSupport() }
    func register(appID: String, universalLink: String) -> Bool {
        WXApi.registerApp(appID, universalLink: universalLink)
    }
    func sendAuthorization(state: String, completion: @escaping @MainActor (Bool) -> Void) {
        let request = SendAuthReq()
        request.scope = "snsapi_userinfo"
        request.state = state
        WXApi.send(request) { success in
            Task { @MainActor in completion(success) }
        }
    }
}

/// The SDK supplies only an authorization code. Identity and session creation are
/// performed by CloudBase, never by trusting an openid supplied by the client.
@MainActor
final class NativeWeChatAuthorizer: NSObject, WeChatAuthorizing, WXApiDelegate {
    static let shared = NativeWeChatAuthorizer()
    private let configuration: WeChatConfiguration
    private let driver: any WeChatSDKDriving
    private let timeout: Duration
    private var pending: (state: String, continuation: CheckedContinuation<String, Error>)?
    private var timeoutTask: Task<Void, Never>?

    init(configuration: WeChatConfiguration? = nil, driver: (any WeChatSDKDriving)? = nil,
         timeout: Duration = .seconds(180)) {
        self.configuration = configuration ?? .bundled
        self.driver = driver ?? OfficialWeChatSDKDriver()
        self.timeout = timeout
        super.init()
    }

    func authorize() async throws -> String {
        guard pending == nil else { throw WeChatAuthorizationError.busy }
        guard configuration.isValid, let link = configuration.universalLink,
              driver.register(appID: configuration.appID, universalLink: link.absoluteString) else {
            throw WeChatAuthorizationError.configuration
        }
        guard driver.isInstalled else { throw WeChatAuthorizationError.notInstalled }
        guard driver.isSupported else { throw WeChatAuthorizationError.unsupported }
        let state = UUID().uuidString
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                pending = (state, continuation)
                timeoutTask = Task { [weak self, timeout] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    self?.finish(state: state, result: .failure(WeChatAuthorizationError.timedOut))
                }
                driver.sendAuthorization(state: state) { [weak self] sent in
                    if !sent { self?.finish(state: state, result: .failure(WeChatAuthorizationError.launchFailed)) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(state: state, result: .failure(CancellationError())) }
        }
    }

    func cancel() {
        guard let state = pending?.state else { return }
        finish(state: state, result: .failure(CancellationError()))
    }

    @discardableResult
    func handleURL(_ url: URL) -> Bool {
        guard pending != nil, url.scheme == configuration.appID else { return false }
        return WXApi.handleOpen(url, delegate: self)
    }

    @discardableResult
    func handleUniversalLink(_ activity: NSUserActivity) -> Bool {
        guard pending != nil, let url = activity.webpageURL, let expected = configuration.universalLink,
              url.scheme == "https", url.host == expected.host, url.path.hasPrefix(expected.path) else { return false }
        return WXApi.handleOpenUniversalLink(activity, delegate: self)
    }

    nonisolated func onResp(_ resp: BaseResp) {
        guard let auth = resp as? SendAuthResp else { return }
        let code = auth.code
        let state = auth.state
        let errorCode = auth.errCode
        Task { @MainActor [weak self] in self?.receive(code: code, state: state, errorCode: errorCode) }
    }

    func receive(code: String?, state: String?, errorCode: Int32) {
        guard let current = pending else { return }
        guard state == current.state else {
            finish(state: current.state, result: .failure(WeChatAuthorizationError.invalidCallback))
            return
        }
        if errorCode == -2 { finish(state: current.state, result: .failure(CancellationError())); return }
        guard errorCode == 0 else {
            finish(state: current.state, result: .failure(WeChatAuthorizationError.denied)); return
        }
        guard let code, !code.isEmpty else {
            finish(state: current.state, result: .failure(WeChatAuthorizationError.invalidCallback)); return
        }
        finish(state: current.state, result: .success(code))
    }

    private func finish(state: String, result: Result<String, Error>) {
        guard let current = pending, current.state == state else { return }
        pending = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        current.continuation.resume(with: result)
    }
}
