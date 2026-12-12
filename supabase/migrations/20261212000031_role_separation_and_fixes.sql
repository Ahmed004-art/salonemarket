-- ============================================================
-- Migration 031: Role separation and fixes from phone testing
-- ============================================================
-- 1. Vendor earnings count only after the delivery code is accepted
--    (the dashboard used to add paid-but-undelivered orders).
-- 2. Withdrawal/payout minimums come from platform_settings, so a test
--    project can use SLE 1 while production keeps SLE 10 / SLE 50.
-- 3. Only customer accounts buy or top up; shops and admins don't.
-- 4. Shops edit their public profile (logo, cover, description, area).
-- 5. Admin "needs attention" counts for the dashboard.
-- ============================================================

-- ------------------------------------------------------------
-- 2. Platform settings
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.platform_settings (
    key         text PRIMARY KEY,
    value       numeric NOT NULL,
    description text,
    updated_at  timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.platform_settings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_settings_read ON public.platform_settings;
CREATE POLICY platform_settings_read ON public.platform_settings FOR SELECT USING (true);
INSERT INTO public.platform_settings (key, value, description) VALUES
    ('min_customer_withdrawal', 10, 'Smallest wallet withdrawal a customer can request (SLE)'),
    ('min_vendor_payout', 50, 'Smallest payout a shop can request (SLE)')
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.setting(p_key text, p_default numeric) RETURNS numeric
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
    SELECT COALESCE((SELECT value FROM public.platform_settings WHERE key = p_key), p_default);
$$;

DO $$
DECLARE v_src text;
BEGIN
    -- Vendor payout minimum.
    SELECT pg_get_functiondef('public.vendor_request_payout(numeric,uuid,text)'::regprocedure) INTO v_src;
    -- Functions pasted into the dashboard can have Windows line endings.
    v_src := replace(v_src, E'\r\n', E'\n');
    IF position('min_vendor_payout' IN v_src) = 0 THEN
        v_src := replace(v_src,
            E'IF p_amount < 50.00 THEN\n        RAISE EXCEPTION ''Minimum payout amount is SLE 50.00'' USING ERRCODE = ''check_violation'';',
            E'IF p_amount < public.setting(''min_vendor_payout'', 50) THEN\n        RAISE EXCEPTION ''Minimum payout amount is SLE %'', public.setting(''min_vendor_payout'', 50) USING ERRCODE = ''check_violation'';');
        IF position('min_vendor_payout' IN v_src) = 0 THEN RAISE EXCEPTION 'vendor_request_payout changed; minimum not patched'; END IF;
        EXECUTE v_src;
    END IF;

    -- Customer withdrawal minimum.
    SELECT pg_get_functiondef('public.request_wallet_withdrawal(numeric,text,text)'::regprocedure) INTO v_src;
    -- Functions pasted into the dashboard can have Windows line endings.
    v_src := replace(v_src, E'\r\n', E'\n');
    IF position('min_customer_withdrawal' IN v_src) = 0 THEN
        v_src := replace(v_src,
            E'IF p_amount IS NULL OR p_amount < 10 THEN\n        RAISE EXCEPTION ''Minimum withdrawal is SLE 10'' USING ERRCODE = ''check_violation'';',
            E'IF p_amount IS NULL OR p_amount < public.setting(''min_customer_withdrawal'', 10) THEN\n        RAISE EXCEPTION ''Minimum withdrawal is SLE %'', public.setting(''min_customer_withdrawal'', 10) USING ERRCODE = ''check_violation'';');
        IF position('min_customer_withdrawal' IN v_src) = 0 THEN RAISE EXCEPTION 'request_wallet_withdrawal changed; minimum not patched'; END IF;
        EXECUTE v_src;
    END IF;

    -- 3. Only customers buy.
    SELECT pg_get_functiondef('public.wallet_checkout(text,uuid,text,text[],jsonb)'::regprocedure) INTO v_src;
    -- Functions pasted into the dashboard can have Windows line endings.
    v_src := replace(v_src, E'\r\n', E'\n');
    IF position('Shop and admin accounts' IN v_src) = 0 THEN
        v_src := replace(v_src,
            E'    v_key := ''wallet:'' || v_uid || '':'' || p_idempotency_key;',
            E'    IF (SELECT role FROM public.profiles WHERE id = v_uid) <> ''customer'' THEN\n        RAISE EXCEPTION ''Shop and admin accounts can''''t buy. Use a customer account to shop.'' USING ERRCODE = ''insufficient_privilege'';\n    END IF;\n    v_key := ''wallet:'' || v_uid || '':'' || p_idempotency_key;');
        IF position('Shop and admin accounts' IN v_src) = 0 THEN RAISE EXCEPTION 'wallet_checkout changed; role check not patched'; END IF;
        EXECUTE v_src;
    END IF;

    -- ... and only customers top up.
    SELECT pg_get_functiondef('public.create_wallet_topup(uuid,numeric,text,text,text)'::regprocedure) INTO v_src;
    -- Functions pasted into the dashboard can have Windows line endings.
    v_src := replace(v_src, E'\r\n', E'\n');
    IF position('Only customer accounts' IN v_src) = 0 THEN
        v_src := replace(v_src,
            E'    IF p_amount IS NULL OR p_amount < 1 OR p_amount > 50000 THEN',
            E'    IF (SELECT role FROM public.profiles WHERE id = p_user_id) <> ''customer'' THEN\n        RAISE EXCEPTION ''Only customer accounts have a shopping wallet.'' USING ERRCODE = ''insufficient_privilege'';\n    END IF;\n    IF p_amount IS NULL OR p_amount < 1 OR p_amount > 50000 THEN');
        IF position('Only customer accounts' IN v_src) = 0 THEN RAISE EXCEPTION 'create_wallet_topup changed; role check not patched'; END IF;
        EXECUTE v_src;
    END IF;
END $$;

-- ------------------------------------------------------------
-- 1. Vendor dashboard figures (delivered = earned)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vendor_get_dashboard_stats(p_vendor_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vendor   public.vendors%ROWTYPE;
    v_recent   jsonb;
    r          RECORD;
BEGIN
    SELECT * INTO v_vendor FROM public.vendors WHERE id = p_vendor_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Vendor not found' USING ERRCODE = 'no_data_found'; END IF;
    IF v_vendor.profile_id IS DISTINCT FROM auth.uid() AND NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied to vendor statistics' USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT
        (SELECT count(*) FROM public.products WHERE vendor_id = p_vendor_id) AS total_products,
        (SELECT count(*) FROM public.products WHERE vendor_id = p_vendor_id AND status = 'active') AS active_products,
        -- Paid orders still to deliver (money held for the customer).
        count(*) FILTER (WHERE vo.status IN ('confirmed', 'processing', 'ready_for_pickup', 'shipped')
                           AND vo.escrow_status IN ('held', 'legacy')) AS pending_orders,
        count(*) FILTER (WHERE vo.status = 'delivered') AS completed_orders,
        COALESCE(sum(vo.vendor_payout) FILTER (WHERE vo.escrow_status = 'held'), 0) AS awaiting_delivery,
        -- Earned = delivered (code accepted). Dated by delivery time.
        COALESCE(sum(vo.vendor_payout) FILTER (WHERE vo.status = 'delivered'), 0) AS total_sales,
        COALESCE(sum(vo.vendor_payout) FILTER (WHERE vo.status = 'delivered' AND vo.delivered_at >= date_trunc('day', now())), 0) AS today_sales,
        COALESCE(sum(vo.vendor_payout) FILTER (WHERE vo.status = 'delivered' AND vo.delivered_at >= date_trunc('week', now())), 0) AS week_sales,
        COALESCE(sum(vo.vendor_payout) FILTER (WHERE vo.status = 'delivered' AND vo.delivered_at >= date_trunc('month', now())), 0) AS month_sales
      INTO r
      FROM public.vendor_orders vo
     WHERE vo.vendor_id = p_vendor_id;

    SELECT COALESCE(jsonb_agg(o ORDER BY o->>'created_at' DESC), '[]'::jsonb) INTO v_recent FROM (
        SELECT jsonb_build_object(
            'id', vo.id, 'customer_order_id', vo.customer_order_id, 'status', vo.status,
            'payment_status', co.payment_status, 'escrow_status', vo.escrow_status,
            'subtotal', vo.subtotal, 'vendor_payout', vo.vendor_payout, 'created_at', vo.created_at,
            'customer_name', COALESCE(p.full_name, 'Shopper'),
            'item_count', (SELECT count(*) FROM public.order_items oi WHERE oi.vendor_order_id = vo.id)) AS o
          FROM public.vendor_orders vo
          JOIN public.customer_orders co ON co.id = vo.customer_order_id
          LEFT JOIN public.profiles p ON p.id = vo.customer_id
         WHERE vo.vendor_id = p_vendor_id AND vo.vendor_hidden_at IS NULL
         ORDER BY vo.created_at DESC LIMIT 5
    ) s;

    RETURN jsonb_build_object(
        'vendor_id', p_vendor_id, 'shop_name', v_vendor.shop_name, 'status', v_vendor.status,
        'total_products', r.total_products, 'active_products', r.active_products,
        'pending_orders', r.pending_orders, 'completed_orders', r.completed_orders,
        'awaiting_delivery', r.awaiting_delivery,
        'total_sales', r.total_sales, 'today_sales', r.today_sales,
        'week_sales', r.week_sales, 'month_sales', r.month_sales,
        'recent_orders', v_recent);
END;
$$;

-- ------------------------------------------------------------
-- 4. Shop public profile
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vendor_update_shop_profile(
    p_description text, p_location text, p_phone text, p_logo_url text, p_cover_url text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v public.vendors%ROWTYPE;
    u text;
BEGIN
    SELECT * INTO v FROM public.vendors WHERE profile_id = auth.uid();
    IF NOT FOUND THEN RAISE EXCEPTION 'Shop not found' USING ERRCODE = 'no_data_found'; END IF;
    FOREACH u IN ARRAY ARRAY[p_logo_url, p_cover_url] LOOP
        IF NULLIF(trim(u), '') IS NOT NULL
           AND position('/storage/v1/object/public/product-images/' || v.id::text || '/' IN u) = 0
           AND position('/storage/v1/object/public/product-images/' || v.profile_id::text || '/' IN u) = 0 THEN
            RAISE EXCEPTION 'Shop photos must be uploaded from the app' USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;
    IF length(COALESCE(p_description, '')) > 600 THEN RAISE EXCEPTION 'Description is too long (600 characters max)' USING ERRCODE = 'check_violation'; END IF;
    UPDATE public.vendors SET
        description = NULLIF(trim(p_description), ''),
        location = COALESCE(NULLIF(trim(p_location), ''), location),
        phone = COALESCE(NULLIF(regexp_replace(COALESCE(p_phone, ''), '[^0-9+]', '', 'g'), ''), phone),
        logo_url = NULLIF(trim(p_logo_url), ''),
        cover_image_url = NULLIF(trim(p_cover_url), ''),
        updated_at = now()
     WHERE id = v.id;
    RETURN jsonb_build_object('success', true);
END;
$$;

-- ------------------------------------------------------------
-- 5. What needs an admin's attention
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_attention_counts() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    RETURN jsonb_build_object(
        'open_cases', (SELECT count(*) FROM public.refund_requests WHERE status = 'escalated'),
        'pending_cases', (SELECT count(*) FROM public.refund_requests WHERE status = 'pending'),
        'pending_withdrawals', (SELECT count(*) FROM public.wallet_withdrawals WHERE status = 'pending'),
        'pending_payouts', (SELECT count(*) FROM public.vendor_payouts WHERE status IN ('pending', 'approved')),
        'pending_vendors', (SELECT count(*) FROM public.vendors WHERE status = 'pending'),
        'books_difference', (public.admin_get_finance_overview()->>'unexplained_difference')::numeric);
END;
$$;

DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY['public.vendor_update_shop_profile(text,text,text,text,text)', 'public.admin_attention_counts()'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    END LOOP;
END $$;
