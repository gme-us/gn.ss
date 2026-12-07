-- GN.SS Chat: notifications add-on
-- Run AFTER chat-setup.sql. Safe to run again; it does NOT delete accounts or messages.
-- Paste into Supabase > SQL Editor > New query, then click Run.

-- Lets the database call the "push" Edge Function.
create extension if not exists pg_net;

-- Each browser that turned on notifications (one person can have several).
create table if not exists public.push_subscriptions (
  endpoint   text primary key,
  user_id    uuid not null default auth.uid() references public.profiles on delete cascade,
  p256dh     text not null,
  auth       text not null,
  created_at timestamptz not null default now()
);
alter table public.push_subscriptions enable row level security;

drop policy if exists "manage your own notification devices" on public.push_subscriptions;
create policy "manage your own notification devices" on public.push_subscriptions
  for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- Each message only ever sends notifications once.
alter table public.messages add column if not exists notified boolean not null default false;

-- When a message is sent, tell the push function (it decides who gets notified).
create or replace function public.notify_push() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform net.http_post(
    url     := 'https://mqnxzrnirpcdnfdygqfh.supabase.co/functions/v1/push',
    body    := jsonb_build_object('id', new.id),
    headers := '{"Content-Type": "application/json"}'::jsonb
  );
  return new;
end $$;

drop trigger if exists messages_notify_push on public.messages;
create trigger messages_notify_push
  after insert on public.messages
  for each row execute function public.notify_push();
