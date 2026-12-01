-- Synthetic rollback fixture: a buddy code links both people, and the response is a set of
-- rows (PostgREST sends a set as a JSON array, which every released client decodes).
BEGIN;

INSERT INTO public.supported_languages(code,name,native_name,is_active) VALUES ('en','English','English',true) ON CONFLICT DO NOTHING;
INSERT INTO public.level_thresholds(level,xp_required,title) VALUES (1,0,'Synthetic beginner') ON CONFLICT DO NOTHING;
INSERT INTO public.skill_thresholds(level,xp_required,title) VALUES (1,0,'Synthetic beginner') ON CONFLICT DO NOTHING;
SET LOCAL statement_timeout = '20s';
INSERT INTO auth.users(id, email, raw_user_meta_data) VALUES
 ('17500000-0000-4000-8000-000000000001', 'inviter@example.invalid', '{}'),
 ('17500000-0000-4000-8000-000000000002', 'invitee@example.invalid', '{}'),
 ('17500000-0000-4000-8000-000000000003', 'streaker@example.invalid', '{}');
INSERT INTO public.profiles(id) VALUES
 ('17500000-0000-4000-8000-000000000001'), ('17500000-0000-4000-8000-000000000002'), ('17500000-0000-4000-8000-000000000003') ON CONFLICT(id) DO NOTHING;
UPDATE public.profiles SET current_streak_days = 9, longest_streak_days = 12 WHERE id = '17500000-0000-4000-8000-000000000003';

-- The 1.x flow: the app's row, and the function's second row when the email's case differed.
INSERT INTO public.buddy_relationships(id, inviter_id, invite_code, invite_method, invitee_contact, status, expires_at) VALUES
 ('17500000-0000-4000-8000-0000000000a1', '17500000-0000-4000-8000-000000000001', 'AAA111', 'email', 'Dad@Example.com', 'pending', now() + interval '30 days'),
 ('17500000-0000-4000-8000-0000000000a2', '17500000-0000-4000-8000-000000000001', 'BBB222', 'email', 'dad@example.com', 'pending', now() + interval '30 days'),
 ('17500000-0000-4000-8000-0000000000a3', '17500000-0000-4000-8000-000000000001', 'CCC333', 'link', NULL, 'pending', now() + interval '30 days');

DO $$
DECLARE accepted public.buddy_relationships; returned integer; members integer;
BEGIN
  IF NOT (SELECT proretset FROM pg_proc WHERE oid = 'public.accept_buddy_invite(text,uuid)'::regprocedure) THEN
    RAISE EXCEPTION 'accept_buddy_invite returns one composite, which PostgREST sends as an object';
  END IF;

  PERFORM set_config('request.jwt.claims', '{"sub":"17500000-0000-4000-8000-000000000002","role":"authenticated"}', true);
  PERFORM set_config('request.jwt.claim.sub', '17500000-0000-4000-8000-000000000002', true);
  SELECT count(*) INTO returned FROM public.accept_buddy_invite('aaa111', '17500000-0000-4000-8000-000000000002');
  IF returned <> 1 THEN RAISE EXCEPTION 'Expected one accepted row, got %', returned; END IF;

  SELECT * INTO accepted FROM public.buddy_relationships WHERE id = '17500000-0000-4000-8000-0000000000a1';
  IF accepted.status <> 'accepted' OR accepted.invitee_id <> '17500000-0000-4000-8000-000000000002' THEN
    RAISE EXCEPTION 'Invite was not accepted: % %', accepted.status, accepted.invitee_id;
  END IF;
  SELECT count(*) INTO members FROM public.circle_members WHERE circle_id = accepted.buddy_circle_id
    AND user_id IN ('17500000-0000-4000-8000-000000000001', '17500000-0000-4000-8000-000000000002');
  IF members <> 2 THEN RAISE EXCEPTION 'Both people should share the buddy circle, got %', members; END IF;

  IF (SELECT status FROM public.buddy_relationships WHERE id = '17500000-0000-4000-8000-0000000000a2') <> 'expired' THEN
    RAISE EXCEPTION 'The duplicate invite to the same contact should expire';
  END IF;
END $$;

-- F019: the fresh-start bonus raises a short streak to 2 and never lowers a longer one.
DO $$
BEGIN
  IF (SELECT current_streak_days FROM public.profiles WHERE id = '17500000-0000-4000-8000-000000000002') <> 2 THEN
    RAISE EXCEPTION 'A new invitee should start at a 2-day streak';
  END IF;
  PERFORM set_config('request.jwt.claims', '{"sub":"17500000-0000-4000-8000-000000000003","role":"authenticated"}', true);
  PERFORM set_config('request.jwt.claim.sub', '17500000-0000-4000-8000-000000000003', true);
  PERFORM public.accept_buddy_invite('ccc333', '17500000-0000-4000-8000-000000000003');
  IF (SELECT current_streak_days FROM public.profiles WHERE id = '17500000-0000-4000-8000-000000000003') <> 9 THEN
    RAISE EXCEPTION 'Accepting an invite must not lower an existing streak';
  END IF;
  IF (SELECT longest_streak_days FROM public.profiles WHERE id = '17500000-0000-4000-8000-000000000003') <> 12 THEN
    RAISE EXCEPTION 'Accepting an invite must keep the longest streak';
  END IF;
END $$;

-- F018: record_session_start is bound to the account owner; anon and PUBLIC cannot execute it.
DO $$
BEGIN
  IF has_function_privilege('anon', 'public.record_session_start(uuid)', 'EXECUTE')
     OR has_function_privilege('public', 'public.record_session_start(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon/PUBLIC must not execute record_session_start';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.record_session_start(uuid)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.record_session_start(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated and service_role keep record_session_start';
  END IF;
END $$;

SET LOCAL ROLE anon;
SELECT set_config('request.jwt.claims', '{"role":"anon"}', true);
DO $$
BEGIN
  BEGIN
    PERFORM * FROM public.record_session_start('17500000-0000-4000-8000-000000000002');
    RAISE EXCEPTION 'anon call should have been denied';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"17500000-0000-4000-8000-000000000001","role":"authenticated"}', true);
SELECT set_config('request.jwt.claim.sub', '17500000-0000-4000-8000-000000000001', true);
DO $$
BEGIN
  BEGIN
    PERFORM * FROM public.record_session_start('17500000-0000-4000-8000-000000000002');
    RAISE EXCEPTION 'another user call should have been denied';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF (SELECT count(*) FROM public.record_session_start('17500000-0000-4000-8000-000000000001')) <> 1 THEN
    RAISE EXCEPTION 'The owner should record their own session';
  END IF;
END $$;
RESET ROLE;

SET LOCAL ROLE service_role;
SELECT set_config('request.jwt.claims', '{"role":"service_role"}', true);
DO $$
BEGIN
  IF (SELECT count(*) FROM public.record_session_start('17500000-0000-4000-8000-000000000002')) <> 1 THEN
    RAISE EXCEPTION 'service_role should be able to record a session';
  END IF;
END $$;
RESET ROLE;

DO $$
BEGIN
  IF (SELECT session_count FROM public.profiles WHERE id = '17500000-0000-4000-8000-000000000002') <> 1
     OR (SELECT session_count FROM public.profiles WHERE id = '17500000-0000-4000-8000-000000000001') <> 1 THEN
    RAISE EXCEPTION 'Only the permitted calls should have recorded a session';
  END IF;
END $$;

ROLLBACK;
