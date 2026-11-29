-- NorthStep backend schema, v1 (23 Nov 2026).
-- Target: Supabase (Postgres 15+). Run once in the Supabase SQL editor.
-- Stores only what the algorithm spec lists under "Data to log from day one".
--
-- Security model, in plain words
--   * Every user can only see and add THEIR OWN rows. Enforced by the database (row-level security),
--     not by the app, so a bug in the app cannot leak another user's data.
--   * The hidden-score group (15% of users, chosen at random at signup) is also enforced here: those users
--     cannot read their fit score until they have submitted the day-21 check-in.
--   * Scores, labels and the hidden-score flag can only be written by the server (service role).
--   * Users cannot backdate anything: start times and step times are set by the database clock.

create schema if not exists app;
revoke all on schema app from public;

-- ---------------------------------------------------------------------------------------------
-- 1. Profiles (signup). Under-16 is rejected: the age band list has no value below 16.
-- ---------------------------------------------------------------------------------------------
create table public.profiles (
  user_id         uuid primary key references auth.users (id) on delete cascade,
  country         text not null check (country in ('India', 'US', 'Other')),
  age_band        text not null check (age_band in ('16-17', '18-22', '23-29', '30-39', '40+')),
  signup_source   text check (signup_source is null or signup_source ~ '^[a-z0-9_-]{1,60}$'),
  consent_version text not null check (length(consent_version) between 1 and 40),
  consented_at    timestamptz not null default now(),
  created_at      timestamptz not null default now(),
  last_active_at  timestamptz not null default now()
);

