-- GN Games: uploaded games (Supabase database + file storage)
-- Paste this whole file into Supabase > SQL Editor > New query, then click Run.
-- Run chat-setup.sql first: this uses its accounts and its is_admin() check,
-- so only chat accounts marked as admin can upload, edit or delete games.
-- Safe to run again: it never deletes games or uploaded files.

-- ========== THE GAME LIST ==========
create table if not exists public.games (
  id         bigint generated always as identity primary key,
  title      text not null check (char_length(title) between 1 and 80),
  category   text not null default 'Other',
  path       text not null unique,          -- where the file is in storage, like "drift-mad-k3x9/index.html"
  size       bigint not null default 0,      -- bytes, for the storage meter
  published  boolean not null default true,  -- false = hidden from the homepage
  created_at timestamptz not null default now()
);

alter table public.games enable row level security;

drop policy if exists "anyone sees published games" on public.games;
drop policy if exists "admins manage games" on public.games;

-- Everyone (even people who never made an account) can see published games.
create policy "anyone sees published games" on public.games
  for select using (published or public.is_admin());
-- Only admins can add, edit, hide or delete.
create policy "admins manage games" on public.games
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- ========== THE FILES ==========
-- A public bucket called "games". 50 MB per file is the most the free plan allows.
insert into storage.buckets (id, name, public, file_size_limit)
values ('games', 'games', true, 52428800)
on conflict (id) do update set public = true, file_size_limit = 52428800;

drop policy if exists "game files readable" on storage.objects;
drop policy if exists "admins upload game files" on storage.objects;
drop policy if exists "admins change game files" on storage.objects;
drop policy if exists "admins delete game files" on storage.objects;

create policy "game files readable" on storage.objects
  for select using (bucket_id = 'games');
create policy "admins upload game files" on storage.objects
  for insert to authenticated with check (bucket_id = 'games' and public.is_admin());
create policy "admins change game files" on storage.objects
  for update to authenticated using (bucket_id = 'games' and public.is_admin()) with check (bucket_id = 'games' and public.is_admin());
create policy "admins delete game files" on storage.objects
  for delete to authenticated using (bucket_id = 'games' and public.is_admin());

-- ========== MAKE YOURSELF AN ADMIN ==========
-- If you aren't one yet, change the name below to your chat name (like 'Cooper S.'),
-- remove the two dashes at the start of the line, and run just that line.
-- update public.profiles set is_admin = true where username = 'Your N.';
