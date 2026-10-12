# 知缘：运行与 CloudBase 接入

## 从现有环境开始

本版本连接上海 CloudBase 环境 `kkt-ios-china-d5gzzdbf31b71256c`。欢迎页使用用户名和密码登录；成功后从云端读取本人资料。新账号完成基本资料和出生资料后，点击保存会写入 `public_profiles` 和 `private_birth_data`。重新启动会恢复 Keychain 中的会话并再次读取云端资料。

1. 在 Mac 上取得此分支，使用支持本项目设置的 Xcode 打开 `KKT111.xcodeproj`，选择 `MyApp` scheme 和 iPhone 模拟器或设备。项目当前最低系统版本为 iOS 27；旧 Xcode 需要先调整构建环境。
2. 在 CloudBase「身份认证」确认已启用用户名密码登录，并在用户管理中创建测试用户（如 `test_a`、`test_b`），设置各自密码。
3. 现有上海环境已经建好业务表并撤销 TRUNCATE 权限，**不要重复执行初始化 SQL**。可用 `backend/cloudbase/verify_structure.sql` 和 `verify_truncate.sql` 只读检查。
4. 运行 App，在欢迎页输入测试账号和密码，点击「登录」。首次登录填写昵称、当前城市、出生资料，再保存。姓名和出生信息请使用虚构测试资料。
5. 在 CloudBase 数据编辑器查看两张表，确认出现同一个 `user_id` 的记录。再退出并重新登录，确认资料回来；在 App 修改个人介绍后，确认数据库同步更新。
6. 从设置退出，换 `test_b` 登录。新账号应进入补全资料流程，不应显示 `test_a` 的介绍或照片。真正的数据库 A/B 越权检查见 `backend/cloudbase/README.md`。

环境标识可以公开，不是管理员密钥。默认值在 `CloudBaseClient.swift` 中；切换环境可给 App Info.plist 增加 `CLOUD_BASE_ENV_ID` 字符串。`CONFIG.example` 仅是配置说明，不会被程序自动读取。**不要把密码、token、CloudBase API key 或 service-role 密钥放进 GitHub、App 源码或聊天中。**

## 当前可用范围

- 真实用户名密码登录；会话使用本机 Keychain 保存，自动刷新，退出立即清除本机登录状态。
- 昵称、介绍、当前城市、兴趣、关系期待及私密出生输入的本人读写。用户 ID 保留为字符串，来自 CloudBase 登录身份；不将平台 `auth.users.id` 当作 UUID。
- 本人资料加载成功才进入账号界面；权限或网络错误会显示错误。两表保存都确认成功才完成入门；第二张表失败可能留下已保存的基本资料，重试可继续。
- 原有本地照片按用户 ID 隔离。照片没有上传 CloudBase，换设备不会同步。
- 公历/农历输入通过现有 `BaziEngine` 和仓库内 LunarSwift 计算；云端日期列保存规范公历日期，另存农历原始输入。未知出生时刻保存 NULL。

Debug 构建保留「体验演示模式」。真实 CloudBase 账号不会加载演示推荐、心动、会话和预设照片。scheme 默认关闭 `--ui-test-match-cards`，只有专门 UI 测试才应启用该参数。

## 测试与发布

`BaziTests` 包含会话轮换、注销与切换账号竞态、资料映射、HTTP 请求及 AppStore 状态测试。这些使用模拟响应，不需要云端密码，**不能替代真实环境的用户隔离验证**。本次接入的实际构建结果以 PR 中的 CI 检查为准。

正式上线仍需完成自助注册/找回密码、账号注销服务、照片上传与审核、真实推荐与聊天授权、举报处理、正式政策和支持入口。当前没有完整云端注销服务，所以真实账号设置不会显示本地删号按钮。只删除认证账号不会自动删除业务资料，后端必须显式清理。

微信登录尚未接入。Apple 登录、短信及其他账号渠道应在后端验证并映射到同一 CloudBase 身份后再开放。开发接入版本尚不具备完整 App Store 提交条件。

## 代码位置

- `KKT111/CloudBaseClient.swift`：认证、会话恢复、刷新、退出与普通用户 REST 请求。
- `KKT111/CloudBaseProfileRepository.swift`：两张业务表的请求、归属检查、日期映射。
- `KKT111/AppStore.swift`：欢迎页、入门、云端恢复和账号状态。
- `backend/cloudbase/`：当前 CloudBase SQL 与检查说明。根目录 `BACKEND_SCHEMA.sql` 是历史架构草稿，不适用于本环境。


