-- The whole account server, in five tables.
--
-- D1 is SQLite: run this once with
--   npx.cmd wrangler d1 execute silo --remote --file=schema.sql

create table if not exists users (
  id text primary key,
  email text not null unique,
  password_hash text not null,
  created_at integer not null
);

create table if not exists sessions (
  token_hash text primary key,
  refresh_hash text not null unique,
  user_id text not null references users (id) on delete cascade,
  expires_at integer not null,
  refresh_expires_at integer not null,
  created_at integer not null
);

create index if not exists sessions_user on sessions (user_id);
create index if not exists sessions_refresh on sessions (refresh_hash);
create index if not exists sessions_expiry on sessions (refresh_expires_at);

create table if not exists state (
  user_id text primary key references users (id) on delete cascade,
  payload text not null,
  saved_at integer not null,
  device_id text
);

-- An account the owner has blocked. It cannot sign in and every device it had
-- signed in is signed out. Removing the row unblocks it.
create table if not exists blocks (
  user_id text primary key references users (id) on delete cascade,
  blocked_at integer not null
);

-- A browser signed in to the owner's page at /admin. Kept as the SHA-256 of
-- the cookie, like a device session.
create table if not exists admin_sessions (
  token_hash text primary key,
  created_at integer not null,
  expires_at integer not null
);

-- Sign-in attempts, one row each, so the limit holds across isolates and
-- restarts. The Worker creates this too, for a database made before it.
create table if not exists attempts (
  key text not null,
  at integer not null
);

create index if not exists attempts_key on attempts (key, at);
