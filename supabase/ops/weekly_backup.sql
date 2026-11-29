-- NorthStep weekly backup. READ ONLY: it changes nothing.
-- Run the whole thing in the Supabase SQL editor, then download the result as CSV.
-- You should see 14 rows. In the _info row, tables_not_in_backup must be [].
-- The file holds personal data. Never put it on GitHub, in a chat or in an email.
-- Do not open and re-save it in Excel or Sheets: long cells get cut off.
-- Passwords are NOT saved. After a restore, people use "Forgot password".
select table_name, row_count, data::text as data, md5(data::text) as checksum
from (
  select 'auth.users' as table_name, count(*) as row_count, coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]'::jsonb) as data
    from (select id, email, created_at, updated_at, email_confirmed_at, last_sign_in_at, raw_app_meta_data, raw_user_meta_data
            from auth.users) x
  union all
  select 'app.assignments', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.user_id), '[]'::jsonb) from app.assignments x
  union all
  select 'public.profiles', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.user_id), '[]'::jsonb) from public.profiles x
  union all
  select 'public.answers', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]'::jsonb) from public.answers x
  union all
  select 'public.scores', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]'::jsonb) from public.scores x
  union all
  select 'public.roadmaps', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]'::jsonb) from public.roadmaps x
  union all
  select 'public.step_events', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]'::jsonb) from public.step_events x
  union all
  select 'public.checkins', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]'::jsonb) from public.checkins x
  union all
  select 'public.pivots', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]'::jsonb) from public.pivots x
  union all
  select 'public.labels', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.roadmap_id), '[]'::jsonb) from public.labels x
  union all
  select 'public.user_state', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.user_id), '[]'::jsonb) from public.user_state x
  union all
  select 'public.shares', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.token), '[]'::jsonb) from public.shares x
  union all
  select 'public.feedback', count(*), coalesce(jsonb_agg(to_jsonb(x) order by x.id), '[]'::jsonb) from public.feedback x
  union all
  select '_info', 0, jsonb_build_object('taken_at', now(), 'format', 1,
    'tables_not_in_backup', coalesce((select jsonb_agg(schemaname || '.' || tablename) from pg_tables
       where schemaname in ('public', 'app') and tablename <> 'restore_in'
         and schemaname || '.' || tablename not in ('app.assignments', 'public.profiles', 'public.answers', 'public.scores', 'public.roadmaps', 'public.step_events', 'public.checkins', 'public.pivots', 'public.labels', 'public.user_state', 'public.shares', 'public.feedback', 'app.user_state_history')), '[]'::jsonb))
) b;
