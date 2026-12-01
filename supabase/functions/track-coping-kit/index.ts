// Edge Function: track-coping-kit
// Handles kit tracking: start, step_complete, complete, cancel.
// Every transition is one locked database call (track_coping_kit, service role only) bound to the
// authenticated caller's id; the database also recomputes paid entitlement and awards XP at most once.
// start returns a progress_id for the run; step_complete, complete and cancel may send it back and then
// act only on that run (a completed run replays the same outcome on retry).

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.118.0";
import { corsHeaders } from "../_shared/cors.ts";
import { CommonErrors } from "../_shared/errors.ts";

const ACTIONS = ["start", "step_complete", "complete", "cancel"];
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader || !authHeader.startsWith("Bearer ")) {
      return CommonErrors.unauthorized(corsHeaders);
    }
    const token = authHeader.replace("Bearer ", "");
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabase = createClient(supabaseUrl, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: authError } = await supabase.auth.getUser(token);
    if (authError || !user) {
      return CommonErrors.invalidToken(corsHeaders);
    }

    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error();
      body = parsed as Record<string, unknown>;
    } catch {
      return json({ error: "Invalid JSON body" }, 400);
    }
    const { kit_id, action, step_index, step_result, feedback, progress_id } = body as {
      kit_id?: unknown; progress_id?: unknown; action?: unknown; step_index?: unknown; step_result?: unknown;
      feedback?: { helpful?: unknown; comment?: unknown } | null;
    };

    if (!kit_id || !action) {
      return json({ error: "Missing required fields: kit_id, action" }, 400);
    }
    if (typeof kit_id !== "string" || !UUID.test(kit_id)) {
      return json({ error: "Kit not found", code: "NOT_FOUND" }, 404);
    }
    if (typeof action !== "string" || !ACTIONS.includes(action)) {
      return json({ error: "Invalid action" }, 400);
    }
    if (action === "step_complete") {
      if (step_index === undefined || step_index === null) {
        return json({ error: "step_index required for step_complete" }, 400);
      }
      if (!Number.isSafeInteger(step_index) || (step_index as number) < 0 || (step_index as number) > 10000) {
        return json({ error: "Invalid step_index", code: "INVALID_STEP" }, 400);
      }
    }
    if (progress_id != null && (typeof progress_id !== "string" || !UUID.test(progress_id))) {
      return json({ error: "Invalid progress_id", code: "INVALID_PROGRESS_ID" }, 400);
    }
    if (step_result != null && (typeof step_result !== "object" || Array.isArray(step_result))) {
      return json({ error: "Invalid step_result", code: "INVALID_STEP_RESULT" }, 400);
    }
    if (feedback != null && (typeof feedback !== "object" || typeof feedback.helpful !== "boolean" ||
        (feedback.comment != null && typeof feedback.comment !== "string"))) {
      return json({ error: "Invalid feedback", code: "INVALID_FEEDBACK" }, 400);
    }

    // The service client only ever acts for the user verified above.
    const admin = createClient(supabaseUrl, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");

    const { data, error } = await admin.rpc("track_coping_kit", {
      p_user_id: user.id,
      p_kit_id: kit_id,
      p_action: action,
      p_step_index: action === "step_complete" ? step_index : null,
      p_step_result: action === "step_complete" ? (step_result ?? null) : null,
      p_helpful: action === "complete" && feedback ? feedback.helpful : null,
      p_comment: action === "complete" && feedback ? (feedback.comment ?? null) : null,
      p_progress_id: progress_id ?? null,
    });
    if (error || data === null || typeof data !== "object") {
      console.error("track_coping_kit failed:", error?.code ?? "no result");
      return CommonErrors.internalError(corsHeaders);
    }

    const { http, ...result } = data as { http?: number; [key: string]: unknown };
    return json(result, http ?? 200);
  } catch (error) {
    console.error("Unexpected error in track-coping-kit:", error);
    return CommonErrors.internalError(corsHeaders);
  }
});
