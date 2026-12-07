-- GN.SS Chat: Supabase database setup
-- Paste this whole file into Supabase > SQL Editor > New query, then click Run.
-- Safe to run again: it first wipes the chat's own tables and starts fresh.
-- WARNING: running it again deletes every chat account's profile and every message.

-- ========== CLEAN SLATE (removes anything from an earlier run) ==========
drop trigger if exists on_auth_user_created on auth.users;
drop table if exists public.push_subscriptions cascade;   -- from chat-push.sql (re-run that after this)
drop function if exists public.notify_push() cascade;
drop table if exists public.messages cascade;
drop table if exists public.profiles cascade;
drop function if exists public.handle_new_user() cascade;
drop function if exists public.is_admin() cascade;
drop function if exists public.is_banned() cascade;
drop function if exists public.set_ban(uuid, boolean) cascade;
drop function if exists public.slow_down() cascade;
delete from auth.users where email like '%@gme-io.github.io';

-- ========== PROFILES (one per account) ==========
create table public.profiles (
  id         uuid primary key references auth.users on delete cascade,
  username   text not null check (username ~ '^[A-Z][A-Za-z]{1,14} [A-Z]\.$'),  -- like "Cooper S."
  is_admin   boolean not null default false,
  banned     boolean not null default false,
  created_at timestamptz not null default now()
);
create unique index profiles_username_lower on public.profiles (lower(username));

-- When someone signs up, make their profile from the username they typed.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, username)
  values (new.id, new.raw_user_meta_data ->> 'username');
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Small helpers the safety rules use.
create function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin from profiles where id = auth.uid()), false)
$$;

create function public.is_banned() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select banned from profiles where id = auth.uid()), true)
$$;

alter table public.profiles enable row level security;
-- Logged-in people can see the list of usernames. Nobody can edit profiles
-- directly (so nobody can make themselves admin); bans go through set_ban below.
create policy "profiles readable when logged in" on public.profiles
  for select to authenticated using (true);

-- Admin-only: ban or unban someone.
create function public.set_ban(target uuid, ban boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Only admins can ban people'; end if;
  update profiles set banned = ban where id = target and not is_admin;
end $$;

-- ========== MESSAGES ==========
-- recipient = null  -> the big group chat everyone sees
-- recipient = a user -> a private message only the two of you can see
create table public.messages (
  id         bigint generated always as identity primary key,
  sender     uuid not null default auth.uid() references public.profiles on delete cascade,
  recipient  uuid references public.profiles on delete cascade,
  body       text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
create index messages_group_time on public.messages (created_at) where recipient is null;
create index messages_dm on public.messages (sender, recipient, created_at);

alter table public.messages enable row level security;

create policy "read group chat and your own private messages" on public.messages
  for select to authenticated
  using (recipient is null or sender = auth.uid() or recipient = auth.uid());

create policy "send as yourself unless banned" on public.messages
  for insert to authenticated
  with check (sender = auth.uid() and not public.is_banned()
              and (recipient is null or recipient <> auth.uid()));

create policy "delete your own, admins delete group messages" on public.messages
  for delete to authenticated
  using (sender = auth.uid() or (recipient is null and public.is_admin()));

-- Anti-spam: at most 5 messages per 10 seconds per person.
create function public.slow_down() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from messages
      where sender = new.sender and created_at > now() - interval '10 seconds') >= 5 then
    raise exception 'Slow down! Wait a few seconds before sending more.';
  end if;
  return new;
end $$;

create trigger messages_slow_down
  before insert on public.messages
  for each row execute function public.slow_down();

-- Live updates: new messages show up instantly.
alter publication supabase_realtime add table public.messages;
alter publication supabase_realtime add table public.profiles;
