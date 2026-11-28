-- NorthStep migration 004: share links (a read-only copy of a roadmap or niche result that anyone with the link can open).
-- Run once in the Supabase SQL editor, AFTER migration_003. Safe to read: it only ADDS a table and two functions.
--
-- What it does, in plain words
--   * public.shares: one row per link. It stores a small copy of what the person chose to share (roadmap phases and
--     steps, or the niche result). It never stores a name, email, photo or fit score. The copy is made by the app.
--   * The link token is a random 22-character code made in the browser. It is the only way to find a share.
--   * A person can see, create and turn off ONLY their own links, up to 20 at a time. Links end after 30 days.
--   * Anyone (signed in or not) can open ONE link by calling get_share(token). Nobody can list or search shares.
--   * Deleting an account deletes its links (the table cascades with the person).

create table public.shares (
  token      text primary key check (token ~ '^[A-Za-z0-9_-]{22}$'),
  user_id    uuid not null references auth.users (id) on delete cascade,
  report_id  text not null check (length(report_id) between 1 and 64),
  snapshot   jsonb not null check (jsonb_typeof(snapshot) = 'object' and octet_length(snapshot::text) <= 30000),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '30 days'
);
create index shares_user_idx on public.shares (user_id, created_at desc);

alter table public.shares enable row level security;

create policy shares_select_own on public.shares for select to authenticated using (user_id = (select auth.uid()));
create policy shares_insert_own on public.shares for insert to authenticated
  with check (user_id = (select auth.uid()) and expires_at <= now() + interval '31 days');
create policy shares_delete_own on public.shares for delete to authenticated using (user_id = (select auth.uid()));
-- no update policy: a link cannot be edited, only turned off (deleted) and made again

revoke all on public.shares from anon, authenticated;
grant select, insert, delete on public.shares to authenticated;

-- at most 20 live links per person
create or replace function app.shares_limit() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.shares s where s.user_id = new.user_id and s.expires_at > now()) >= 20 then
    raise exception 'too many share links';
  end if;
  return new;
end $$;
create trigger shares_limit before insert on public.shares for each row execute function app.shares_limit();

-- open one link: returns the saved copy, or nothing if the token is wrong, turned off or expired
create or replace function public.get_share(p_token text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select s.snapshot from public.shares s where s.token = p_token and s.expires_at > now();
$$;
revoke all on function public.get_share(text) from public;
grant execute on function public.get_share(text) to anon, authenticated;

-- tidy up: remove expired links once a day, if the scheduler (pg_cron) is switched on in this project
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('northstep-clean-shares', '17 3 * * *', 'delete from public.shares where expires_at < now() - interval ''1 day''');
  end if;
end $$;
