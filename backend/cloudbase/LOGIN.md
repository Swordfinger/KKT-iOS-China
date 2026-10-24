# CloudBase 登录配置与验收

本次只补登录，界面以 main `5354ecd` 为基准。欢迎页提供微信、用户名密码和手机号验证码；出生资料、账号及聊天页面采用 main 的布局。真实推荐、聊天、注册、密码找回、绑定/解绑及账号合并不在本次范围。

## CloudBase 控制台

使用上海环境 `kkt-ios-china-d5gzzdbf31b71256c` 的「身份认证」设置。不要重复初始化已有数据库。

| 登录方式 | 控制台前提 | App 请求 |
| --- | --- | --- |
| 用户名密码 | 启用用户名密码；用户已经设置密码 | `POST /auth/v1/signin` |
| 手机验证码 | 启用短信认证，开通短信发送配置/额度；测试用户已绑定 +86 手机号 | `/verification` → `/verification/verify` → `/signin` |
| 微信 | 启用微信开放平台 `wx_open`，填写已审核移动应用的 AppID 与 AppSecret | OpenSDK 授权 → `/provider/token` → `/signin/with/provider` |

短信请求使用 `target: USER`，因此不会在发送验证码时悄悄注册新用户。当前接口仅支持中国大陆 +86，发送格式为 `+86 13800138000`。验证码有效期取服务器返回值，界面重发间隔为 60 秒，云端频率限制仍生效。服务端返回 `captcha_required` 时展示验证码图片，由用户输入；验证得到的令牌使用 `x-captcha-token` 请求头。

微信首次登录是否创建用户遵从 CloudBase 微信身份源配置；`force_disable_sign_up: false` 不会绕过云端禁止注册的设置。未启用首次登录注册且没有对应账号时，需要先在云端建立合法的身份关联。不能通过客户端提交 openid 冒充登录，也不能把同名/同手机号的账号自动当成同一用户。

## iOS 微信配置

1. 在微信开放平台审核通过移动应用，确保 Bundle ID 与 Xcode 签名配置匹配。CloudBase 微信身份源必须使用同一个 AppID。
2. 准备自己的 HTTPS Universal Link，例如 `https://login.example.com/wechat/`（这里只是示例，不能直接使用）。在域名部署 `/.well-known/apple-app-site-association`，其应用标识使用自己的 `TeamID.BundleID`，允许 `/wechat/*` 路径；在微信开放平台登记完全相同的链接。链接以 `/` 结尾。
3. 复制 `Configuration/Login.local.xcconfig.example` 为 `Configuration/Login.local.xcconfig`，填写真实 AppID、Universal Link 和 `applinks:` 域名。文件已加入 `.gitignore`。xcconfig 里的 URL 使用 `https:/$()/...`，防止 `//` 被解析为注释。
4. 示例中的 `CODE_SIGN_ENTITLEMENTS` 启用 `Configuration/WeChat.entitlements`。在 Apple 开发者账号及 provisioning profile 中启用 Associated Domains。仓库默认不填写任何真实微信配置，因此默认会提示尚未配置；用户名/手机登录可独立使用。
5. Xcode 打开 `KKT111.xcodeproj`，解析本地 `Packages/WeChatSDK`。包装包固定腾讯官方 OpenSDK 2.0.9 下载 URL 和 SHA-256，支持 arm64 真机及 arm64/x86_64 模拟器。SDK 链接依赖和 `-ObjC` 已配置，官方包附带的 `PrivacyInfo.xcprivacy` 原样作为 Swift Package 资源随 App 打包；不要另外重复集成 CocoaPods 版本。
6. 在装有微信的签名 iPhone 上验证授权和回跳。`AppInfo.plist` 已配置 URL Scheme、查询白名单；`MyApp.swift` 接收 Scheme 和 Universal Link 回调。授权请求生成随机 state 并校验返回 state；拒绝、取消、打不开微信和超时不会写入会话。

AppSecret 只放 CloudBase 服务端。App 源码和配置文件中不应出现 AppSecret、用户密码、access/refresh token、管理员或 service-role 密钥。环境 ID 和微信 AppID 本身不是密钥。

## 验收

CI 使用 URLProtocol 模拟响应和注入的 SDK 驱动，不发送真实短信、不请求真实用户数据，也不会启动真实微信授权。

- 用户名：正确/错误密码；服务端要求图片验证后重试；登录、退出、重启恢复。
- 手机：已绑定手机号收到短信；错误/过期验证码；重发倒计时；改号码后旧验证码不可提交；未绑定手机号显示失败而不是注册。
- 微信：未安装/旧版本、缺少配置、同意、拒绝、取消、回跳 state 不匹配、授权超时；云端 code 换 token 失败不可进入账号。
- 每种方式：登录后只载入本人云端资料；退出后旧请求不可重新登录；重启恢复；切换测试账号后不串号。
- Release：签名真机安装，确认本机 AppID、URL Scheme、Associated Domains、AASA 和微信开放平台 Bundle ID 一致。

真实短信可达性、CloudBase 控制台是否开启对应渠道、AASA 部署与签名真机授权必须在项目真实配置下单独验收，CI 通过不能代替这些步骤。

## 官方接口

- [用户名及 verification_token 登录](https://docs.cloudbase.net/http-api/auth/auth-sign-in)
- [发送验证码](https://docs.cloudbase.net/http-api/auth/auth-send-verification)
- [验证验证码](https://docs.cloudbase.net/http-api/auth/auth-verify-verification)
- [微信 provider token](https://docs.cloudbase.net/http-api/auth/auth-grant-provider-token)
- [第三方身份登录](https://docs.cloudbase.net/http-api/auth/auth-sign-in-with-provider)
- [腾讯 OpenSDK 2.0.9](https://dldir1.qq.com/WechatWebDev/opensdk/XCFramework/OpenSDK2.0.9.zip)
