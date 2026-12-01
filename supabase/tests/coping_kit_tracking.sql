-- Synthetic rollback fixture: track_coping_kit runs. Progress and counters are server-written (clients keep
-- SELECT, the owner's pin upsert and their own feedback text), a run has a stable progress id, a retried or
-- repeated call changes nothing twice, completion needs every step and pays XP once with a receipt per run,
-- legacy client-written progress completes without XP, paid kits need current entitlement, kits without
-- usable steps are refused, and only the service role can call the function.
BEGIN;

INSERT INTO public.supported_languages(code,name,native_name,is_active) VALUES ('en','English','English',true) ON CONFLICT DO NOTHING;
INSERT INTO public.level_thresholds(level,xp_required,title) VALUES (1,0,'Synthetic beginner') ON CONFLICT DO NOTHING;
INSERT INTO public.skill_thresholds(level,xp_required,title) VALUES (1,0,'Synthetic beginner') ON CONFLICT DO NOTHING;
SET LOCAL statement_timeout = '20s';
INSERT INTO auth.users(id, email, raw_user_meta_data) VALUES
 ('17630000-0000-4000-8000-000000000001', 'free@example.invalid', '{}'),
 ('17630000-0000-4000-8000-000000000002', 'paid@example.invalid', '{}'),
 ('17630000-0000-4000-8000-000000000003', 'other@example.invalid', '{}');
INSERT INTO public.profiles(id) VALUES
 ('17630000-0000-4000-8000-000000000001'), ('17630000-0000-4000-8000-000000000002'),
 ('17630000-0000-4000-8000-000000000003') ON CONFLICT(id) DO NOTHING;
INSERT INTO public.user_stats(user_id) VALUES
 ('17630000-0000-4000-8000-000000000001'), ('17630000-0000-4000-8000-000000000002'),
 ('17630000-0000-4000-8000-000000000003') ON CONFLICT(user_id) DO NOTHING;
INSERT INTO public.subscriptions(user_id, product_id, original_transaction_id, status, expires_at)
 VALUES ('17630000-0000-4000-8000-000000000002','synthetic_personal','synthetic_kit_purchase','active',now()+interval '1 day');
INSERT INTO public.coping_kits(id, title, description, context_tag, steps, estimated_minutes, is_premium) VALUES
 ('17630000-0000-4000-8000-0000000000b1', 'Free kit', 'd', 'stress', '[{"type":"breathing"},{"type":"grounding"}]', 3, false),
 ('17630000-0000-4000-8000-0000000000b2', 'Paid kit', 'd', 'sleep', '[{"type":"breathing"}]', 3, true),
 ('17630000-0000-4000-8000-0000000000b3', 'Empty kit', 'd', 'focus', '[]', 3, false),
 ('17630000-0000-4000-8000-0000000000b4', 'Malformed kit', 'd', 'focus', '["text", 3]', 3, false),
 ('17630000-0000-4000-8000-0000000000b5', 'Second free kit', 'd', 'stress', '[{"type":"breathing"}]', 3, false);
-- Progress that existed before this change was client-written.
INSERT INTO public.kit_progress(user_id, kit_id, current_step_index, step_results) VALUES
 ('17630000-0000-4000-8000-000000000003', '17630000-0000-4000-8000-0000000000b1', 2, '[{},{}]'),
 ('17630000-0000-4000-8000-000000000003', '17630000-0000-4000-8000-0000000000b5', 9, '[]');

CREATE FUNCTION pg_temp.act_as(person text, r text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', person, 'role', r)::text, true);
  PERFORM set_config('request.jwt.claim.sub', COALESCE(person, ''), true);
END $$;
CREATE FUNCTION pg_temp.track(who text, kit text, act text, idx integer DEFAULT NULL,
  result jsonb DEFAULT NULL, helpful boolean DEFAULT NULL, run uuid DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.track_coping_kit(who::uuid, kit::uuid, act, idx, result, helpful, NULL, run)
$$;
CREATE FUNCTION pg_temp.expect(label text, actual jsonb, wanted jsonb) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF NOT actual @> wanted THEN RAISE EXCEPTION '%: got % wanted %', label, actual, wanted; END IF;
END $$;
CREATE FUNCTION pg_temp.denied(statement text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  BEGIN EXECUTE statement; EXCEPTION WHEN insufficient_privilege THEN RETURN; END;
  RAISE EXCEPTION 'Expected a privilege error as %: %', current_user, statement;
END $$;

-- Signed-in clients: no direct writes to progress, counters or the granted XP; pins and feedback text work.
SELECT pg_temp.act_as('17630000-0000-4000-8000-000000000001', 'authenticated');
SET LOCAL ROLE authenticated;
DO $$ BEGIN
  PERFORM pg_temp.denied($q$SELECT public.track_coping_kit('17630000-0000-4000-8000-000000000001','17630000-0000-4000-8000-0000000000b1','start')$q$);
  PERFORM pg_temp.denied($q$INSERT INTO public.kit_progress(user_id,kit_id,current_step_index) VALUES ('17630000-0000-4000-8000-000000000001','17630000-0000-4000-8000-0000000000b1',2)$q$);
  PERFORM pg_temp.denied($q$UPDATE public.kit_progress SET current_step_index = 2$q$);
  PERFORM pg_temp.denied($q$DELETE FROM public.kit_progress$q$);
  PERFORM pg_temp.denied($q$SELECT * FROM public.kit_completion_receipts$q$);
  PERFORM pg_temp.denied($q$INSERT INTO public.user_coping_kits(user_id,kit_id,completed_count) VALUES ('17630000-0000-4000-8000-000000000001','17630000-0000-4000-8000-0000000000b1',50)$q$);
  PERFORM pg_temp.denied($q$INSERT INTO public.kit_feedback(user_id,kit_id,helpful,xp_granted) VALUES ('17630000-0000-4000-8000-000000000001','17630000-0000-4000-8000-0000000000b1',true,500)$q$);
  -- Owner pin upsert, twice (insert then conflict update), and own feedback.
  PERFORM public.set_coping_kit_pin('17630000-0000-4000-8000-0000000000b1', true);
  IF NOT (SELECT pinned FROM public.user_coping_kits WHERE kit_id = '17630000-0000-4000-8000-0000000000b1') THEN RAISE EXCEPTION 'pin insert lost'; END IF;
  PERFORM public.set_coping_kit_pin('17630000-0000-4000-8000-0000000000b1', false);
  IF (SELECT pinned FROM public.user_coping_kits WHERE kit_id = '17630000-0000-4000-8000-0000000000b1') THEN RAISE EXCEPTION 'pin update lost'; END IF;
  PERFORM pg_temp.denied($q$UPDATE public.user_coping_kits SET total_uses = 99$q$);
  PERFORM pg_temp.denied($q$UPDATE public.user_coping_kits SET completed_count = 99$q$);
  INSERT INTO public.kit_feedback(user_id,kit_id,helpful,comment) VALUES ('17630000-0000-4000-8000-000000000001','17630000-0000-4000-8000-0000000000b1',true,'fine');
  UPDATE public.kit_feedback SET comment = 'better';
  IF (SELECT count(*) FROM public.kit_progress) <> 0 THEN RAISE EXCEPTION 'read another user progress'; END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE anon;
DO $$ BEGIN
  PERFORM pg_temp.denied($q$SELECT public.track_coping_kit('17630000-0000-4000-8000-000000000001','17630000-0000-4000-8000-0000000000b1','start')$q$);
  PERFORM pg_temp.denied($q$SELECT * FROM public.kit_progress$q$);
END $$;
RESET ROLE;
-- The pin (and feedback) rows do not count as completions or uses.
DO $$ BEGIN
  IF (SELECT total_uses + completed_count FROM public.user_coping_kits WHERE user_id = '17630000-0000-4000-8000-000000000001') <> 0 THEN
    RAISE EXCEPTION 'client pin created counters'; END IF;
  IF (SELECT xp_granted FROM public.kit_feedback WHERE user_id = '17630000-0000-4000-8000-000000000001') <> 0 THEN
    RAISE EXCEPTION 'client feedback granted xp'; END IF;
END $$;

SELECT pg_temp.act_as(NULL, 'service_role');
SET LOCAL ROLE service_role;
DO $$
DECLARE
  u1 constant text := '17630000-0000-4000-8000-000000000001';
  u2 constant text := '17630000-0000-4000-8000-000000000002';
  u3 constant text := '17630000-0000-4000-8000-000000000003';
  free constant text := '17630000-0000-4000-8000-0000000000b1';
  paid constant text := '17630000-0000-4000-8000-0000000000b2';
  empty constant text := '17630000-0000-4000-8000-0000000000b3';
  bad constant text := '17630000-0000-4000-8000-0000000000b4';
  free2 constant text := '17630000-0000-4000-8000-0000000000b5';
  r jsonb; run1 uuid; run2 uuid; run3 uuid; xp0 integer; receipt_outcome jsonb;
BEGIN
  -- Nothing recorded yet: complete and steps are refused, and a step never starts a run.
  PERFORM pg_temp.expect('complete without progress', pg_temp.track(u1, free, 'complete'), '{"code":"NO_ACTIVE_PROGRESS"}');
  PERFORM pg_temp.expect('step 0 cannot start a kit', pg_temp.track(u1, free, 'step_complete', 0), '{"code":"NO_ACTIVE_PROGRESS"}');
  PERFORM pg_temp.expect('step out of range', pg_temp.track(u1, free, 'step_complete', 5), '{"code":"INVALID_STEP"}');
  PERFORM pg_temp.expect('unknown kit', pg_temp.track(u1, gen_random_uuid()::text, 'start'), '{"code":"NOT_FOUND"}');
  PERFORM pg_temp.expect('bad action', pg_temp.track(u1, free, 'explode'), '{"code":"INVALID_ACTION"}');
  IF EXISTS (SELECT 1 FROM public.kit_progress WHERE user_id = u1::uuid) THEN RAISE EXCEPTION 'refused call created progress'; END IF;

  -- Kits without usable steps cannot run, but cancel still works.
  PERFORM pg_temp.expect('empty start', pg_temp.track(u1, empty, 'start'), '{"code":"KIT_STEPS_INVALID","http":422}');
  PERFORM pg_temp.expect('empty step', pg_temp.track(u1, empty, 'step_complete', 0), '{"code":"KIT_STEPS_INVALID"}');
  PERFORM pg_temp.expect('empty complete', pg_temp.track(u1, empty, 'complete'), '{"code":"KIT_STEPS_INVALID"}');
  PERFORM pg_temp.expect('malformed start', pg_temp.track(u1, bad, 'start'), '{"code":"KIT_STEPS_INVALID"}');
  PERFORM pg_temp.expect('empty cancel', pg_temp.track(u1, empty, 'cancel'), '{"success":true}');

  -- Start returns a run id; a retried start (lost response) resumes the same run.
  r := pg_temp.track(u1, free, 'start');
  PERFORM pg_temp.expect('start', r, '{"success":true,"active_progress":{"current_step_index":0,"total_steps":2}}');
  run1 := (r->>'progress_id')::uuid;
  IF run1 IS NULL THEN RAISE EXCEPTION 'start returned no progress_id'; END IF;
  PERFORM pg_temp.expect('start retried', pg_temp.track(u1, free, 'start'), jsonb_build_object('progress_id', run1));
  IF (SELECT total_uses FROM public.user_coping_kits WHERE user_id = u1::uuid AND kit_id = free::uuid) <> 1 THEN RAISE EXCEPTION 'resume counted a use'; END IF;

  -- A conflicting run is never acted on.
  PERFORM pg_temp.expect('wrong run step', pg_temp.track(u1, free, 'step_complete', 0, NULL, NULL, gen_random_uuid()), '{"code":"PROGRESS_MISMATCH","http":409}');
  PERFORM pg_temp.expect('wrong run complete', pg_temp.track(u1, free, 'complete', NULL, NULL, NULL, gen_random_uuid()), '{"code":"PROGRESS_MISMATCH"}');
  PERFORM pg_temp.expect('wrong run cancel', pg_temp.track(u1, free, 'cancel', NULL, NULL, NULL, gen_random_uuid()), '{"code":"PROGRESS_MISMATCH"}');
  IF (SELECT count(*) FROM public.kit_progress WHERE id = run1 AND current_step_index = 0) <> 1 THEN RAISE EXCEPTION 'conflicting run changed progress'; END IF;
  -- Another user's run id for the same kit is a conflicting run too.
  PERFORM pg_temp.expect('other users run', pg_temp.track(u2, free, 'step_complete', 0, NULL, NULL, run1), '{"code":"PROGRESS_MISMATCH"}');

  PERFORM pg_temp.expect('premature complete', pg_temp.track(u1, free, 'complete', NULL, NULL, NULL, run1), '{"code":"INCOMPLETE_PROGRESS"}');
  PERFORM pg_temp.expect('step 0', pg_temp.track(u1, free, 'step_complete', 0, '{"a":1}', NULL, run1), '{"step":{"next_step_index":1,"is_complete":false}}');
  PERFORM pg_temp.expect('step 0 retried', pg_temp.track(u1, free, 'step_complete', 0, '{"a":1}', NULL, run1), '{"step":{"next_step_index":1,"is_complete":false}}');
  PERFORM pg_temp.expect('start resumes at 1', pg_temp.track(u1, free, 'start'), '{"active_progress":{"current_step_index":1}}');
  PERFORM pg_temp.expect('skipping ahead', pg_temp.track(u1, free, 'step_complete', 2), '{"code":"INVALID_STEP"}');
  IF (SELECT jsonb_array_length(step_results) FROM public.kit_progress WHERE user_id = u1::uuid AND kit_id = free::uuid) <> 1 THEN
    RAISE EXCEPTION 'A retried step was recorded twice';
  END IF;
  PERFORM pg_temp.expect('last step', pg_temp.track(u1, free, 'step_complete', 1, NULL, NULL, run1), '{"step":{"next_step_index":2,"is_complete":true}}');
  PERFORM pg_temp.expect('last step retried', pg_temp.track(u1, free, 'step_complete', 1, NULL, NULL, run1), '{"step":{"next_step_index":2,"is_complete":true}}');

  -- Completion pays once; the same run replays the same outcome, also after another run has started.
  xp0 := (SELECT xp_total FROM public.user_stats WHERE user_id = u1::uuid);
  r := pg_temp.track(u1, free, 'complete', NULL, NULL, true, run1);
  PERFORM pg_temp.expect('complete', r, '{"success":true,"complete":{"xp_awarded":10,"streak_incremented":false}}');
  receipt_outcome := r->'complete';
  IF (SELECT count(*) FROM public.kit_completion_receipts WHERE user_id = u1::uuid AND kit_id = free::uuid AND progress_id = run1) <> 1 THEN RAISE EXCEPTION 'no receipt'; END IF;
  PERFORM pg_temp.expect('complete retried', pg_temp.track(u1, free, 'complete', NULL, NULL, true, run1), jsonb_build_object('complete', receipt_outcome));
  PERFORM pg_temp.expect('last step retried after complete', pg_temp.track(u1, free, 'step_complete', 1, NULL, NULL, run1), '{"step":{"is_complete":true}}');
  PERFORM pg_temp.expect('complete without run id', pg_temp.track(u1, free, 'complete'), '{"code":"NO_ACTIVE_PROGRESS"}');
  PERFORM pg_temp.expect('cancel of a completed run', pg_temp.track(u1, free, 'cancel', NULL, NULL, NULL, run1), '{"code":"RUN_COMPLETED"}');
  r := pg_temp.track(u1, free, 'start');
  run2 := (r->>'progress_id')::uuid;
  IF run2 IS NULL OR run2 = run1 THEN RAISE EXCEPTION 'new attempt reused the run id'; END IF;
  PERFORM pg_temp.expect('replay after a new run started', pg_temp.track(u1, free, 'complete', NULL, NULL, true, run1), jsonb_build_object('complete', receipt_outcome));
  PERFORM pg_temp.expect('old step does not touch the new run', pg_temp.track(u1, free, 'step_complete', 1, NULL, NULL, run1), '{"step":{"is_complete":true}}');
  IF (SELECT current_step_index FROM public.kit_progress WHERE id = run2) <> 0 THEN RAISE EXCEPTION 'old run changed the new run'; END IF;
  IF (SELECT xp_total FROM public.user_stats WHERE user_id = u1::uuid) <> xp0 + 10 THEN RAISE EXCEPTION 'XP not awarded exactly once'; END IF;
  IF (SELECT count(*) FROM public.kit_feedback WHERE user_id = u1::uuid AND xp_granted = 10) <> 1 THEN RAISE EXCEPTION 'Feedback not recorded once with its XP'; END IF;
  IF (SELECT completed_count FROM public.user_coping_kits WHERE user_id = u1::uuid AND kit_id = free::uuid) <> 1 THEN RAISE EXCEPTION 'completed_count wrong'; END IF;
  -- A receipt is scoped to its kit: the same run id on another kit finds nothing.
  PERFORM pg_temp.expect('receipt scope', pg_temp.track(u1, free2, 'complete', NULL, NULL, NULL, run1), '{"code":"PROGRESS_MISMATCH"}');

  -- Cancel of the named run removes it and repeats safely; the cancelled run cannot be stepped, and
  -- an expired run gets a fresh id.
  PERFORM pg_temp.expect('cancel', pg_temp.track(u1, free, 'cancel', NULL, NULL, NULL, run2), '{"success":true}');
  PERFORM pg_temp.expect('cancel again', pg_temp.track(u1, free, 'cancel', NULL, NULL, NULL, run2), '{"success":true}');
  PERFORM pg_temp.expect('stale step after cancel', pg_temp.track(u1, free, 'step_complete', 0, NULL, NULL, run2), '{"code":"PROGRESS_MISMATCH"}');
  PERFORM pg_temp.expect('legacy stale step after cancel', pg_temp.track(u1, free, 'step_complete', 0), '{"code":"NO_ACTIVE_PROGRESS"}');
  run3 := (pg_temp.track(u1, free, 'start')->>'progress_id')::uuid;
  UPDATE public.kit_progress SET expires_at = now() - interval '1 second' WHERE id = run3;
  PERFORM pg_temp.expect('expired step', pg_temp.track(u1, free, 'step_complete', 0, NULL, NULL, run3), '{"code":"NO_ACTIVE_PROGRESS"}');
  PERFORM pg_temp.expect('expired complete', pg_temp.track(u1, free, 'complete'), '{"code":"NO_ACTIVE_PROGRESS"}');
  r := pg_temp.track(u1, free, 'start');
  PERFORM pg_temp.expect('expired start resets', r, '{"active_progress":{"current_step_index":0}}');
  IF (r->>'progress_id')::uuid IN (run1, run2, run3) THEN RAISE EXCEPTION 'expired attempt reused a run id'; END IF;

  -- Legacy client-written progress: a valid row is preserved and completes, but mints no XP and no promotion.
  xp0 := (SELECT xp_total FROM public.user_stats WHERE user_id = u3::uuid);
  PERFORM pg_temp.expect('legacy resume', pg_temp.track(u3, free, 'start'), '{"active_progress":{"current_step_index":2}}');
  IF EXISTS (SELECT 1 FROM public.kit_progress WHERE user_id = u3::uuid AND kit_id = free::uuid AND server_written) THEN RAISE EXCEPTION 'legacy row promoted'; END IF;
  r := pg_temp.track(u3, free, 'complete');
  PERFORM pg_temp.expect('legacy complete', r, '{"success":true,"complete":{"xp_awarded":0}}');
  PERFORM pg_temp.expect('legacy replay', pg_temp.track(u3, free, 'complete', NULL, NULL, NULL, (r->>'progress_id')::uuid), '{"complete":{"xp_awarded":0}}');
  IF (SELECT xp_total FROM public.user_stats WHERE user_id = u3::uuid) <> xp0 THEN RAISE EXCEPTION 'legacy row minted XP'; END IF;
  -- An impossible legacy position is replaced by a fresh server-written run, which can earn XP.
  r := pg_temp.track(u3, free2, 'start');
  PERFORM pg_temp.expect('forged position replaced', r, '{"active_progress":{"current_step_index":0}}');
  IF NOT (SELECT server_written FROM public.kit_progress WHERE id = (r->>'progress_id')::uuid) THEN RAISE EXCEPTION 'fresh run not server written'; END IF;
  PERFORM pg_temp.track(u3, free2, 'step_complete', 0);
  PERFORM pg_temp.expect('fresh run pays', pg_temp.track(u3, free2, 'complete'), '{"complete":{"xp_awarded":10}}');

  -- Paid kit: free user refused (even to step), entitled user proceeds, cancel is always allowed.
  PERFORM pg_temp.expect('paid start', pg_temp.track(u1, paid, 'start'), '{"code":"PREMIUM_REQUIRED","http":403}');
  PERFORM pg_temp.expect('paid cancel', pg_temp.track(u1, paid, 'cancel'), '{"success":true}');
  run1 := (pg_temp.track(u2, paid, 'start')->>'progress_id')::uuid;
  PERFORM pg_temp.expect('entitled step', pg_temp.track(u2, paid, 'step_complete', 0, NULL, NULL, run1), '{"step":{"is_complete":true}}');
  PERFORM pg_temp.expect('entitled complete', pg_temp.track(u2, paid, 'complete', NULL, NULL, NULL, run1), '{"complete":{"xp_awarded":10}}');
  IF (SELECT count(*) FROM public.kit_feedback WHERE user_id = u2::uuid) <> 0 THEN RAISE EXCEPTION 'Feedback invented'; END IF;

  -- A user without a stats row is paid nothing rather than an invented amount.
  DELETE FROM public.user_stats WHERE user_id = u2::uuid;
  run1 := (pg_temp.track(u2, paid, 'start')->>'progress_id')::uuid;
  PERFORM pg_temp.track(u2, paid, 'step_complete', 0, NULL, NULL, run1);
  PERFORM pg_temp.expect('no stats', pg_temp.track(u2, paid, 'complete', NULL, NULL, NULL, run1), '{"complete":{"xp_awarded":0}}');
END $$;
RESET ROLE;

ROLLBACK;
