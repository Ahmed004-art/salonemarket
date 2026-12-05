-- ============================================================
-- Migration 027: Live rider location during delivery
-- ============================================================
-- * The shop shares its rider's location only while an order is out for
--   delivery. Only that order's customer (and the shop) can read it.
-- * Sharing ends automatically when the delivery code is accepted, the order
--   is cancelled/refunded, or after 6 hours; the last position is then wiped.
-- * Shops that start a delivery without sharing get one reminder after 15 min.
-- * pg_cron runs the reminder and the 72-hour auto-cancel from migration 024.
-- ============================================================

CREATE TABLE IF NOT EXISTS public.delivery_tracking (
    vendor_order_id  uuid PRIMARY KEY REFERENCES public.vendor_orders(id) ON DELETE CASCADE,
    vendor_id        uuid NOT NULL REFERENCES public.vendors(id),
    customer_id      uuid NOT NULL REFERENCES public.profiles(id),
    is_active        boolean NOT NULL DEFAULT true,
    latitude         double precision,
    longitude        double precision,
    heading          double precision,
    speed_mps        double precision,
    accuracy_m       double precision,
    started_at       timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now(),
    ended_at         timestamptz,
    end_reason       text
);
ALTER TABLE public.delivery_tracking ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS delivery_tracking_read ON public.delivery_tracking;
CREATE POLICY delivery_tracking_read ON public.delivery_tracking FOR SELECT TO authenticated
    USING (
        (customer_id = auth.uid() AND is_active AND started_at > now() - interval '6 hours')
        OR vendor_id IN (SELECT id FROM public.vendors WHERE profile_id = auth.uid())
    );

ALTER TABLE public.vendor_orders ADD COLUMN IF NOT EXISTS tracking_reminded_at timestamptz;

CREATE OR REPLACE FUNCTION public._owned_shipping_order(p_vendor_order_id uuid) RETURNS public.vendor_orders
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v public.vendor_orders%ROWTYPE;
BEGIN
    SELECT * INTO v FROM public.vendor_orders WHERE id = p_vendor_order_id;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM public.vendors WHERE id = v.vendor_id AND profile_id = auth.uid()) THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;
    RETURN v;
END;
$$;

