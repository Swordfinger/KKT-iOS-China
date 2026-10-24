# 知缘：运行与 CloudBase 接入

## 从现有环境开始

本版本连接上海 CloudBase 环境 `kkt-ios-china-d5gzzdbf31b71256c`。欢迎页提供微信、用户名密码、手机号验证码三种登录入口；成功后从云端读取本人资料。微信和短信需先完成下方登录配置。新账号完成基本资料和出生资料后，点击保存会写入 `public_profiles` 和 `private_birth_data`。重新启动会恢复 Keychain 中的会话并再次读取云端资料。

1. 在 Mac 上取得此分支，使用支持本项目设置的 Xcode 打开 `KKT111.xcodeproj`，选择 `MyApp` scheme 和 iPhone 模拟器或设备。项目当前最低系统版本为 iOS 27；旧 Xcode 需要先调整构建环境。
2. 在 CloudBase「身份认证」确认已启用用户名密码登录，并在用户管理中创建测试用户（如 `test_a`、`test_b`），设置各自密码。
3. 现有上海环境已经建好业务表并撤销 TRUNCATE 权限，**不要重复执行初始化 SQL**。可用 `backend/cloudbase/verify_structure.sql` 和 `verify_truncate.sql` 只读检查。
4. 运行 App，在欢迎页选择「用户名」，输入测试账号和密码，点击「登录」。首次登录填写昵称、当前城市、出生资料，再保存。姓名和出生信息请使用虚构测试资料。
5. 在 CloudBase 数据编辑器查看两张表，确认出现同一个 `user_id` 的记录。再退出并重新登录，确认资料回来；在 App 修改个人介绍后，确认数据库同步更新。
6. 从设置退出，换 `test_b` 登录。新账号应进入补全资料流程，不应显示 `test_a` 的介绍或照片。真正的数据库 A/B 越权检查见 `backend/cloudbase/README.md`。

环境标识可以公开，不是管理员密钥。默认值在 `CloudBaseClient.swift` 中；切换环境可给 App Info.plist 增加 `CLOUD_BASE_ENV_ID` 字符串。`CONFIG.example` 仅是配置说明，不会被程序自动读取。**不要把密码、token、CloudBase API key 或 service-role 密钥放进 GitHub、App 源码或聊天中。**

## 登录配置

请按 [CloudBase 三种登录配置](backend/cloudbase/LOGIN.md) 设置用户名、短信及微信开放平台。微信 AppID / Universal Link 是公开标识；AppSecret 只保存在 CloudBase 控制台。

## 当前可用范围

- CloudBase 用户名密码、手机号验证码、微信开放平台 code 换取会话；三种方式共享 Keychain 保存、自动刷新、恢复和退出逻辑。短信支持 +86 已绑定用户；不包含手机号注册、解绑或账号合并。
- 昵称、介绍、当前城市、兴趣、关系期待及私密出生输入的本人读写。用户 ID 保留为字符串，来自 CloudBase 登录身份；不将平台 `auth.users.id` 当作 UUID。
- 本人资料加载成功才进入账号界面；权限或网络错误会显示错误。两表保存都确认成功才完成入门；第二张表失败可能留下已保存的基本资料，重试可继续。
- 原有本地照片按用户 ID 隔离。照片没有上传 CloudBase，换设备不会同步。
- 公历/农历输入通过现有 `BaziEngine` 和仓库内 LunarSwift 计算；云端日期列保存规范公历日期，另存农历原始输入。未知出生时刻保存 NULL。

整合版本保留主分支的中英界面、主题、头像编辑、筛选、语音、转写和翻译。本次对齐 main `5354ecd`，保留其出生资料、账号、聊天图片和通话入口布局；新增表单只在登录区。

Debug 演示资料、喜欢/略过状态和文字/语音会话会按账号保存到本机，重启可恢复。主动退出不会自动重新登录；再次选择演示模式可恢复已保存资料。进程退出前未完成的本地发送会显示为失败并允许重试。演示评分仍是固定测试数据，不是根据双方资料计算的真实推荐分数。

删除演示账户会清理照片、录音、会话、资料快照、转写/翻译缓存、浏览记录与匹配偏好；文件删除失败会提示重试，不显示删除完成。真实账号的推荐与聊天仍未接通。

Debug 构建保留「体验演示模式」。真实 CloudBase 账号不会加载演示推荐、心动、会话和预设照片。scheme 默认关闭 `--ui-test-match-cards`，只有专门 UI 测试才应启用该参数。

## 测试与发布

`BaziTests` 包含会话轮换、注销与切换账号竞态、资料映射、HTTP 请求及 AppStore 状态测试。这些使用模拟响应，不需要云端密码，**不能替代真实环境的用户隔离验证**。本次接入的实际构建结果以 PR 中的 CI 检查为准。`AccountIntegrationTests` 还覆盖实际表单到入门的农历/DST路径、本地重启、完整清理和经 HTTP 客户端的登录→两表保存→重启恢复→换账号流程。CI 注入模拟凭据与响应，不访问真实账号。

正式上线仍需完成自助注册/找回密码、账号注销服务、照片上传与审核、真实推荐与聊天授权、举报处理、正式政策和支持入口。当前没有完整云端注销服务，真实账号点击注销会明确提示服务未接入，不会冒充已删除云端账号。只删除认证账号不会自动删除业务资料，后端必须显式清理。

微信使用官方 OpenSDK 2.0.9；Xcode 通过本地 Swift Package 包装下载腾讯官方 XCFramework 并验证 SHA-256。配置与真机验收见 [登录配置](backend/cloudbase/LOGIN.md)。自动测试模拟 CloudBase 和微信回调，不代表真实短信/微信环境已经验收。Apple 登录不在本次范围，欢迎页移除了原来会进入演示账户的 Apple 入口。

## 代码位置

- `KKT111/CloudBaseLoginView.swift`：用户名/手机验证码表单、重发倒计时及按需图片验证。
- `KKT111/WeChatAuthorization.swift`：官方 SDK 授权、state 校验、回跳、取消与超时。
- `KKT111/CloudBaseClient.swift`：认证、会话恢复、刷新、退出与普通用户 REST 请求。
- `KKT111/CloudBaseProfileRepository.swift`：两张业务表的请求、归属检查、日期映射。
- `KKT111/AppStore.swift`：欢迎页、入门、云端恢复和账号状态。
- `backend/cloudbase/`：当前 CloudBase SQL 与检查说明。根目录 `BACKEND_SCHEMA.sql` 是历史架构草稿，不适用于本环境。
