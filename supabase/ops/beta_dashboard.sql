-- NorthStep beta dashboard. READ ONLY. Run the whole thing in the Supabase SQL editor.
-- Combined numbers only: no names, no scores, no ratings, and no hidden-vs-visible comparison.
-- Add your own and your co-founder's test emails to the "team" list so they are not counted.
with team(email) as (values
  ('getnorthstep@gmail.com')
  -- , ('your-test-email@example.com')
),
u as (select * from auth.users a where lower(coalesce(a.email, '')) not in (select lower(email) from team)),
p as (select pr.* from public.profiles pr join u on u.id = pr.user_id),
r as (select rm.* from public.roadmaps rm join u on u.id = rm.user_id),
latest as (select distinct on (e.roadmap_id, e.step_id) e.roadmap_id, e.step_id, e.done
             from public.step_events e join r on r.id = e.roadmap_id
            order by e.roadmap_id, e.step_id, e.at desc, e.id desc),
prog as (select r.id, r.user_id, least(count(l.step_id) filter (where l.done), r.phase1_total)::numeric / r.phase1_total as share
           from r left join latest l on l.roadmap_id = r.id group by r.id, r.user_id, r.phase1_total),
seen as (select user_id, max(at) as at from (
           select user_id, last_active_at as at from p
           union all select user_id, at from public.step_events
           union all select user_id, updated_at from public.user_state) a group by user_id),
ci as (select c.* from public.checkins c join r on r.id = c.roadmap_id),
due as (select r.id from r where r.started_at <= now() - interval '21 days'),
fb as (select f.* from public.feedback f join u on u.id = f.user_id),
rows_(ord, section, metric, value) as (
  select 10, '1 People', 'Accounts created (beta target: 50+)', count(*)::text from u
  union all select 11, '1 People', 'New accounts, last 7 days', count(*)::text from u where created_at > now() - interval '7 days'
  union all select 12, '1 People', 'Email not confirmed yet', count(*)::text from u where email_confirmed_at is null
  union all select 13, '1 People', 'Finished sign-up (have a profile)', count(*)::text from p
  union all select 14, '1 People', 'Active in the last 7 days (approx.)', count(*)::text from p join seen s on s.user_id = p.user_id where s.at > now() - interval '7 days'
  union all select 20, '2 Country', country, count(*)::text from p group by country
  union all select 30, '3 Age group', age_band, count(*)::text from p group by age_band
  union all select 40, '4 Sign-up source', coalesce(signup_source, '(no source tag)'), count(*)::text from p group by signup_source
  union all select 50, '5 Roadmaps', 'People with a roadmap', count(distinct user_id)::text from r
  union all select 51, '5 Roadmaps', 'Roadmaps started', count(*)::text from r
  union all select 52, '5 Roadmaps', 'People who started by 18 Dec (can reach day 21 by 8 Jan)', count(distinct user_id)::text from r
       where (started_at at time zone 'Asia/Kolkata')::date <= date '2026-12-18'
  union all select 55, '5 Roadmaps', 'Niche: ' || niche_id, count(*)::text from r group by niche_id
  union all select 60, '6 Phase 1 now', 'Roadmaps with no steps done', count(*)::text from prog where share = 0
  union all select 61, '6 Phase 1 now', 'Roadmaps with some, under 60%', count(*)::text from prog where share > 0 and share < 0.6
  union all select 62, '6 Phase 1 now', 'Roadmaps at 60% or more', count(*)::text from prog where share >= 0.6
  union all select 70, '7 Day-21 check-in', 'Roadmaps that reached day 21', count(*)::text from due
  union all select 71, '7 Day-21 check-in', 'Check-ins sent', count(*)::text from ci
  union all select 72, '7 Day-21 check-in', 'Due but not sent (emails: app.due_checkins)', count(*)::text from due where id not in (select roadmap_id from ci)
  union all select 73, '7 Day-21 check-in', 'Reaching day 21 in the next 7 days', count(*)::text from r
       where started_at > now() - interval '21 days' and started_at <= now() - interval '14 days'
  union all select 80, '8 Feedback', 'Notes: ' || kind, count(*)::text from fb group by kind
  union all select 81, '8 Feedback', 'All notes, last 7 days (read: app.feedback_inbox)', count(*)::text from fb where created_at > now() - interval '7 days'
  union all select 90, '9 Health', 'Profiles missing a test-group assignment (should be 0)', count(*)::text from p
       where not exists (select 1 from app.assignments a where a.user_id = p.user_id)
  union all select 91, '9 Health', 'Labels overdue (should be 0)', count(*)::text from r
       where started_at <= now() - interval '30 days' and not exists (select 1 from public.labels l where l.roadmap_id = r.id)
  union all select 92, '9 Health', 'Fit scores recorded, last 7 days', count(*)::text from public.scores s join u on u.id = s.user_id
       where s.kind = 'fit' and s.created_at > now() - interval '7 days'
  union all select 93, '9 Health', 'Database size in MB (free plan limit: 500)', round(pg_database_size(current_database()) / 1048576.0, 1)::text
)
select section, metric, value from rows_ order by ord, metric;
