-- 知缘 / CloudBase PG：只读复检；以管理员执行。
-- 预期两行「可清空整表」均为 false；其余四项读写权限为 true。
-- 如果清空权限仍为 true，进一步检查继承授权；不要重建或删除表。
SELECT table_name AS "表",
       has_table_privilege('authenticated', 'public.' || table_name, 'TRUNCATE') AS "可清空整表",
       has_table_privilege('authenticated', 'public.' || table_name, 'SELECT') AS "可读取",
       has_table_privilege('authenticated', 'public.' || table_name, 'INSERT') AS "可插入",
       has_table_privilege('authenticated', 'public.' || table_name, 'UPDATE') AS "可更新",
       has_table_privilege('authenticated', 'public.' || table_name, 'DELETE') AS "可删除"
FROM (VALUES ('public_profiles'), ('private_birth_data')) AS wanted(table_name)
ORDER BY table_name;