-- Hidden-score assignment. Lives in the private "app" schema: users cannot read or change it.
create table app.assignments (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  holdout     boolean not null,
  assigned_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------------------------
-- 2. Answers. Append-only: every answer is kept with the question version so we can re-score later.
-- ---------------------------------------------------------------------------------------------
create table public.answers (
  id               bigint generated always as identity primary key,
  user_id          uuid not null references auth.users (id) on delete cascade,
  kind             text not null check (kind in ('questionnaire', 'niche_interest', 'niche_work', 'niche_tried', 'niche_hobbies')),
  question_version text not null check (length(question_version) between 1 and 40),
  payload          jsonb not null check (jsonb_typeof(payload) = 'object' and pg_column_size(payload) < 20000),
  created_at       timestamptz not null default now()
);
create index on public.answers (user_id, created_at);

-- ---------------------------------------------------------------------------------------------
-- 3. Scores shown. Written by the server only.
-- ---------------------------------------------------------------------------------------------
create table public.scores (
  id                 bigint generated always as identity primary key,
  user_id            uuid not null references auth.users (id) on delete cascade,
  kind               text not null check (kind in ('fit', 'niche')),
  model_version      text not null,
  value              numeric check (value between 0 and 100),
  payload            jsonb not null default '{}'::jsonb,
  hidden_at_creation boolean not null,
  created_at         timestamptz not null default now()
);
create index on public.scores (user_id, created_at);

-- ---------------------------------------------------------------------------------------------
-- 4. Roadmaps, step activity and the day-21 check-in.
-- ---------------------------------------------------------------------------------------------
create table public.roadmaps (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users (id) on delete cascade,
  niche_id      text not null check (length(niche_id) between 1 and 60),
  phase1_total  int  not null check (phase1_total between 1 and 200),
  started_at    timestamptz not null default now()
);
create index on public.roadmaps (user_id);

create table public.step_events (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  roadmap_id uuid not null references public.roadmaps (id) on delete cascade,
  step_id    text not null check (length(step_id) between 1 and 80),
  done       boolean not null,
  at         timestamptz not null default now()
);
create index on public.step_events (roadmap_id, step_id, at);

create table public.checkins (
  id               bigint generated always as identity primary key,
  user_id          uuid not null references auth.users (id) on delete cascade,
  roadmap_id       uuid not null references public.roadmaps (id) on delete cascade,
  day              int  not null default 21 check (day = 21),
  fit_rating       int  not null check (fit_rating between 1 and 5),
  niche_felt_right int  check (niche_felt_right between 1 and 5),
  comment          text check (comment is null or length(comment) <= 1000),
  created_at       timestamptz not null default now(),
  unique (roadmap_id, day)
);

-- ---------------------------------------------------------------------------------------------
-- 5. Pivot, and the labels computed from the above (server-only).
-- ---------------------------------------------------------------------------------------------
create table public.pivots (
  id             bigint generated always as identity primary key,
  user_id        uuid not null references auth.users (id) on delete cascade,
  from_field     text not null check (length(from_field) between 1 and 80),
  to_field       text not null check (length(to_field) between 1 and 80),
  skills_carried jsonb not null default '[]'::jsonb check (jsonb_typeof(skills_carried) = 'array'),
  created_at     timestamptz not null default now()
);

create table public.labels (
  roadmap_id  uuid primary key references public.roadmaps (id) on delete cascade,
  user_id     uuid not null references auth.users (id) on delete cascade,
  y           int  not null check (y in (0, 1)),
  no_checkin  boolean not null,
  completion  numeric not null check (completion between 0 and 1),
  computed_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------------------------
-- 6. Triggers: database clock for users, row caps, check-in gate, hidden-score assignment.
--    Each guard only applies to signed-in users (auth.uid() is not null). The server and admin
--    tools are not affected, so they can import or fix data.
-- ---------------------------------------------------------------------------------------------
create function app.stamp_time() returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  if auth.uid() is not null then
    if tg_table_name = 'roadmaps' then new.started_at := now(); end if;
    if tg_table_name = 'step_events' then new.at := now(); end if;
  end if;
  return new;
end $$;

create trigger roadmaps_stamp    before insert on public.roadmaps    for each row execute function app.stamp_time();
create trigger step_events_stamp before insert on public.step_events for each row execute function app.stamp_time();

create function app.enforce_cap() returns trigger language plpgsql security definer set search_path = '' as $$
declare n bigint; cap int := tg_argv[0]::int;
begin
  if auth.uid() is not null then
    execute format('select count(*) from %I.%I where user_id = $1', tg_table_schema, tg_table_name) into n using new.user_id;
    if n >= cap then raise exception 'row limit reached for %', tg_table_name using errcode = '54000'; end if;
  end if;
  return new;
end $$;

create trigger answers_cap     before insert on public.answers     for each row execute function app.enforce_cap('500');
create trigger step_events_cap before insert on public.step_events for each row execute function app.enforce_cap('5000');
create trigger roadmaps_cap    before insert on public.roadmaps    for each row execute function app.enforce_cap('20');
create trigger pivots_cap      before insert on public.pivots      for each row execute function app.enforce_cap('50');

create function app.checkin_gate() returns trigger language plpgsql security definer set search_path = '' as $$
declare s timestamptz;
begin
  if auth.uid() is not null then
    select started_at into s from public.roadmaps where id = new.roadmap_id;
    if s is null or now() < s + interval '21 days' then
      raise exception 'the check-in opens on day 21' using errcode = '22023';
    end if;
  end if;
  return new;
end $$;
create trigger checkins_gate before insert on public.checkins for each row execute function app.checkin_gate();

-- Random 15% at signup. The fraction is set here and nowhere else.
create function app.assign_holdout() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into app.assignments (user_id, holdout) values (new.user_id, random() < 0.15) on conflict do nothing;
  return new;
end $$;
create trigger profiles_assign after insert on public.profiles for each row execute function app.assign_holdout();

-- Can this user see their FIT score yet? Yes unless in the hidden-score group and no check-in submitted.
create function app.fit_visible(p_user uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select not coalesce((select holdout from app.assignments where user_id = p_user), false)
         or exists (select 1 from public.checkins where user_id = p_user)
$$;

-- ---------------------------------------------------------------------------------------------
-- 7. Labels: same rule as the Python code (fit.make_label).
--    y = 1 if at least 60% of Phase 1 steps were done within 21 days AND the day-21 fit rating is 4 or 5.
--    No check-in = y 0, flagged. Dropouts stay in the data.
-- ---------------------------------------------------------------------------------------------
create function app.compute_label(p_roadmap uuid) returns void language plpgsql security definer set search_path = '' as $$
declare r public.roadmaps%rowtype; v_done int; v_rating int; v_y int; v_no boolean;
begin
  select * into r from public.roadmaps where id = p_roadmap;
  if not found then raise exception 'unknown roadmap'; end if;

  select count(*) into v_done from (
    select distinct on (step_id) step_id, done
    from public.step_events
    where roadmap_id = p_roadmap and at <= r.started_at + interval '21 days'
    order by step_id, at desc, id desc) s
  where s.done;
  v_done := least(v_done, r.phase1_total);

  select fit_rating into v_rating from public.checkins where roadmap_id = p_roadmap and day = 21;
  if v_rating is null then
    v_no := true;  v_y := 0;
  else
    v_no := false;
    v_y := case when v_done * 100 >= 60 * r.phase1_total and v_rating >= 4 then 1 else 0 end;
  end if;

  insert into public.labels (roadmap_id, user_id, y, no_checkin, completion)
  values (p_roadmap, r.user_id, v_y, v_no, v_done::numeric / r.phase1_total)
  on conflict (roadmap_id) do update
    set y = excluded.y, no_checkin = excluded.no_checkin, completion = excluded.completion, computed_at = now();
end $$;

-- Daily job. Labels a roadmap once its check-in exists (from day 21), or as a dropout at day 28 with no
-- check-in. Re-labels a dropout if a late check-in arrives. Returns how many labels were written.
create function app.compute_due_labels() returns int language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0;
begin
  for r in
    select rm.id from public.roadmaps rm
    left join public.labels l on l.roadmap_id = rm.id
    where (l.roadmap_id is null
           and (rm.started_at + interval '28 days' <= now()
                or (rm.started_at + interval '21 days' <= now()
                    and exists (select 1 from public.checkins c where c.roadmap_id = rm.id))))
       or (l.no_checkin and exists (select 1 from public.checkins c where c.roadmap_id = rm.id))
  loop
    perform app.compute_label(r.id);
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------------------------------------
-- 8. User rights: export and delete my data (the app calls these).
-- ---------------------------------------------------------------------------------------------
create function public.export_my_data() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'profile',    (select to_jsonb(p) from public.profiles p where p.user_id = auth.uid()),
    'answers',    coalesce((select jsonb_agg(to_jsonb(a) order by a.id) from public.answers a where a.user_id = auth.uid()), '[]'),
    'scores',     coalesce((select jsonb_agg(to_jsonb(s) order by s.id) from public.scores s
                            where s.user_id = auth.uid() and (s.kind <> 'fit' or app.fit_visible(auth.uid()))), '[]'),
    'roadmaps',   coalesce((select jsonb_agg(to_jsonb(r)) from public.roadmaps r where r.user_id = auth.uid()), '[]'),
    'step_events',coalesce((select jsonb_agg(to_jsonb(e) order by e.id) from public.step_events e where e.user_id = auth.uid()), '[]'),
    'checkins',   coalesce((select jsonb_agg(to_jsonb(c) order by c.id) from public.checkins c where c.user_id = auth.uid()), '[]'),
    'pivots',     coalesce((select jsonb_agg(to_jsonb(v) order by v.id) from public.pivots v where v.user_id = auth.uid()), '[]'))
$$;

create function public.delete_my_account() returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'not signed in' using errcode = '28000'; end if;
  delete from auth.users where id = auth.uid();   -- cascades to every table above
end $$;

-- ---------------------------------------------------------------------------------------------
-- 9. Access rules. Start from nothing, then grant only what is needed.
-- ---------------------------------------------------------------------------------------------
alter default privileges in schema public revoke all on tables    from anon, authenticated;
alter default privileges in schema public revoke all on functions from anon, authenticated, public;
revoke all on all tables    in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
revoke all on all functions in schema app    from public, anon, authenticated;
revoke all on all tables    in schema app    from public, anon, authenticated;

alter table public.profiles    enable row level security;
alter table public.answers     enable row level security;
alter table public.scores      enable row level security;
alter table public.roadmaps    enable row level security;
alter table public.step_events enable row level security;
alter table public.checkins    enable row level security;
alter table public.pivots      enable row level security;
alter table public.labels      enable row level security;   -- no policy: only the server can touch it
alter table app.assignments    enable row level security;   -- no policy: only the server can touch it

create policy profiles_select on public.profiles for select to authenticated using (user_id = auth.uid());
create policy profiles_insert on public.profiles for insert to authenticated with check (user_id = auth.uid());
create policy profiles_update on public.profiles for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy answers_select on public.answers for select to authenticated using (user_id = auth.uid());
create policy answers_insert on public.answers for insert to authenticated with check (user_id = auth.uid());

create policy scores_select on public.scores for select to authenticated
  using (user_id = auth.uid() and (kind <> 'fit' or app.fit_visible(user_id)));

create policy roadmaps_select on public.roadmaps for select to authenticated using (user_id = auth.uid());
create policy roadmaps_insert on public.roadmaps for insert to authenticated with check (user_id = auth.uid());

create policy step_events_select on public.step_events for select to authenticated using (user_id = auth.uid());
create policy step_events_insert on public.step_events for insert to authenticated
  with check (user_id = auth.uid() and exists (select 1 from public.roadmaps r where r.id = roadmap_id and r.user_id = auth.uid()));

create policy checkins_select on public.checkins for select to authenticated using (user_id = auth.uid());
create policy checkins_insert on public.checkins for insert to authenticated
  with check (user_id = auth.uid() and exists (select 1 from public.roadmaps r where r.id = roadmap_id and r.user_id = auth.uid()));

create policy pivots_select on public.pivots for select to authenticated using (user_id = auth.uid());
create policy pivots_insert on public.pivots for insert to authenticated with check (user_id = auth.uid());

grant usage on schema app to authenticated;
grant execute on function app.fit_visible(uuid) to authenticated;
grant select, insert on public.profiles, public.answers, public.roadmaps, public.step_events, public.checkins, public.pivots to authenticated;
grant update (last_active_at) on public.profiles to authenticated;      -- nothing else on a profile can be changed
grant select on public.scores to authenticated;                         -- read only; the server writes scores
grant execute on function public.export_my_data(), public.delete_my_account() to authenticated;
