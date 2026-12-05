-- ============================================================
-- Migration 026: Push notifications (Firebase Cloud Messaging)
-- ============================================================
-- Every row inserted into public.notifications is also sent as a phone
-- notification to the user's registered devices, so vendors hear about paid
-- orders and customers about deliveries, refunds and top-ups even when the
-- app is closed.
--
--   app  --register_device_token-->  device_tokens
--   notifications INSERT --trigger--> pg_net POST --> send-push Edge Function --> FCM
--
-- Per-project settings live in Supabase Vault (not in this file):
--   push_function_url    https://<ref>.supabase.co/functions/v1/send-push
--   push_webhook_secret  same value as the PUSH_WEBHOOK_SECRET function secret
-- Without them the trigger does nothing and in-app notifications still work.
-- ============================================================

CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

CREATE TABLE IF NOT EXISTS public.device_tokens (
    token       text PRIMARY KEY,
    user_id     uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    platform    text NOT NULL DEFAULT 'android' CHECK (platform IN ('android', 'ios', 'web')),
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_device_tokens_user ON public.device_tokens (user_id);
ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;
-- No client policies: tokens are written through the functions below and read
-- only by the send-push function (service role).

-- A phone belongs to whoever signed in on it last.
CREATE OR REPLACE FUNCTION public.register_device_token(p_token text, p_platform text DEFAULT 'android')
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF p_token IS NULL OR length(p_token) < 20 OR length(p_token) > 4096 THEN
        RAISE EXCEPTION 'Invalid device token' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    INSERT INTO public.device_tokens (token, user_id, platform)
    VALUES (p_token, auth.uid(), COALESCE(p_platform, 'android'))
    ON CONFLICT (token) DO UPDATE SET user_id = auth.uid(), platform = EXCLUDED.platform, updated_at = now();
    -- Cap devices per user so a stolen account can't collect unlimited tokens.
    DELETE FROM public.device_tokens WHERE user_id = auth.uid() AND token IN (
        SELECT token FROM public.device_tokens WHERE user_id = auth.uid() ORDER BY updated_at DESC OFFSET 5);
END;
$$;

CREATE OR REPLACE FUNCTION public.unregister_device_token(p_token text)
RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    DELETE FROM public.device_tokens WHERE token = p_token AND user_id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION public._push_notification() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions, pg_temp AS $$
DECLARE
    v_url    text;
    v_secret text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.device_tokens WHERE user_id = NEW.user_id) THEN
        RETURN NEW;
    END IF;
    SELECT decrypted_secret INTO v_url FROM vault.decrypted_secrets WHERE name = 'push_function_url';
    SELECT decrypted_secret INTO v_secret FROM vault.decrypted_secrets WHERE name = 'push_webhook_secret';
    IF v_url IS NULL OR v_secret IS NULL THEN
        RETURN NEW;
    END IF;
    PERFORM net.http_post(
        url := v_url,
        body := jsonb_build_object('notification_id', NEW.id),
        headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret),
        timeout_milliseconds := 10000
    );
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    -- A push problem must never block the notification (or the payment that created it).
    RAISE WARNING 'push enqueue failed: %', SQLERRM;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_push_notification ON public.notifications;
CREATE TRIGGER trg_push_notification AFTER INSERT ON public.notifications
    FOR EACH ROW EXECUTE FUNCTION public._push_notification();

REVOKE ALL ON FUNCTION public._push_notification() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.register_device_token(text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.unregister_device_token(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_device_token(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unregister_device_token(text) TO authenticated;
