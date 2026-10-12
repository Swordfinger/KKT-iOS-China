-- 知缘 / CloudBase PG：收紧整表清空权限
-- 已建表的环境执行本文件即可；不要重复执行初始化文件。
-- 在 SQL 编辑器以「管理员」执行这条语句。
-- 仅撤销两个业务表的 TRUNCATE 授权，不执行清空，不删除记录。
-- 本语句不修改平台角色成员关系，不使用 CASCADE。
-- 执行后运行 04_cloudbase_truncate_check.sql 确认有效权限。
REVOKE TRUNCATE ON TABLE
    public.public_profiles, public.private_birth_data
    FROM authenticated, PUBLIC;
