-- Real concurrent completion of one run: the second call waits on the per-(user, kit) lock and then replays
-- the first call's receipt; XP is paid once. Commits synthetic fixtures and removes them at the end
-- (disposable *_synthetic database, supabase_admin).
DO $$ BEGIN
  IF current_database() NOT LIKE '%_synthetic' OR current_user <> 'supabase_admin' THEN
    RAISE EXCEPTION 'Requires disposable synthetic database as supabase_admin';
  END IF;
END $$;
SET statement_timeout = '30s';
CREATE TEMP TABLE kit_race_state(run uuid, xp0 integer, added_threshold boolean);
INSERT INTO kit_race_state(added_threshold) VALUES (NOT EXISTS (SELECT 1 FROM public.level_thresholds WHERE level = 1));
INSERT INTO public.level_thresholds(level,xp_required,title) VALUES (1,0,'Synthetic beginner') ON CONFLICT DO NOTHING;
INSERT INTO auth.users(id, email, raw_user_meta_data) VALUES ('17650000-0000-4000-8000-000000000001', 'race@example.invalid', '{}');
INSERT INTO public.profiles(id) VALUES ('17650000-0000-4000-8000-000000000001') ON CONFLICT(id) DO NOTHING;
INSERT INTO public.user_stats(user_id) VALUES ('17650000-0000-4000-8000-000000000001') ON CONFLICT(user_id) DO NOTHING;
INSERT INTO public.coping_kits(id, title, description, context_tag, steps, estimated_minutes)
  VALUES ('17650000-0000-4000-8000-0000000000b1', 'Race kit', 'd', 'stress', '[{"type":"breathing"}]', 3);
CREATE EXTENSION IF NOT EXISTS dblink;
SELECT dblink_connect('kit_race','dbname=' || current_database() || ' user=supabase_admin application_name=kit_race');

SET request.jwt.claims = '{"role":"service_role"}';
UPDATE kit_race_state SET run = (public.track_coping_kit('17650000-0000-4000-8000-000000000001','17650000-0000-4000-8000-0000000000b1','start')->>'progress_id')::uuid;
SELECT public.track_coping_kit('17650000-0000-4000-8000-000000000001','17650000-0000-4000-8000-0000000000b1','step_complete',0,NULL,NULL,NULL,run) FROM kit_race_state;
UPDATE kit_race_state SET xp0 = (SELECT xp_total FROM public.user_stats WHERE user_id = '17650000-0000-4000-8000-000000000001');

GRANT SELECT ON kit_race_state TO service_role;
BEGIN;
SET LOCAL ROLE service_role;
SELECT public.track_coping_kit('17650000-0000-4000-8000-000000000001','17650000-0000-4000-8000-0000000000b1','complete',NULL,NULL,NULL,NULL,run) FROM kit_race_state;
RESET ROLE;
SELECT dblink_exec('kit_race', 'SET ROLE service_role');
SELECT dblink_exec('kit_race', 'SET request.jwt.claims = ''{"role":"service_role"}''');
SELECT dblink_send_query('kit_race', format($q$
  SELECT public.track_coping_kit('17650000-0000-4000-8000-000000000001','17650000-0000-4000-8000-0000000000b1','complete',NULL,NULL,NULL,NULL,%L::uuid)::text
$q$, (SELECT run FROM kit_race_state)));
DO $$ DECLARE blocked boolean; BEGIN
  FOR n IN 1..200 LOOP
    PERFORM pg_stat_clear_snapshot();
    SELECT EXISTS(SELECT 1 FROM pg_stat_activity WHERE application_name = 'kit_race' AND wait_event_type = 'Lock') INTO blocked;
    EXIT WHEN blocked; PERFORM pg_sleep(0.01);
  END LOOP;
  IF NOT blocked THEN RAISE EXCEPTION 'concurrent completion did not wait for the run lock'; END IF;
END $$;
COMMIT;
CREATE TEMP TABLE kit_race_result(outcome text);
INSERT INTO kit_race_result SELECT * FROM dblink_get_result('kit_race') AS r(outcome text);
SELECT dblink_disconnect('kit_race');

DO $$ BEGIN
  IF (SELECT count(*) FROM kit_race_result) <> 1 OR NOT EXISTS (SELECT 1 FROM kit_race_result WHERE outcome::jsonb @> '{"success":true,"complete":{"xp_awarded":10}}') THEN
    RAISE EXCEPTION 'racing completion lost its replayed outcome: %', (SELECT string_agg(outcome, ' | ') FROM kit_race_result);
  END IF;
  IF (SELECT xp_total FROM public.user_stats WHERE user_id = '17650000-0000-4000-8000-000000000001') <> (SELECT xp0 + 10 FROM kit_race_state) THEN
    RAISE EXCEPTION 'racing completions paid more than once';
  END IF;
  IF (SELECT count(*) FROM public.kit_completion_receipts WHERE user_id = '17650000-0000-4000-8000-000000000001') <> 1
     OR (SELECT completed_count FROM public.user_coping_kits WHERE user_id = '17650000-0000-4000-8000-000000000001') <> 1 THEN
    RAISE EXCEPTION 'racing completions recorded more than once';
  END IF;
END $$;

DELETE FROM public.coping_kits WHERE id = '17650000-0000-4000-8000-0000000000b1';
DELETE FROM public.user_stats WHERE user_id = '17650000-0000-4000-8000-000000000001';
DELETE FROM public.profiles WHERE id = '17650000-0000-4000-8000-000000000001';
DELETE FROM auth.users WHERE id = '17650000-0000-4000-8000-000000000001';
DELETE FROM public.level_thresholds WHERE level = 1 AND (SELECT added_threshold FROM kit_race_state);
