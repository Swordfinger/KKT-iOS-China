-- HISTORICAL ARCHITECTURE SKETCH. DO NOT RUN in the configured CloudBase environment.
-- The active CloudBase schema is backend/cloudbase/001_profiles.sql (text auth.uid()).
-- This older UUID/Apple design is retained only as a reference for future features.
create type account_status as enum ('active', 'banned', 'deletion_pending');
create type moderation_status as enum ('pending', 'approved', 'rejected');

create table users (
    id uuid primary key,
    apple_subject text not null unique,
    date_of_birth date not null,
    status account_status not null default 'active',
    role text not null default 'user' check (role in ('user', 'moderator', 'admin')),
    created_at timestamptz not null default now(),
    check (date_of_birth <= current_date - interval '18 years')
);

create table public_profiles (
    user_id uuid primary key references users(id) on delete cascade,
    nickname text not null,
    introduction text not null default '',
    city text not null,
    interests jsonb not null default '[]',
    dating_goal text not null,
    photo_key text,
    content_status moderation_status not null default 'pending',
    authorized_cultural_summary text
);

create table private_birth_data (
    user_id uuid primary key references users(id) on delete cascade,
    calendar_kind text not null check (calendar_kind in ('gregorian', 'lunar')),
    local_birth_date date not null,
    local_birth_time time,
    birth_time_known boolean not null,
    lunar_leap_month boolean,
    birth_city text not null,
    iana_time_zone text not null,
    calculation_version text not null,
    encrypted_payload bytea not null
);

create table reactions (
    from_user uuid references users(id) on delete cascade,
    to_user uuid references users(id) on delete cascade,
    interested boolean not null,
    created_at timestamptz not null default now(),
    primary key (from_user, to_user),
    check (from_user <> to_user)
);

create table matches (
    id uuid primary key,
    user_low uuid references users(id) on delete cascade,
    user_high uuid references users(id) on delete cascade,
    active boolean not null default true,
    created_at timestamptz not null default now(),
    unique (user_low, user_high),
    check (user_low <> user_high)
);

create table blocks (
    blocker uuid references users(id) on delete cascade,
    blocked uuid references users(id) on delete cascade,
    created_at timestamptz not null default now(),
    primary key (blocker, blocked),
    check (blocker <> blocked)
);

create table messages (
    id uuid primary key,
    match_id uuid not null references matches(id) on delete cascade,
    sender_id uuid not null references users(id) on delete cascade,
    body text not null check (char_length(body) between 1 and 4000),
    moderation_status moderation_status not null default 'pending',
    client_nonce uuid not null unique,
    created_at timestamptz not null default now()
);

create table reports (
    id uuid primary key,
    reporter_id uuid not null references users(id) on delete cascade,
    reported_user_id uuid not null references users(id) on delete cascade,
    message_id uuid references messages(id) on delete set null,
    reason text not null,
    status text not null default 'open',
    created_at timestamptz not null default now()
);

-- Required server transaction rules (not expressed by schema alone):
-- 1. Create a match only when both directed reactions are interested=true.
-- 2. Insert a message only when sender belongs to an active match and neither user blocks the other.
-- 3. Recommendation queries exclude banned/incomplete/underage/blocked users and enforce both preferences.
-- 4. Public APIs never select from private_birth_data. Admin reads require audited, least-privilege access.


