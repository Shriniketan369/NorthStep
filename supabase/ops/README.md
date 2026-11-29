# NorthStep: weekly backup and beta dashboard

All queries run in Supabase: SQL Editor, New query, paste, Run. Save each one so you can reuse it.

## Weekly backup (every Sunday, and before any database change)
1. Run all of `weekly_backup.sql`.
2. Check: 14 rows, and in the `_info` row `tables_not_in_backup` is `[]`. If it lists a table, stop: the backup needs updating.
3. Download the result as CSV. Rename it `northstep-backup-YYYY-MM-DD.csv`.
4. Move it to a private, password-protected or encrypted folder. Delete the copy in Downloads.
5. Keep the newest 4. Delete older ones.

Rules: never put the file on GitHub, in a chat or in an email. Do not open and re-save it in Excel or Sheets (long cells get cut off).

Saved: accounts (without passwords), the hidden-score group, profiles, answers, scores, roadmaps, progress, check-ins, pivots, labels, synced app data and photos, share links, feedback.
Not saved: passwords, sign-in sessions, the 15-version history of synced data, and project settings.

## Restore (only into a new, empty Supabase project)
1. Create the project. Enable the `pg_cron` extension.
2. Run, in order: `schema.sql`, then migrations 002, 003, 004, 005.
3. Run `restore_1_prepare.sql`.
4. Import the backup CSV into the table `restore_in` (Table Editor, import CSV). If the browser import fails because the file is large, import it with `psql` and `\copy`.
5. Run `restore_2_load.sql`. It loads everything or nothing, and checks file integrity and row counts.
6. Schedule the label job:
   `select cron.schedule('northstep-labels', '15 21 * * *', $$select app.compute_due_labels()$$);`
7. Redo the project settings: email sign-in rules, Site URL and redirect URL, custom SMTP, both email templates.
8. Deploy the `score` function. Put the new project URL and public key into `index.html`.
9. People who deleted their account after the backup was taken will be back. Delete them again. Keep a note of deletion requests you receive; deletions made in the app leave no record, so compare with a newer backup if you have one.
10. Tell users to use "Forgot password" once.

## Beta dashboard
Run all of `beta_dashboard.sql`. First add your and your co-founder's test emails to the `team` list at the top. A line with no matching data (for example, no feedback yet by type) may not appear.

It shows combined numbers only. Do not add scores, ratings or a hidden-vs-visible comparison before the test ends.
"Active" is approximate: it uses sign-ins, step ticks and synced changes, not page visits.

## What was tested
Rehearsed on Postgres 16 with `schema.sql`, migrations 002 to 005 and 61 made-up accounts: 23 of 23 checks passed.
Supabase's sign-in tables were imitated. Not yet tested: Supabase's CSV download and import, and signing in after a restore.
