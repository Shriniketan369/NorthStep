-- Restore, step 1 of 2. ONLY for a NEW, EMPTY Supabase project.
-- First run schema.sql, then migrations 002, 003, 004 and 005. Then run this.
-- Then import your backup CSV into the table public.restore_in, and run restore_2_load.sql.
create table public.restore_in (table_name text primary key, row_count bigint not null, data text not null, checksum text not null);
alter table public.restore_in enable row level security;   -- no policy: the app cannot read it
revoke all on public.restore_in from public, anon, authenticated;
