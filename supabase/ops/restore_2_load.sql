-- Restore, step 2 of 2. All or nothing: if any check fails, nothing is loaded.
do $restore$
declare t text; want bigint; got bigint; seq text;
begin
  if exists (select 1 from auth.users) or exists (select 1 from public.profiles) then
    raise exception 'STOP: this project already has users. Restore only into a new, empty project.';
  end if;
  foreach t in array array['auth.users', 'app.assignments', 'public.profiles', 'public.answers', 'public.scores', 'public.roadmaps', 'public.step_events', 'public.checkins', 'public.pivots', 'public.labels', 'public.user_state', 'public.shares', 'public.feedback', '_info'] loop
    if not exists (select 1 from public.restore_in where table_name = t) then
      raise exception 'STOP: the backup has no row for %', t;
    end if;
  end loop;
  if exists (select 1 from public.restore_in where md5(data) <> checksum) then
    raise exception 'STOP: the backup file was changed or cut off (checksum mismatch)';
  end if;

  -- Accounts, without passwords (each person sets a new one with "Forgot password").
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, created_at, updated_at, email_confirmed_at,
      last_sign_in_at, raw_app_meta_data, raw_user_meta_data, confirmation_token, recovery_token, email_change_token_new, email_change)
    select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated', x.email, '', x.created_at, x.updated_at,
      x.email_confirmed_at, x.last_sign_in_at, x.raw_app_meta_data, x.raw_user_meta_data, '', '', '', ''
    from jsonb_to_recordset((select data::jsonb from public.restore_in where table_name = 'auth.users'))
      as x(id uuid, email text, created_at timestamptz, updated_at timestamptz, email_confirmed_at timestamptz,
           last_sign_in_at timestamptz, raw_app_meta_data jsonb, raw_user_meta_data jsonb);
  insert into auth.identities (provider_id, user_id, identity_data, provider, created_at, updated_at, last_sign_in_at)
    select u.id::text, u.id, jsonb_build_object('sub', u.id::text, 'email', u.email, 'email_verified', u.email_confirmed_at is not null),
      'email', u.created_at, u.updated_at, u.last_sign_in_at from auth.users u;

  -- App data. Order matters.
  alter table public.user_state disable trigger user_state_guard;   -- keep the original "last saved" times
  insert into app.assignments overriding system value
    select * from jsonb_populate_recordset(null::app.assignments, (select data::jsonb from public.restore_in where table_name = 'app.assignments'));
  insert into public.profiles overriding system value
    select * from jsonb_populate_recordset(null::public.profiles, (select data::jsonb from public.restore_in where table_name = 'public.profiles'));
  insert into public.answers overriding system value
    select * from jsonb_populate_recordset(null::public.answers, (select data::jsonb from public.restore_in where table_name = 'public.answers'));
  insert into public.scores overriding system value
    select * from jsonb_populate_recordset(null::public.scores, (select data::jsonb from public.restore_in where table_name = 'public.scores'));
  insert into public.roadmaps overriding system value
    select * from jsonb_populate_recordset(null::public.roadmaps, (select data::jsonb from public.restore_in where table_name = 'public.roadmaps'));
  insert into public.step_events overriding system value
    select * from jsonb_populate_recordset(null::public.step_events, (select data::jsonb from public.restore_in where table_name = 'public.step_events'));
  insert into public.checkins overriding system value
    select * from jsonb_populate_recordset(null::public.checkins, (select data::jsonb from public.restore_in where table_name = 'public.checkins'));
  insert into public.pivots overriding system value
    select * from jsonb_populate_recordset(null::public.pivots, (select data::jsonb from public.restore_in where table_name = 'public.pivots'));
  insert into public.labels overriding system value
    select * from jsonb_populate_recordset(null::public.labels, (select data::jsonb from public.restore_in where table_name = 'public.labels'));
  insert into public.user_state overriding system value
    select * from jsonb_populate_recordset(null::public.user_state, (select data::jsonb from public.restore_in where table_name = 'public.user_state'));
  insert into public.shares overriding system value
    select * from jsonb_populate_recordset(null::public.shares, (select data::jsonb from public.restore_in where table_name = 'public.shares'));
  insert into public.feedback overriding system value
    select * from jsonb_populate_recordset(null::public.feedback, (select data::jsonb from public.restore_in where table_name = 'public.feedback'));

  alter table public.user_state enable trigger user_state_guard;

  -- Every table must now hold exactly the number of rows in the backup.
  foreach t in array array['auth.users', 'app.assignments', 'public.profiles', 'public.answers', 'public.scores', 'public.roadmaps', 'public.step_events', 'public.checkins', 'public.pivots', 'public.labels', 'public.user_state', 'public.shares', 'public.feedback'] loop
    select row_count into want from public.restore_in where table_name = t;
    execute 'select count(*) from ' || t into got;
    if got <> want then raise exception 'STOP: % has % rows, the backup has %', t, got, want; end if;
  end loop;

  -- Make new ids continue after the restored ones.
  foreach t in array array['public.answers', 'public.scores', 'public.step_events', 'public.checkins', 'public.pivots', 'public.feedback'] loop
    seq := pg_get_serial_sequence(t, 'id');
    execute format('select setval(%L, coalesce((select max(id) from %s), 0) + 1, false)', seq, t);
  end loop;

  drop table public.restore_in;
  raise notice 'Restore finished.';
end $restore$;
