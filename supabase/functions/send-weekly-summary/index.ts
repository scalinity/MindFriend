import { createClient } from "https://esm.sh/@supabase/supabase-js@2.118.0";
import {
  getCurrentWeekStart,
  calculateScheduledTime,
} from "../_shared/email-utils.ts";
import { getMoodTrendMessage } from "../_shared/notification-utils.ts";
import { isAuthorizedCronRequest } from "../_shared/auth.ts";
import { localDate } from "../_shared/local-time.ts";
import { readPostgrestPages } from "../_shared/read-postgrest-pages.ts";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  if (!await isAuthorizedCronRequest(req.headers, Deno.env.get("CRON_SECRET") ?? "", supabaseServiceKey)) {
    return new Response(JSON.stringify({ error: "Unauthorized" }), { status: 401, headers: { "Content-Type": "application/json" } });
  }

  try {
    const supabase = createClient(supabaseUrl, supabaseServiceKey);
    const weekStart = getCurrentWeekStart();
    const nextWeek = new Date(weekStart);
    nextWeek.setDate(nextWeek.getDate() + 7);
    const weekZone = Intl.DateTimeFormat().resolvedOptions().timeZone;
    const weekStartDate = localDate(weekZone, weekStart);
    const nextWeekDate = localDate(weekZone, nextWeek);

    console.log(
      `Starting weekly summary generation for week: ${weekStartDate}`,
    );

    const preferences = await readPostgrestPages((from, to) => supabase
      .from("email_preferences")
      .select("user_id, timezone, preferred_send_hour")
      .eq("weekly_summary", true)
      .is("unsubscribed_at", null)
      .order("user_id")
      .range(from, to));

    if (preferences.length === 0) {
      return new Response(
        JSON.stringify({
          success: true,
          message: "No users with weekly_summary enabled",
          queued: 0,
        }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }

    console.log(`Found ${preferences.length} users for weekly summary`);

    const BATCH_SIZE = 100;
    let totalQueued = 0;
    let totalErrors = 0;

    for (let offset = 0; offset < preferences.length; offset += BATCH_SIZE) {
      const batchPreferences = preferences.slice(offset, offset + BATCH_SIZE);
      const batchUserIds = batchPreferences.map((preference) => preference.user_id);

      // Fetch batch data
      const [
        batchQuests,
        batchMoods,
        batchExercises,
        { data: batchProfiles, error: profilesError },
      ] = await Promise.all([
        readPostgrestPages((from, to) => supabase
          .from("quests")
          .select("user_id, status, quest_templates(title)")
          .in("user_id", batchUserIds)
          .gte("created_at", weekStart.toISOString())
          .lt("created_at", nextWeek.toISOString())
          .order("id")
          .range(from, to)),
        readPostgrestPages((from, to) => supabase
          .from("moods")
          .select("user_id, local_date, mood_score")
          .in("user_id", batchUserIds)
          .gte("local_date", weekStartDate)
          .lt("local_date", nextWeekDate)
          .order("local_date")
          .order("id")
          .range(from, to)),
        readPostgrestPages((from, to) => supabase
          .from("exercise_sessions")
          .select("user_id, completed_at")
          .in("user_id", batchUserIds)
          .gte("completed_at", weekStart.toISOString())
          .lt("completed_at", nextWeek.toISOString())
          .order("id")
          .range(from, to)),
        supabase
          .from("profiles")
          .select("id, display_name, current_streak_days")
          .in("id", batchUserIds),
      ]);
      if (profilesError) throw profilesError;

      // Build Maps for O(1) lookup (fixes O(n²) performance bug)
      const userQuestsMap = new Map<string, any[]>();
      (batchQuests || []).forEach((q: any) => {
        if (!userQuestsMap.has(q.user_id)) userQuestsMap.set(q.user_id, []);
        userQuestsMap.get(q.user_id)!.push(q);
      });

      const userMoodsMap = new Map<string, any[]>();
      (batchMoods || []).forEach((m: any) => {
        if (!userMoodsMap.has(m.user_id)) userMoodsMap.set(m.user_id, []);
        userMoodsMap.get(m.user_id)!.push(m);
      });

      const userExercisesMap = new Map<string, any[]>();
      (batchExercises || []).forEach((e: any) => {
        if (!userExercisesMap.has(e.user_id)) userExercisesMap.set(e.user_id, []);
        userExercisesMap.get(e.user_id)!.push(e);
      });

      const profilesByUser = new Map((batchProfiles || []).map((profile) => [profile.id, profile]));

      // Process batch
      const queueEntries: any[] = [];
      for (const pref of batchPreferences) {
        const profile = profilesByUser.get(pref.user_id);
        if (!profile) continue;

        // Get data from Maps (O(1) lookup)
        const questsForUser = userQuestsMap.get(pref.user_id) || [];
        const moodsForUser = userMoodsMap.get(pref.user_id) || [];
        const exercisesForUser = userExercisesMap.get(pref.user_id) || [];

        // Aggregate quest data
        const questStats: {
          [key: string]: { completed: number; total: number };
        } = {};
        questsForUser.forEach((q: any) => {
          const title = q.quest_templates?.title?.trim() || "Quest";
          if (!questStats[title]) {
            questStats[title] = { completed: 0, total: 0 };
          }
          questStats[title].total++;
          if (q.status === "completed") {
            questStats[title].completed++;
          }
        });

        const questArray = Object.entries(questStats).map(([name, stats]) => ({
          name,
          completed: stats.completed,
          total: stats.total,
        }));

        // Format mood data
        const moodData = (moodsForUser || []).map((m: any) => ({
          date: m.local_date,
          mood: `${m.mood_score}/10`,
          intensity: m.mood_score,
        }));

        const totalStreakDays = profile.current_streak_days ?? 0;
        const exercisesCompleted = exercisesForUser.length;

        // Calculate scheduled send time
        const scheduledFor = calculateScheduledTime(
          pref.timezone,
          pref.preferred_send_hour,
        );

        queueEntries.push({
          user_id: pref.user_id,
          email_type: "weekly_summary",
          payload: {
            userName: profile.display_name?.trim() || "there",
            weekStartDate,
            quests: questArray,
            moods: moodData,
            totalStreakDays,
            exercisesCompleted,
          },
          status: "pending",
          scheduled_for: scheduledFor.toISOString(),
          retry_count: 0,
          created_at: new Date().toISOString(),
        });

        // Send weekly summary push notification
        const completedQuests = questsForUser.filter((q: any) => q.status === "completed").length;
        // Calculate simple mood trend from moodData
        let moodTrend: string | null = null;
        let avgMood: number | null = null;
        if (moodData.length >= 2) {
          const intensities = moodData.map((m: any) => m.intensity);
          avgMood = intensities.reduce((a: number, b: number) => a + b, 0) / intensities.length;
          const firstHalf = intensities.slice(0, Math.floor(intensities.length / 2));
          const secondHalf = intensities.slice(Math.floor(intensities.length / 2));
          const firstAvg = firstHalf.reduce((a: number, b: number) => a + b, 0) / firstHalf.length;
          const secondAvg = secondHalf.reduce((a: number, b: number) => a + b, 0) / secondHalf.length;
          if (secondAvg - firstAvg > 0.5) moodTrend = "improving";
          else if (firstAvg - secondAvg > 0.5) moodTrend = "declining";
          else moodTrend = "stable";
        }

        // Fire push notification (non-blocking, don't fail email queue on push error)
        fetch(`${supabaseUrl}/functions/v1/send-notification`, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "Authorization": `Bearer ${supabaseServiceKey}`,
          },
          body: JSON.stringify({
            type: "weekly_summary",
            recipientId: pref.user_id,
            data: {
              checkins: moodData.length,
              quests: completedQuests,
              exercises: exercisesCompleted,
              moodMessage: getMoodTrendMessage(moodTrend, avgMood),
            },
          }),
        }).catch((err) => console.error(`Weekly push notification failed for user ${pref.user_id}:`, err));
      }

      // Batch insert all queue entries for this batch
      let queuedCount = 0;
      let errorCount = 0;

      if (queueEntries.length > 0) {
        const { error: insertError } = await supabase
          .from("email_queue")
          .insert(queueEntries);

        if (insertError) {
          console.error("Batch insert error, falling back to individual inserts:", insertError);
          
          // Fall back to individual inserts to prevent losing entire batch
          for (const entry of queueEntries) {
            try {
              const { error: singleError } = await supabase
                .from("email_queue")
                .insert([entry]);
              
              if (singleError) {
                console.error(`Failed to queue email for user ${entry.user_id}:`, singleError);
                errorCount++;
              } else {
                queuedCount++;
              }
            } catch (err) {
              console.error(`Exception inserting entry for user ${entry.user_id}:`, err);
              errorCount++;
            }
          }
        } else {
          queuedCount = queueEntries.length;
        }
      }

      totalQueued += queuedCount;
      totalErrors += errorCount;
    }

    console.log(
      `Weekly summary generation complete: ${totalQueued} queued, ${totalErrors} errors`,
    );

    return new Response(
      JSON.stringify({
        success: true,
        message: "Weekly summaries queued",
        queued: totalQueued,
        errors: totalErrors,
        totalUsers: preferences.length,
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  } catch (error) {
    console.error("Unexpected error in send-weekly-summary:", error);
    return new Response(
      JSON.stringify({
        error: `Unexpected error: ${String(error)}`,
      }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }
});
