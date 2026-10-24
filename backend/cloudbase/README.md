# CloudBase 开发后端

已配置上海环境 `kkt-ios-china-d5gzzdbf31b71256c`，HTTP 基址为 `https://kkt-ios-china-d5gzzdbf31b71256c.api.tcloudbasegateway.com`。

## SQL 文件用途

| 文件 | 用途 |
| --- | --- |
| `001_profiles.sql` | **仅用于新的空环境**。创建两张业务表，设置本人行级策略，授予普通登录用户 CRUD。已有表会中止，不会覆盖数据。 |
| `002_revoke_truncate.sql` | 撤销普通登录用户及 PUBLIC 的整表清空权限，可在现有环境执行。 |
| `verify_structure.sql` | 只读检查类型、策略、登录标识函数及有效权限。 |
| `verify_truncate.sql` | 只读检查登录角色的 CRUD/TRUNCATE 权限。 |

当前环境已有两张表且 TRUNCATE 已撤销，无需再建表。源码接入不会自动执行任何迁移。`authenticated` 和 `anon` 在实际数据库中存在；以查询结果为准，控制台的 SQL 文本提示可能不识别这些角色。

两表 `user_id` 使用 `text` 和 `auth.uid()` 的 JWT sub，客户端 upsert 使用当前已认证会话的字符串身份。`auth.users.id` 在该环境是 bigint，没有在业务表建立到它的外键。`private_birth_data.user_id` 关联 `public_profiles.user_id`，删除公开资料会级联删除出生资料。

策略允许 authenticated 仅访问本人行；anon 没有表或列 CRUD 权限。普通登录角色必须不是表拥有者、超级用户或 BYPASSRLS，也不能继承这些权限。TRUNCATE 不受行级策略保护，必须单独撤销。SQL 编辑器的管理员执行结果不能证明普通用户隔离。

## HTTP 接口

客户端通过 `POST /auth/v1/signin` 进行用户名密码登录，并为认证请求附带稳定的 `x-device-id`。`POST /auth/v1/token` 使用 refresh token 更新会话；轮换成功后同时保存新的 access/refresh token。客户端合并并发刷新请求，避免重复使用已轮换的旧 token。

业务表使用 `/v1/rdb/rest/public_profiles` 和 `/v1/rdb/rest/private_birth_data`，仅附带普通用户 `Authorization: Bearer <access_token>`。不需要向 App 提供管理员 API key。读取限定本人 `user_id`；保存使用 `on_conflict=user_id` 及 `Prefer: return=representation,resolution=merge-duplicates`。客户端逐次确认返回的身份归属和记录数量；最终授权由服务器/RLS 强制执行。

两表写入为两个 HTTP 请求，不是一个数据库事务。公开资料已保存而出生资料失败时，App 保留补全状态并允许重试，不会显示完成。若后续需要事务，应实现经过审核的后端函数。

## 真实隔离验收（待执行）

使用虚构账号和资料，在独立测试环境进行。不要在日志、Issue、PR 或截图中贴 token。测试请求应由可信的本机工具使用普通用户登录会话发出，不能借助管理员、service-role 或 SQL 编辑器管理员身份代替。

1. A/B 分别正常登录，各自读取和写入本人资料，确认请求经过真实 HTTP 网关。
2. 先确认 B 的目标记录存在，A 尝试按 B 的 ID 读取两表，应无法取得 B 的行。
3. A 对 B 的记录 PATCH/DELETE 后，再用 B 登录读取，确认记录仍存在且内容不变。200 空数组或 204 本身不是验证完成的证据。
4. 用尚未占用的 B 身份做冒用 INSERT 测试，应明确被行级策略拒绝；已存在主键导致的重复错误不能证明策略安全。将 A 的 owner 改成 B 也应被拒绝，应在没有出生表外键干扰的测试记录上验证并读取确认原 owner 未变。
5. 登录过期、刷新失败和退出后不能继续读写。新账号和旧账号的本机照片也不能混用。
6. 无 token 请求应被网关拒绝。这个结果仅证明网关鉴权；匿名数据库角色的权限仍需上述结构检查或独立匿名身份验证。

上述验收尚未使用真实 A/B token 执行。仓库 mock 测试只能验证客户端行为，不构成部署环境的安全结论。

## 后续服务

两表当前仅供本人访问。其他用户展示需要单独审核的公开接口，不能为发现页直接开放整个出生表。账号注销必须通过后端显式清理业务表，并继续清理照片、匹配、聊天等资源；只删除 CloudBase 认证账号不会自动清理这些业务数据。

## 官方依据

- [用户名密码登录](https://docs.cloudbase.net/http-api/auth/auth-sign-in)
- [会话刷新与 token 轮换](https://docs.cloudbase.net/http-api/auth/auth-grant-token)
- [退出登录](https://docs.cloudbase.net/http-api/auth/auth-sign-out)
- [PostgreSQL REST 接口](https://docs.cloudbase.net/http-api/pgdb/postgresql-restful-api)
- [PostgreSQL 行级安全](https://www.postgresql.org/docs/current/ddl-rowsecurity.html)
