-- Provision project_url and cron_secret in Vault separately. The Edge Functions
-- use the same cron secret for caller authentication.
CREATE FUNCTION private.invoke_cron_edge_function(function_slug text)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    project_url text;
    cron_secret text;
    request_id bigint;
BEGIN
    SELECT decrypted_secret INTO project_url
    FROM vault.decrypted_secrets WHERE name = 'project_url';

    SELECT decrypted_secret INTO cron_secret
    FROM vault.decrypted_secrets WHERE name = 'cron_secret';

    IF NULLIF(project_url, '') IS NULL OR NULLIF(cron_secret, '') IS NULL THEN
        RAISE EXCEPTION 'Cron requires project_url and cron_secret in Vault';
    END IF;

    request_id := net.http_post(
        url := rtrim(project_url, '/') || '/functions/v1/' || function_slug,
        headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'X-Cron-Secret', cron_secret
        ),
        body := '{}'::jsonb,
        timeout_milliseconds := 120000
    );
    -- Correlate successful SQL dispatches with their asynchronous HTTP results.
    RAISE LOG 'MindFriend cron: % queued pg_net request %', function_slug, request_id;
    RETURN request_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION private.invoke_cron_edge_function(text)
    FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.execute_detect_transactions_cron()
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
BEGIN
    PERFORM private.invoke_cron_edge_function('detect-transactions');
END;
$$;

CREATE OR REPLACE FUNCTION public.execute_calculate_debt_score_cron()
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
BEGIN
    PERFORM private.invoke_cron_edge_function('calculate-debt-score');
END;
$$;

REVOKE EXECUTE ON FUNCTION public.execute_detect_transactions_cron(),
    public.execute_calculate_debt_score_cron()
    FROM PUBLIC, anon, authenticated, service_role;

-- Job IDs depend on each installation. Keep each existing job's schedule,
-- owner, and active state by changing only its command.
SELECT cron.alter_job(job.jobid, command := replacement.command)
FROM cron.job AS job
JOIN (
    VALUES
        ('cleanup-email-logs-90days',
         $$DELETE FROM public.email_logs WHERE sent_at < now() - interval '90 days' AND status IN ('sent', 'skipped', 'failed')$$),
        ('cleanup-email-dlq-30days',
         $$DELETE FROM public.email_dead_letter_queue WHERE created_at < now() - interval '30 days'$$),
        ('detect-transactions-daily', 'SELECT public.execute_detect_transactions_cron()'),
        ('calculate-debt-score-daily', 'SELECT public.execute_calculate_debt_score_cron()')
) AS replacement(jobname, command) USING (jobname);

SELECT cron.alter_job(job.jobid, command := format(
    'SELECT private.invoke_cron_edge_function(%L)', replacement.function_slug
))
FROM cron.job AS job
JOIN (
    VALUES
        ('aggregate-efficacy-profiles-nightly', 'aggregate-efficacy-profiles'),
        ('predict-mood-hourly', 'predict-mood'),
        ('send-assessment-reminders-daily', 'send-assessment-reminders'),
        ('daily-streak-protection-check', 'check-streak-protection'),
        ('hourly-streak-risk-check', 'check-streak-risk'),
        ('check-lapsed-users-periodic', 'check-lapsed-users'),
        ('weekly-summary-send', 'send-weekly-summary'),
        ('proactive-scheduler-periodic', 'proactive-scheduler'),
        ('process-notification-queue-hourly', 'process-notification-queue'),
        ('agent-monitor-periodic', 'agent-monitor'),
        ('agent-act-periodic', 'agent-act')
) AS replacement(jobname, function_slug) USING (jobname);
