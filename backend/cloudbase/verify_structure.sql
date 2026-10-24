-- 知缘 / CloudBase PG：只读检查
-- 复制全部内容到「SQL 编辑器」，选择「管理员」执行。
-- 只读取结构及权限元数据；不读取用户资料或出生数据，也不修改数据库。
-- 输出一个 JSON 结果。请复制完整结果以便核对。
-- 本检查不能替代两个真实登录账号的客户端隔离测试。

WITH wanted(table_name) AS (
    VALUES ('public_profiles'::text), ('private_birth_data'::text)
), tables AS (
    SELECT w.table_name, c.oid, n.oid AS schema_oid,
           c.relowner, c.relrowsecurity, c.relforcerowsecurity
    FROM wanted w
    LEFT JOIN pg_catalog.pg_namespace n ON n.nspname = 'public'
    LEFT JOIN pg_catalog.pg_class c
      ON c.relnamespace = n.oid AND c.relname = w.table_name
      AND c.relkind IN ('r', 'p')
)
SELECT jsonb_pretty(jsonb_build_object(
    '用途', '只读结构检查；真实用户隔离尚待验证',
    '业务表', (
        SELECT jsonb_agg(jsonb_build_object(
            '表', t.table_name,
            '存在', t.oid IS NOT NULL,
            'RLS已开启', t.relrowsecurity,
            '强制RLS', t.relforcerowsecurity,
            '表拥有者', pg_catalog.pg_get_userbyid(t.relowner),
            'user_id字段', (
                SELECT jsonb_build_object(
                    '类型', pg_catalog.format_type(a.atttypid, a.atttypmod),
                    '非空', a.attnotnull,
                    '默认值', pg_catalog.pg_get_expr(d.adbin, d.adrelid)
                )
                FROM pg_catalog.pg_attribute a
                LEFT JOIN pg_catalog.pg_attrdef d
                  ON d.adrelid = a.attrelid AND d.adnum = a.attnum
                WHERE a.attrelid = t.oid AND a.attname = 'user_id'
                  AND a.attnum > 0 AND NOT a.attisdropped
            ),
            '全部行级策略', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    '名称', p.policyname, '类型', p.permissive,
                    '角色', p.roles, '操作', p.cmd,
                    '现有行限制', p.qual, '写入限制', p.with_check
                ) ORDER BY p.policyname)
                FROM pg_catalog.pg_policies p
                WHERE p.schemaname = 'public' AND p.tablename = t.table_name
            ), '[]'::jsonb),
            '有效角色权限', (
                SELECT jsonb_agg(jsonb_build_object(
                    '角色', desired_role.role_name,
                    '角色存在', r.oid IS NOT NULL,
                    '超级用户', r.rolsuper, '绕过RLS', r.rolbypassrls,
                    'Schema访问权限', CASE WHEN r.oid IS NOT NULL AND t.schema_oid IS NOT NULL
                        THEN pg_catalog.has_schema_privilege(r.oid, t.schema_oid, 'USAGE') END,
                    '直接或继承表拥有者权限',
                        CASE WHEN r.oid IS NOT NULL AND t.relowner IS NOT NULL
                        THEN pg_catalog.pg_has_role(r.oid, t.relowner, 'USAGE') END,
                    '可读取', CASE WHEN r.oid IS NOT NULL AND t.oid IS NOT NULL
                        THEN pg_catalog.has_table_privilege(r.oid, t.oid, 'SELECT') END,
                    '可插入', CASE WHEN r.oid IS NOT NULL AND t.oid IS NOT NULL
                        THEN pg_catalog.has_table_privilege(r.oid, t.oid, 'INSERT') END,
                    '可更新', CASE WHEN r.oid IS NOT NULL AND t.oid IS NOT NULL
                        THEN pg_catalog.has_table_privilege(r.oid, t.oid, 'UPDATE') END,
                    '可删除', CASE WHEN r.oid IS NOT NULL AND t.oid IS NOT NULL
                        THEN pg_catalog.has_table_privilege(r.oid, t.oid, 'DELETE') END,
                    '可清空整表', CASE WHEN r.oid IS NOT NULL AND t.oid IS NOT NULL
                        THEN pg_catalog.has_table_privilege(r.oid, t.oid, 'TRUNCATE') END,
                    '有任意列读取权限', CASE WHEN r.oid IS NOT NULL AND t.oid IS NOT NULL
                        THEN pg_catalog.has_any_column_privilege(r.oid, t.oid, 'SELECT') END,
                    '有任意列插入权限', CASE WHEN r.oid IS NOT NULL AND t.oid IS NOT NULL
                        THEN pg_catalog.has_any_column_privilege(r.oid, t.oid, 'INSERT') END,
                    '有任意列更新权限', CASE WHEN r.oid IS NOT NULL AND t.oid IS NOT NULL
                        THEN pg_catalog.has_any_column_privilege(r.oid, t.oid, 'UPDATE') END
                ) ORDER BY desired_role.role_name)
                FROM (VALUES ('anon'), ('authenticated')) desired_role(role_name)
                LEFT JOIN pg_catalog.pg_roles r ON r.rolname = desired_role.role_name
            )
        ) ORDER BY t.table_name) FROM tables t
    ),
    '登录标识函数', (
        SELECT jsonb_agg(jsonb_build_object(
            '函数', desired_function.function_name,
            '存在', p.oid IS NOT NULL,
            '返回类型', pg_catalog.pg_get_function_result(p.oid),
            '定义', pg_catalog.pg_get_functiondef(p.oid)
        ) ORDER BY desired_function.function_name)
        FROM (VALUES ('uid'), ('jwt')) desired_function(function_name)
        LEFT JOIN pg_catalog.pg_namespace n ON n.nspname = 'auth'
        LEFT JOIN pg_catalog.pg_proc p ON p.pronamespace = n.oid
          AND p.proname = desired_function.function_name
          AND p.pronargs = 0 AND p.prokind = 'f'
    ),
    '平台账号ID字段类型', (
        SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
        FROM pg_catalog.pg_attribute a
        JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'auth' AND c.relname = 'users'
          AND a.attname = 'id' AND a.attnum > 0 AND NOT a.attisdropped
    )
)) AS "检查结果";
