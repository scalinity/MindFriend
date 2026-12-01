-- Coping kit progress and rewards are written only by track_coping_kit.
--
-- kit_progress and user_coping_kits were writable by any signed-in client (GRANT ALL plus owner
-- policies), so a client could write a finished-looking progress row, or inflate counters, and the
-- function would treat it as evidence. Now:
--   * kit_progress is read-only for clients; every row the function writes is marked server_written.
--     Rows that exist today were client-writable and stay server_written = false: a valid one can still be
--     resumed and completed (so nobody loses work), but completing it never pays XP, and nothing ever
--     promotes it. Only a run the function itself started can earn a reward.
--   * user_coping_kits keeps SELECT and the owner's pin upsert (pinned, pin_order); the counters
--     (total_uses, completed_count, last_used_at) are server-written display values, never reward evidence.
--     Counters written before this change are not reset.
--   * kit_feedback keeps SELECT, delete and the user's own helpful/comment; xp_granted is server-written.
--
-- Each start creates a run with a fresh progress id. step_complete, complete and cancel may name that run;
-- a named run is the only one they act on. Completing a run stores a receipt in the same transaction, so
-- a retry of the same run returns the same outcome even after another run has started, and nothing is
-- awarded twice. Calls that name no run keep acting on the live progress, as before, except that a step no
-- longer starts a run implicitly. Kits without usable steps cannot be started, stepped or completed.
ALTER TABLE public.kit_progress ADD COLUMN IF NOT EXISTS server_written boolean NOT NULL DEFAULT false;

REVOKE ALL ON public.kit_progress FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.kit_progress TO authenticated;

REVOKE ALL ON public.user_coping_kits FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.user_coping_kits TO authenticated;
GRANT INSERT (user_id, kit_id, pinned, pin_order) ON public.user_coping_kits TO authenticated;
GRANT UPDATE (pinned, pin_order) ON public.user_coping_kits TO authenticated;

CREATE FUNCTION public.set_coping_kit_pin(p_kit_id uuid, p_pinned boolean)
RETURNS void LANGUAGE sql SECURITY INVOKER SET search_path = '' AS $$
  INSERT INTO public.user_coping_kits(user_id, kit_id, pinned)
  VALUES (auth.uid(), p_kit_id, p_pinned)
  ON CONFLICT (user_id, kit_id) DO UPDATE SET pinned = EXCLUDED.pinned;
$$;
REVOKE ALL ON FUNCTION public.set_coping_kit_pin(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_coping_kit_pin(uuid, boolean) TO authenticated;

REVOKE ALL ON public.kit_feedback FROM PUBLIC, anon, authenticated;
GRANT SELECT, DELETE ON public.kit_feedback TO authenticated;
GRANT INSERT (user_id, kit_id, helpful, comment) ON public.kit_feedback TO authenticated;
GRANT UPDATE (helpful, comment) ON public.kit_feedback TO authenticated;

CREATE TABLE public.kit_completion_receipts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kit_id uuid NOT NULL REFERENCES public.coping_kits(id) ON DELETE CASCADE,
  progress_id uuid NOT NULL,
  outcome jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, kit_id, progress_id)
);
ALTER TABLE public.kit_completion_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.kit_completion_receipts FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.kit_completion_receipts TO service_role;

