-- 知缘 / CloudBase PG 开发环境初始化 001（修订 v3）
-- 执行：复制整个文件到 CloudBase「SQL 编辑器」，以管理员运行。
-- 用户标识来自 auth.uid()，不绑定平台 auth.users.id 的类型或含义。
-- 两张表仅允许 authenticated 用户读写本人记录；匿名访问无权限。
-- 此脚本只建开发期基础表，不写入示例数据，也不修改平台认证表。
-- 如果同名业务表已存在，停止执行，不覆盖或删除已有数据。
-- 未建立 auth.users 外键：正式注销流程须由后端显式删除个人资料，
-- 并另行清理云存储、IM；单独删除认证账号不会自动清除这些业务数据。

DO $zhiyuan_bootstrap$
BEGIN
    IF to_regprocedure('auth.uid()') IS NULL THEN
        RAISE EXCEPTION '未检测到 auth.uid()，请确认当前是 CloudBase PG 模式环境。';
    END IF;

    IF to_regclass('public.public_profiles') IS NOT NULL
       OR to_regclass('public.private_birth_data') IS NOT NULL THEN
        RAISE EXCEPTION '业务表已经存在。请先检查已有结构，不要重复初始化。';
    END IF;

    EXECUTE $ddl$CREATE TABLE public.public_profiles (
        -- 自动采用当前登录用户标识；客户端无需传入 user_id。
        user_id text PRIMARY KEY DEFAULT NULLIF(auth.uid()::text, ''),
        nickname text NOT NULL
            CHECK (char_length(btrim(nickname)) BETWEEN 1 AND 40),
        introduction text NOT NULL DEFAULT ''
            CHECK (char_length(introduction) <= 500),
        current_city_id text,
        current_city_name text NOT NULL DEFAULT '',
        interests text[] NOT NULL DEFAULT ARRAY[]::text[],
        dating_goal text NOT NULL DEFAULT 'long_term'
            CHECK (dating_goal IN ('long_term', 'marriage', 'friendship_first')),
        created_at timestamptz NOT NULL DEFAULT now()
    )$ddl$;

    EXECUTE $ddl$CREATE TABLE public.private_birth_data (
        user_id text PRIMARY KEY DEFAULT NULLIF(auth.uid()::text, '')
            REFERENCES public.public_profiles(user_id) ON DELETE CASCADE,
        calendar_kind text NOT NULL DEFAULT 'gregorian'
            CHECK (calendar_kind IN ('gregorian', 'lunar')),
        -- 无论选择哪种历法，这一列都保存换算后的公历出生日期。
        local_birth_date date NOT NULL
            CHECK (local_birth_date <= (current_date - interval '18 years')::date),
        -- 保存出生地的当地墙上时间，不要转换为设备时区或 UTC。
        local_birth_time time without time zone
            CHECK (local_birth_time < time '24:00:00'),
        unknown_birth_time boolean NOT NULL DEFAULT false,
        birth_city_id text NOT NULL
            CHECK (char_length(btrim(birth_city_id)) > 0),
        birth_city_name text NOT NULL DEFAULT '',
        iana_time_zone text NOT NULL
            CHECK (char_length(btrim(iana_time_zone)) > 0),
        lunar_year smallint,
        lunar_month smallint CHECK (lunar_month BETWEEN 1 AND 12),
        lunar_day smallint CHECK (lunar_day BETWEEN 1 AND 30),
        lunar_leap_month boolean NOT NULL DEFAULT false,
        time_basis text NOT NULL DEFAULT 'local-civil'
            CHECK (time_basis = 'local-civil'),
        day_rollover_policy text NOT NULL DEFAULT '00:00'
            CHECK (day_rollover_policy IN ('00:00', '23:00')),
        repeated_time_resolution text NOT NULL DEFAULT 'requireSelection'
            CHECK (repeated_time_resolution IN (
                'requireSelection', 'firstOccurrence', 'secondOccurrence'
            )),
        created_at timestamptz NOT NULL DEFAULT now(),
        CONSTRAINT birth_time_presence CHECK (
            (unknown_birth_time AND local_birth_time IS NULL)
            OR (NOT unknown_birth_time AND local_birth_time IS NOT NULL)
        ),
        CONSTRAINT birth_calendar_fields CHECK (
            (calendar_kind = 'gregorian'
                AND lunar_year IS NULL AND lunar_month IS NULL AND lunar_day IS NULL
                AND NOT lunar_leap_month)
            OR (calendar_kind = 'lunar'
                AND lunar_year IS NOT NULL AND lunar_year > 0
                AND lunar_month IS NOT NULL AND lunar_day IS NOT NULL)
        )
    )$ddl$;

    EXECUTE $ddl$COMMENT ON TABLE public.public_profiles IS
        '知缘开发期个人资料：当前仅本人可读写；其他用户的展示接口另行设计。'$ddl$;
    EXECUTE $ddl$COMMENT ON TABLE public.private_birth_data IS
        '知缘私密出生输入：当前仅本人可读写；不用于候选列表或公开资料响应。'$ddl$;

    EXECUTE $ddl$ALTER TABLE public.public_profiles ENABLE ROW LEVEL SECURITY$ddl$;
    EXECUTE $ddl$ALTER TABLE public.private_birth_data ENABLE ROW LEVEL SECURITY$ddl$;

    -- 收紧平台默认授权；登录用户只保留下面显式授予的四项读写权限。
    -- TRUNCATE 等整表操作不受 RLS 限制，不能留给 authenticated。
    EXECUTE $ddl$REVOKE ALL PRIVILEGES ON TABLE
        public.public_profiles, public.private_birth_data
        FROM PUBLIC, anon, authenticated$ddl$;

    EXECUTE $ddl$GRANT USAGE ON SCHEMA public TO authenticated, service_role$ddl$;
    EXECUTE $ddl$GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
        public.public_profiles, public.private_birth_data
        TO authenticated, service_role$ddl$;

    -- USING 限制现有行；WITH CHECK 拒绝伪造或改成他人的 user_id。
    EXECUTE $ddl$CREATE POLICY zhiyuan_profile_owner ON public.public_profiles
        FOR ALL TO authenticated
        USING (user_id = (SELECT NULLIF(auth.uid()::text, '')))
        WITH CHECK (user_id = (SELECT NULLIF(auth.uid()::text, '')))$ddl$;

    EXECUTE $ddl$CREATE POLICY zhiyuan_birth_owner ON public.private_birth_data
        FOR ALL TO authenticated
        USING (user_id = (SELECT NULLIF(auth.uid()::text, '')))
        WITH CHECK (user_id = (SELECT NULLIF(auth.uid()::text, '')))$ddl$;

    -- 管理员会绕过 RLS：控制台可读不代表客户端隔离已经验证。
    -- 上线前须用两个真实登录账号验证本人读写、跨账号拒绝及匿名拒绝。
    -- 开发期先使用虚构资料。出生地/时区/农历换算的语义校验后续接入后端。
    RAISE NOTICE '初始化完成：public_profiles、private_birth_data；已配置本人读写 RLS。';
END;
$zhiyuan_bootstrap$ LANGUAGE plpgsql;
