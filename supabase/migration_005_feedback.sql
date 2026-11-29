-- NorthStep migration 005: the feedback box, plus two read-only lists for you (the founder).
-- Run once in the Supabase SQL editor, AFTER migration_004. Safe to read: it only ADDS a table, a trigger and two views.
--
-- What it does, in plain words
--   * public.feedback: notes testers send from the app (a bug, an idea, or something else). A tester can add and see
--     only THEIR OWN notes. Nobody else can read them from the app. You read them in the SQL editor (see below).
--   * At most 10 notes per person per hour, and each note is 5 to 1000 characters.
--   * app.feedback_inbox: your list of notes, newest first, with the sender's email. Private: only the SQL editor can open it.
--   * app.due_checkins: testers whose day-21 check-in is open and not sent yet, with their email, so you can nudge them.

create table public.feedback (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  kind       text not null check (kind in ('bug', 'idea', 'other')),
  message    text not null check (length(btrim(message)) between 5 and 1000),
  page       text check (page is null or page ~ '^[a-z0-9_-]{1,30}$'),
  created_at timestamptz not null default now()
);
create index feedback_user_idx on public.feedback (user_id, created_at desc);

alter table public.feedback enable row level security;
create policy feedback_insert_own on public.feedback for insert to authenticated with check (user_id = (select auth.uid()));
create policy feedback_select_own on public.feedback for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.feedback from anon, authenticated;
grant insert, select on public.feedback to authenticated;

create or replace function app.feedback_limit() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from public.feedback f where f.user_id = new.user_id and f.created_at > now() - interval '1 hour') >= 10 then
    raise exception 'too many feedback notes';
  end if;
  return new;
end $$;
create trigger feedback_limit before insert on public.feedback for each row execute function app.feedback_limit();

create or replace view app.feedback_inbox as
  select f.created_at, f.kind, u.email, f.page, f.message
    from public.feedback f join auth.users u on u.id = f.user_id
   order by f.created_at desc;

create or replace view app.due_checkins as
  select u.email, r.started_at, floor(extract(epoch from (now() - r.started_at)) / 86400)::int as days_since_start
    from public.roadmaps r
    join auth.users u on u.id = r.user_id
   where r.started_at <= now() - interval '21 days'
     and not exists (select 1 from public.checkins c where c.roadmap_id = r.id)
   order by r.started_at;

revoke all on app.feedback_inbox, app.due_checkins from public, anon, authenticated;
