-- The whole account server, in three tables.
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