CREATE OR REPLACE FUNCTION public.vendor_start_tracking(p_vendor_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v    public.vendor_orders%ROWTYPE := public._owned_shipping_order(p_vendor_order_id);
    shop text;
    was_active boolean;
BEGIN
    IF v.status <> 'shipped' OR v.escrow_status NOT IN ('held', 'legacy') THEN
        RAISE EXCEPTION 'Mark the order "Out for delivery" first' USING ERRCODE = 'check_violation';
    END IF;
    SELECT is_active INTO was_active FROM public.delivery_tracking WHERE vendor_order_id = v.id;
    INSERT INTO public.delivery_tracking (vendor_order_id, vendor_id, customer_id)
    VALUES (v.id, v.vendor_id, v.customer_id)
    ON CONFLICT (vendor_order_id) DO UPDATE
       SET is_active = true, started_at = CASE WHEN delivery_tracking.is_active THEN delivery_tracking.started_at ELSE now() END,
           updated_at = now(), ended_at = NULL, end_reason = NULL;
    IF NOT COALESCE(was_active, false) THEN
        SELECT shop_name INTO shop FROM public.vendors WHERE id = v.vendor_id;
        PERFORM public._notify(v.customer_id, 'delivery', 'Track your order live',
            shop || ' is sharing the rider''s location for order #' || public._short(v.id) || '. Tap to see where your order is.',
            jsonb_build_object('vendor_order_id', v.id, 'customer_order_id', v.customer_order_id, 'track', true));
    END IF;
    RETURN jsonb_build_object('success', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.vendor_update_location(
    p_vendor_order_id uuid, p_latitude double precision, p_longitude double precision,
    p_heading double precision DEFAULT NULL, p_speed double precision DEFAULT NULL, p_accuracy double precision DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    t public.delivery_tracking%ROWTYPE;
BEGIN
    PERFORM public._owned_shipping_order(p_vendor_order_id);
    SELECT * INTO t FROM public.delivery_tracking WHERE vendor_order_id = p_vendor_order_id FOR UPDATE;
    IF NOT FOUND OR NOT t.is_active THEN
        RETURN jsonb_build_object('success', false, 'active', false);  -- app stops sharing
    END IF;
    IF t.started_at < now() - interval '6 hours' THEN
        UPDATE public.delivery_tracking SET is_active = false, ended_at = now(), end_reason = 'expired',
               latitude = NULL, longitude = NULL WHERE vendor_order_id = p_vendor_order_id;
        RETURN jsonb_build_object('success', false, 'active', false);
    END IF;
    -- Sierra Leone and a margin; rejects obviously wrong or spoofed points.
    IF p_latitude NOT BETWEEN 6.5 AND 10.5 OR p_longitude NOT BETWEEN -13.8 AND -10.0 THEN
        RAISE EXCEPTION 'Location outside Sierra Leone' USING ERRCODE = 'check_violation';
    END IF;
    -- At most one write every 3 seconds per order.
    IF t.latitude IS NOT NULL AND t.updated_at > now() - interval '3 seconds' THEN
        RETURN jsonb_build_object('success', true, 'throttled', true, 'active', true);
    END IF;
    UPDATE public.delivery_tracking
       SET latitude = p_latitude, longitude = p_longitude, heading = p_heading,
           speed_mps = p_speed, accuracy_m = p_accuracy, updated_at = now()
     WHERE vendor_order_id = p_vendor_order_id;
    RETURN jsonb_build_object('success', true, 'active', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.vendor_stop_tracking(p_vendor_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    PERFORM public._owned_shipping_order(p_vendor_order_id);
    UPDATE public.delivery_tracking SET is_active = false, ended_at = now(), end_reason = 'stopped_by_shop',
           latitude = NULL, longitude = NULL
     WHERE vendor_order_id = p_vendor_order_id AND is_active;
    RETURN jsonb_build_object('success', true);
END;
$$;

-- Ends sharing as soon as the order is delivered or cancelled, whichever path did it.
CREATE OR REPLACE FUNCTION public._end_tracking_on_close() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF NEW.status IN ('delivered', 'cancelled') AND OLD.status IS DISTINCT FROM NEW.status THEN
        UPDATE public.delivery_tracking
           SET is_active = false, ended_at = now(), end_reason = NEW.status, latitude = NULL, longitude = NULL
         WHERE vendor_order_id = NEW.id AND is_active;
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_end_tracking_on_close ON public.vendor_orders;
CREATE TRIGGER trg_end_tracking_on_close AFTER UPDATE OF status ON public.vendor_orders
    FOR EACH ROW EXECUTE FUNCTION public._end_tracking_on_close();

-- Every 5 minutes: remind shops that are delivering without sharing, and
-- close sessions older than 6 hours.
CREATE OR REPLACE FUNCTION public.tracking_housekeeping() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    r RECORD; n_remind int := 0; n_expired int := 0;
BEGIN
    FOR r IN
        SELECT vo.id, vo.customer_order_id, v.profile_id
          FROM public.vendor_orders vo JOIN public.vendors v ON v.id = vo.vendor_id
         WHERE vo.status = 'shipped' AND vo.escrow_status IN ('held', 'legacy')
           AND vo.dispatched_at < now() - interval '15 minutes'
           AND vo.tracking_reminded_at IS NULL
           AND NOT EXISTS (SELECT 1 FROM public.delivery_tracking t WHERE t.vendor_order_id = vo.id AND t.is_active)
         LIMIT 200
    LOOP
        UPDATE public.vendor_orders SET tracking_reminded_at = now() WHERE id = r.id;
        PERFORM public._notify(r.profile_id, 'delivery', 'Share your live location?',
            'Order #' || public._short(r.id) || ' is out for delivery. Customers worry less when they can see the rider. Tap to share.',
            jsonb_build_object('vendor_order_id', r.id, 'share_location', true));
        n_remind := n_remind + 1;
    END LOOP;

    UPDATE public.delivery_tracking SET is_active = false, ended_at = now(), end_reason = 'expired',
           latitude = NULL, longitude = NULL
     WHERE is_active AND started_at < now() - interval '6 hours';
    GET DIAGNOSTICS n_expired = ROW_COUNT;
    RETURN jsonb_build_object('reminded', n_remind, 'expired', n_expired);
END;
$$;

DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY['public._owned_shipping_order(uuid)', 'public._end_tracking_on_close()', 'public.tracking_housekeeping()'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    END LOOP;
    FOREACH f IN ARRAY ARRAY[
        'public.vendor_start_tracking(uuid)',
        'public.vendor_update_location(uuid,double precision,double precision,double precision,double precision,double precision)',
        'public.vendor_stop_tracking(uuid)'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    END LOOP;
END $$;

-- Scheduled jobs.
CREATE EXTENSION IF NOT EXISTS pg_cron;
DO $$
BEGIN
    PERFORM cron.unschedule(jobid) FROM cron.job
     WHERE jobname IN ('tracking-housekeeping', 'auto-cancel-stale-vendor-orders');
    PERFORM cron.schedule('tracking-housekeeping', '*/5 * * * *', 'SELECT public.tracking_housekeeping()');
    PERFORM cron.schedule('auto-cancel-stale-vendor-orders', '*/15 * * * *', 'SELECT public.auto_cancel_stale_vendor_orders()');
END $$;
