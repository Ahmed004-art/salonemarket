-- ============================================================
-- SaloneMarket: Batch Unpaid Order Expiry & Optional pg_cron Schedule
-- Migration: 20261127000016_expire_unpaid_orders_batch.sql
--
-- Features:
--   1. public.expire_stale_unpaid_orders(p_reservation_minutes, p_limit)
--      Iterates over eligible pending_payment orders ('pending' or 'failed')
--      older than p_reservation_minutes and delegates to expire_unpaid_order(..., false).
--   2. Conditionally schedules a 5-minute pg_cron job ONLY if pg_cron is
--      installed in the target PostgreSQL instance.
-- ============================================================

CREATE OR REPLACE FUNCTION public.expire_stale_unpaid_orders(
    p_reservation_minutes INT DEFAULT 15,
    p_limit               INT DEFAULT 100
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_cutoff    TIMESTAMPTZ := now() - (GREATEST(1, p_reservation_minutes) || ' minutes')::interval;
    v_order     RECORD;
    v_res       JSONB;
    v_checked   INT := 0;
    v_expired   INT := 0;
    v_deferred  INT := 0;
BEGIN
    FOR v_order IN
        SELECT id
          FROM public.customer_orders
         WHERE status = 'pending_payment'
           AND payment_status IN ('pending', 'failed')
           AND created_at < v_cutoff
         ORDER BY created_at ASC
         LIMIT GREATEST(1, p_limit)
    LOOP
        v_checked := v_checked + 1;
        v_res := public.expire_unpaid_order(
            v_order.id,
            'Payment reservation window expired (' || GREATEST(1, p_reservation_minutes) || ' minutes)',
            false
        );

        IF COALESCE((v_res->>'deferred')::boolean, false) THEN
            v_deferred := v_deferred + 1;
        ELSIF COALESCE((v_res->>'success')::boolean, false)
          AND NOT COALESCE((v_res->>'already_cancelled')::boolean, false) THEN
            v_expired := v_expired + 1;
        END IF;
    END LOOP;

    RETURN jsonb_build_object(
        'success', true,
        'checked', v_checked,
        'expired', v_expired,
        'deferred', v_deferred
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.expire_stale_unpaid_orders(INT, INT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.expire_stale_unpaid_orders(INT, INT) TO service_role;

-- Conditionally schedule via pg_cron only if the extension is installed
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
        IF NOT EXISTS (
            SELECT 1 FROM cron.job WHERE jobname = 'expire-stale-unpaid-orders'
        ) THEN
            PERFORM cron.schedule(
                'expire-stale-unpaid-orders',
                '*/5 * * * *',
                'SELECT public.expire_stale_unpaid_orders(15, 100);'
            );
        END IF;
    END IF;
END;
$$;