CREATE FUNCTION public.track_coping_kit(
  p_user_id uuid, p_kit_id uuid, p_action text, p_step_index integer DEFAULT NULL,
  p_step_result jsonb DEFAULT NULL, p_helpful boolean DEFAULT NULL, p_comment text DEFAULT NULL,
  p_progress_id uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  c_xp CONSTANT integer := 10;
  v_kit record;
  v_progress record;
  v_receipt record;
  v_total integer;
  v_expires timestamptz := now() + interval '24 hours';
  v_exists boolean;
  v_live boolean;
  v_new_index integer;
  v_xp integer := 0;
  v_old_level integer;
  v_award record;
  v_level_up jsonb;
  v_outcome jsonb;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL OR p_kit_id IS NULL THEN
    RAISE EXCEPTION 'Missing kit owner' USING ERRCODE = '22023';
  END IF;
  IF p_action NOT IN ('start', 'step_complete', 'complete', 'cancel') THEN
    RETURN jsonb_build_object('error', 'Invalid action', 'code', 'INVALID_ACTION', 'http', 400);
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('coping-kit:' || p_user_id::text || ':' || p_kit_id::text, 0));

  SELECT id, steps, is_premium INTO v_kit FROM public.coping_kits WHERE id = p_kit_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Kit not found', 'code', 'NOT_FOUND', 'http', 404);
  END IF;
  v_total := CASE WHEN jsonb_typeof(v_kit.steps) = 'array' THEN jsonb_array_length(v_kit.steps) ELSE 0 END;

  SELECT * INTO v_progress FROM public.kit_progress WHERE user_id = p_user_id AND kit_id = p_kit_id FOR UPDATE;
  v_exists := FOUND;
  v_live := v_exists AND v_progress.expires_at > now();

  IF p_progress_id IS NOT NULL AND p_action <> 'start' THEN
    SELECT * INTO v_receipt FROM public.kit_completion_receipts
      WHERE user_id = p_user_id AND kit_id = p_kit_id AND progress_id = p_progress_id;
  END IF;

  IF p_action = 'cancel' THEN
    IF p_progress_id IS NULL OR (v_exists AND v_progress.id = p_progress_id) THEN
      DELETE FROM public.kit_progress WHERE user_id = p_user_id AND kit_id = p_kit_id;
    ELSIF v_receipt.id IS NOT NULL THEN
      RETURN jsonb_build_object('error', 'Run already completed', 'code', 'RUN_COMPLETED', 'http', 409);
    ELSIF v_exists THEN
      RETURN jsonb_build_object('error', 'Progress belongs to another run', 'code', 'PROGRESS_MISMATCH', 'http', 409);
    END IF;
    RETURN jsonb_build_object('success', true, 'message', 'Kit cancelled');
  END IF;

  -- A named run that is not the live one: replay its stored completion, otherwise refuse.
  IF p_progress_id IS NOT NULL AND p_action <> 'start' AND NOT (v_live AND v_progress.id = p_progress_id) THEN
    IF v_receipt.id IS NOT NULL THEN
      IF p_action = 'complete' THEN
        RETURN jsonb_build_object('success', true, 'progress_id', p_progress_id, 'complete', v_receipt.outcome);
      END IF;
      IF p_step_index IS NULL OR p_step_index < 0 OR p_step_index >= v_total THEN
        RETURN jsonb_build_object('error', 'Invalid step_index', 'code', 'INVALID_STEP', 'http', 400);
      END IF;
      RETURN jsonb_build_object('success', true, 'progress_id', p_progress_id,
        'active_progress', jsonb_build_object('current_step_index', v_total, 'total_steps', v_total, 'expires_at', v_receipt.created_at),
        'step', jsonb_build_object('success', true, 'next_step_index', v_total, 'is_complete', true));
    END IF;
    IF v_exists AND v_progress.id = p_progress_id THEN
      RETURN jsonb_build_object('error', 'Progress expired', 'code', 'NO_ACTIVE_PROGRESS', 'http', 409);
    END IF;
    RETURN jsonb_build_object('error', 'Progress belongs to another run', 'code', 'PROGRESS_MISMATCH', 'http', 409);
  END IF;

  IF v_total = 0 OR EXISTS (SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_kit.steps) = 'array' THEN v_kit.steps ELSE '[]'::jsonb END) e WHERE jsonb_typeof(e) <> 'object') THEN
    RETURN jsonb_build_object('error', 'Kit has no usable steps', 'code', 'KIT_STEPS_INVALID', 'http', 422);
  END IF;

  IF v_kit.is_premium AND NOT public.has_current_premium_access(p_user_id) THEN
    RETURN jsonb_build_object('error', 'Premium kit - upgrade required', 'code', 'PREMIUM_REQUIRED', 'http', 403);
  END IF;

  IF p_action = 'start' THEN
    -- Resume the live run; a retried start never discards recorded steps. A client-written row that
    -- recorded nothing, or whose position is impossible, has nothing to preserve and is replaced.
    IF v_live AND v_progress.current_step_index BETWEEN 0 AND v_total AND (
        v_progress.server_written OR v_progress.current_step_index > 0
        OR jsonb_array_length(CASE WHEN jsonb_typeof(v_progress.step_results) = 'array' THEN v_progress.step_results ELSE '[]'::jsonb END) > 0) THEN
      UPDATE public.kit_progress SET expires_at = v_expires WHERE id = v_progress.id;
      RETURN jsonb_build_object('success', true, 'progress_id', v_progress.id, 'active_progress',
        jsonb_build_object('current_step_index', v_progress.current_step_index, 'total_steps', v_total, 'expires_at', v_expires));
    END IF;
    DELETE FROM public.kit_progress WHERE user_id = p_user_id AND kit_id = p_kit_id;
    INSERT INTO public.kit_progress(user_id, kit_id, current_step_index, step_results, started_at, expires_at, server_written)
      VALUES (p_user_id, p_kit_id, 0, '[]'::jsonb, now(), v_expires, true)
      RETURNING * INTO v_progress;
    INSERT INTO public.user_coping_kits(user_id, kit_id, total_uses, last_used_at)
      VALUES (p_user_id, p_kit_id, 1, now())
      ON CONFLICT (user_id, kit_id) DO UPDATE SET total_uses = public.user_coping_kits.total_uses + 1,
        last_used_at = now(), updated_at = now();
    RETURN jsonb_build_object('success', true, 'progress_id', v_progress.id, 'active_progress',
      jsonb_build_object('current_step_index', 0, 'total_steps', v_total, 'expires_at', v_expires));
  END IF;

  IF p_action = 'step_complete' THEN
    IF p_step_index IS NULL OR p_step_index < 0 OR p_step_index >= v_total THEN
      RETURN jsonb_build_object('error', 'Invalid step_index', 'code', 'INVALID_STEP', 'http', 400);
    END IF;
    IF p_step_result IS NOT NULL AND (jsonb_typeof(p_step_result) <> 'object' OR pg_column_size(p_step_result) > 16384) THEN
      RETURN jsonb_build_object('error', 'Invalid step_result', 'code', 'INVALID_STEP_RESULT', 'http', 400);
    END IF;
    -- A step never starts a run: a stale or retried step after cancel, expiry or completion is refused.
    IF NOT v_live THEN
      RETURN jsonb_build_object('error', 'No active progress found', 'code', 'NO_ACTIVE_PROGRESS', 'http', 409);
    END IF;
    IF v_progress.current_step_index < 0 OR v_progress.current_step_index > v_total THEN
      RETURN jsonb_build_object('error', 'Progress is not valid', 'code', 'PROGRESS_INVALID', 'http', 409);
    END IF;
    IF p_step_index > v_progress.current_step_index THEN
      RETURN jsonb_build_object('error', 'Step out of order', 'code', 'STEP_OUT_OF_ORDER', 'http', 409);
    END IF;
    IF p_step_index < v_progress.current_step_index THEN
      -- Retry of a step that is already recorded: report the stored position, change nothing.
      v_new_index := v_progress.current_step_index;
    ELSE
      v_new_index := p_step_index + 1;
      UPDATE public.kit_progress SET current_step_index = v_new_index, expires_at = v_expires,
        step_results = coalesce(CASE WHEN jsonb_typeof(step_results) = 'array' THEN step_results END, '[]'::jsonb)
          || jsonb_build_array(coalesce(p_step_result, '{}'::jsonb))
        WHERE id = v_progress.id;
    END IF;
    RETURN jsonb_build_object('success', true, 'progress_id', v_progress.id,
      'active_progress', jsonb_build_object('current_step_index', v_new_index, 'total_steps', v_total, 'expires_at', v_expires),
      'step', jsonb_build_object('success', true, 'next_step_index', v_new_index, 'is_complete', v_new_index >= v_total));
  END IF;

  -- complete
  IF NOT v_live THEN
    RETURN jsonb_build_object('error', 'No active progress found', 'code', 'NO_ACTIVE_PROGRESS', 'http', 400);
  END IF;
  IF v_progress.current_step_index <> v_total THEN
    RETURN jsonb_build_object('error', 'Kit steps are not finished', 'code',
      CASE WHEN v_progress.current_step_index > v_total OR v_progress.current_step_index < 0 THEN 'PROGRESS_INVALID' ELSE 'INCOMPLETE_PROGRESS' END, 'http', 409);
  END IF;
  IF p_comment IS NOT NULL AND char_length(p_comment) > 2000 THEN
    RETURN jsonb_build_object('error', 'Comment too long', 'code', 'INVALID_FEEDBACK', 'http', 400);
  END IF;

  -- Only a run this function started is reward evidence; a legacy client-written row completes unpaid.
  IF v_progress.server_written THEN
    SELECT level INTO v_old_level FROM public.user_stats WHERE user_id = p_user_id;
    IF FOUND THEN
      SELECT * INTO v_award FROM public.award_xp(p_user_id, c_xp, 'coping_kit', NULL);
      v_xp := c_xp;
      IF coalesce(v_award.level_up, false) AND v_award.new_level IS NOT NULL THEN
        v_level_up := jsonb_build_object('old_level', v_old_level, 'new_level', v_award.new_level);
      END IF;
    END IF;
  END IF;

  DELETE FROM public.kit_progress WHERE id = v_progress.id;
  INSERT INTO public.user_coping_kits(user_id, kit_id, total_uses, completed_count, last_used_at)
    VALUES (p_user_id, p_kit_id, 1, 1, now())
    ON CONFLICT (user_id, kit_id) DO UPDATE SET completed_count = public.user_coping_kits.completed_count + 1,
      last_used_at = now(), updated_at = now();
  IF p_helpful IS NOT NULL THEN
    INSERT INTO public.kit_feedback(user_id, kit_id, helpful, comment, xp_granted)
      VALUES (p_user_id, p_kit_id, p_helpful, p_comment, v_xp);
  END IF;

  v_outcome := jsonb_strip_nulls(jsonb_build_object(
    'success', true, 'xp_awarded', v_xp, 'streak_incremented', false, 'level_up', v_level_up));
  INSERT INTO public.kit_completion_receipts(user_id, kit_id, progress_id, outcome)
    VALUES (p_user_id, p_kit_id, v_progress.id, v_outcome);
  RETURN jsonb_build_object('success', true, 'progress_id', v_progress.id, 'complete', v_outcome);
END $$;
REVOKE ALL ON FUNCTION public.track_coping_kit(uuid, uuid, text, integer, jsonb, boolean, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.track_coping_kit(uuid, uuid, text, integer, jsonb, boolean, text, uuid) TO service_role;
