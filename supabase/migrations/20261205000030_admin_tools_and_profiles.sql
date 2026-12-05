-- ============================================================
-- Migration 030: Admin user tools, payout receipts, profile summaries,
--                vendors hiding finished orders
-- ============================================================

-- ------------------------------------------------------------
-- Admin: find users and suspend / restore accounts
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_search_users(p_query text DEFAULT NULL, p_role text DEFAULT NULL, p_limit int DEFAULT 50)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, auth, pg_temp AS $$
DECLARE v jsonb;
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    SELECT COALESCE(jsonb_agg(x ORDER BY x->>'created_at' DESC), '[]'::jsonb) INTO v FROM (
        SELECT jsonb_build_object(
            'id', p.id, 'full_name', p.full_name, 'email', u.email, 'phone', p.phone, 'role', p.role,
            'is_active', p.is_active, 'created_at', p.created_at, 'last_sign_in_at', u.last_sign_in_at,
            'wallet_balance', COALESCE(w.balance, 0), 'wallet_frozen', COALESCE(w.is_frozen, false),
            'orders', (SELECT count(*) FROM public.customer_orders co WHERE co.customer_id = p.id AND co.payment_status IN ('paid', 'refunded')),
            'cancellations_30d', (SELECT count(*) FROM public.vendor_orders vo WHERE vo.customer_id = p.id AND vo.cancelled_by = 'customer'
                                   AND vo.cancelled_at > now() - interval '30 days'),
            'shop_name', (SELECT shop_name FROM public.vendors v WHERE v.profile_id = p.id)
        ) AS x
          FROM public.profiles p
          JOIN auth.users u ON u.id = p.id
          LEFT JOIN public.wallets w ON w.user_id = p.id
         WHERE (p_role IS NULL OR p.role = p_role)
           AND (NULLIF(trim(p_query), '') IS NULL
                OR p.full_name ILIKE '%' || trim(p_query) || '%'
                OR u.email ILIKE '%' || trim(p_query) || '%'
                OR p.phone ILIKE '%' || trim(p_query) || '%')
         ORDER BY p.created_at DESC
         LIMIT least(greatest(p_limit, 1), 200)
    ) q;
    RETURN v;
END;
$$;

-- Suspending blocks buying, wallet spending and withdrawals (wallet frozen)
-- and the app signs the user out. A suspended shop is also hidden.
CREATE OR REPLACE FUNCTION public.admin_set_user_active(p_user_id uuid, p_active boolean, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_target public.profiles%ROWTYPE;
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'invalid_parameter_value'; END IF;
    SELECT * INTO v_target FROM public.profiles WHERE id = p_user_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'User not found' USING ERRCODE = 'no_data_found'; END IF;
    IF v_target.id = auth.uid() THEN RAISE EXCEPTION 'You cannot suspend your own account' USING ERRCODE = 'check_violation'; END IF;
    IF v_target.role = 'admin' AND NOT p_active THEN
        RAISE EXCEPTION 'Administrators cannot be suspended here' USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.profiles SET is_active = p_active, updated_at = now() WHERE id = p_user_id;
    INSERT INTO public.wallets (user_id) VALUES (p_user_id) ON CONFLICT DO NOTHING;
    UPDATE public.wallets SET is_frozen = NOT p_active, updated_at = now() WHERE user_id = p_user_id;
    UPDATE public.vendors SET status = CASE WHEN p_active THEN 'active' ELSE 'suspended' END, updated_at = now()
     WHERE profile_id = p_user_id AND status IN ('active', 'suspended');
    -- Stop any live location sharing by this user's shop.
    UPDATE public.delivery_tracking SET is_active = false, ended_at = now(), end_reason = 'account_suspended',
           latitude = NULL, longitude = NULL
     WHERE is_active AND vendor_id IN (SELECT id FROM public.vendors WHERE profile_id = p_user_id);

    PERFORM public._notify(p_user_id, 'system',
        CASE WHEN p_active THEN 'Your account is active again' ELSE 'Your account has been suspended' END,
        CASE WHEN p_active THEN 'You can use SaloneMarket again.'
             ELSE 'Reason: ' || left(p_reason, 200) || '. Your wallet balance is safe. Contact support to appeal.' END,
        jsonb_build_object('account_status', CASE WHEN p_active THEN 'active' ELSE 'suspended' END));
    INSERT INTO public.admin_audit_log (admin_id, action, target_type, target_id, details)
    VALUES (auth.uid(), CASE WHEN p_active THEN 'restore_user' ELSE 'suspend_user' END, 'profile', p_user_id,
            jsonb_build_object('reason', p_reason));
    RETURN jsonb_build_object('success', true, 'is_active', p_active);
END;
$$;

-- Top-ups are refused for suspended accounts as well.
DO $$
DECLARE v_src text;
BEGIN
    SELECT pg_get_functiondef('public.create_wallet_topup(uuid,numeric,text,text,text)'::regprocedure) INTO v_src;
    IF position('Your account is suspended' IN v_src) = 0 THEN
        v_src := replace(v_src,
            '    IF p_amount IS NULL OR p_amount < 1 OR p_amount > 50000 THEN',
            '    IF NOT COALESCE((SELECT is_active FROM public.profiles WHERE id = p_user_id), false) THEN
        RAISE EXCEPTION ''Your account is suspended. Contact support.'' USING ERRCODE = ''insufficient_privilege'';
    END IF;
    IF p_amount IS NULL OR p_amount < 1 OR p_amount > 50000 THEN');
        IF position('Your account is suspended' IN v_src) = 0 THEN RAISE EXCEPTION 'create_wallet_topup changed; patch not applied'; END IF;
        EXECUTE v_src;
    END IF;
END $$;

-- Recent product reviews and shop ratings for moderation.
CREATE OR REPLACE FUNCTION public.admin_recent_reviews(p_limit int DEFAULT 60) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v jsonb;
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    SELECT COALESCE(jsonb_agg(x ORDER BY x->>'created_at' DESC), '[]'::jsonb) INTO v FROM (
        (SELECT jsonb_build_object('kind', 'product', 'id', r.id, 'rating', r.rating, 'comment', r.comment,
                'subject', p.name, 'shop_name', vd.shop_name, 'reviewer', pr.full_name, 'is_visible', r.is_visible,
                'hidden_reason', r.hidden_reason, 'created_at', r.created_at) AS x
           FROM public.reviews r JOIN public.products p ON p.id = r.product_id
           JOIN public.vendors vd ON vd.id = r.vendor_id LEFT JOIN public.profiles pr ON pr.id = r.customer_id
          ORDER BY r.created_at DESC LIMIT p_limit)
        UNION ALL
        (SELECT jsonb_build_object('kind', 'shop', 'id', s.id, 'rating', s.rating, 'comment', s.comment,
                'subject', 'Delivery: ' || array_to_string(s.tags, ', '), 'shop_name', vd.shop_name, 'reviewer', pr.full_name,
                'is_visible', s.is_visible, 'hidden_reason', s.hidden_reason, 'created_at', s.created_at)
           FROM public.shop_ratings s JOIN public.vendors vd ON vd.id = s.vendor_id LEFT JOIN public.profiles pr ON pr.id = s.customer_id
          ORDER BY s.created_at DESC LIMIT p_limit)
    ) q;
    RETURN v;
END;
$$;

-- ------------------------------------------------------------
-- Payout receipts (vendor sees own, admin sees all)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_payout_receipt(p_payout_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r RECORD;
BEGIN
    SELECT po.*, v.shop_name, v.profile_id, a.full_name AS authorized_by_name
      INTO r
      FROM public.vendor_payouts po JOIN public.vendors v ON v.id = po.vendor_id
      LEFT JOIN public.profiles a ON a.id = po.authorized_by
     WHERE po.id = p_payout_id;
    IF NOT FOUND OR (r.profile_id IS DISTINCT FROM auth.uid() AND NOT public.is_admin()) THEN
        RAISE EXCEPTION 'Payout not found' USING ERRCODE = 'no_data_found';
    END IF;
    IF r.status <> 'completed' THEN
        RAISE EXCEPTION 'A receipt is available once the payout is completed' USING ERRCODE = 'check_violation';
    END IF;
    RETURN jsonb_build_object(
        'receipt_number', 'RCPT-' || r.payout_reference,
        'payout_reference', r.payout_reference,
        'shop_name', r.shop_name,
        'amount', r.amount, 'fee', r.fee, 'currency', r.currency,
        'method', CASE r.disbursement_method WHEN 'monime_payout' THEN 'Monime mobile money transfer' ELSE 'Manual transfer' END,
        'destination_provider', r.destination_provider,
        'destination_account', CASE WHEN length(r.destination_account_number) > 4
                                    THEN repeat('•', length(r.destination_account_number) - 4) || right(r.destination_account_number, 4)
                                    ELSE r.destination_account_number END,
        'destination_name', r.destination_account_name,
        'provider_reference', COALESCE(r.provider_payout_id, r.provider_reference),
        'requested_at', r.created_at, 'completed_at', r.completed_at,
        'authorized_by', r.authorized_by_name);
END;
$$;

-- Tell the shop a receipt is ready whenever a payout completes (any path).
CREATE OR REPLACE FUNCTION public._payout_receipt_notice() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_owner uuid;
BEGIN
    IF NEW.status = 'completed' AND OLD.status IS DISTINCT FROM 'completed' THEN
        SELECT profile_id INTO v_owner FROM public.vendors WHERE id = NEW.vendor_id;
        PERFORM public._notify(v_owner, 'payout', 'Payout receipt ' || NEW.payout_reference,
            public._money(NEW.amount) || ' was sent to your ' || replace(initcap(replace(NEW.destination_provider, '_', ' ')), 'Afrimoney', 'Africell Money')
            || ' account. Tap to view or share the receipt.',
            jsonb_build_object('payout_id', NEW.id, 'receipt', true));
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_payout_receipt_notice ON public.vendor_payouts;
CREATE TRIGGER trg_payout_receipt_notice AFTER UPDATE OF status ON public.vendor_payouts
    FOR EACH ROW EXECUTE FUNCTION public._payout_receipt_notice();

-- ------------------------------------------------------------
-- What a shop may see about a customer (only customers it sold to)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vendor_customer_summary(p_customer_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_shop uuid; v jsonb;
BEGIN
    SELECT id INTO v_shop FROM public.vendors WHERE profile_id = auth.uid();
    IF v_shop IS NULL OR NOT EXISTS (SELECT 1 FROM public.vendor_orders WHERE vendor_id = v_shop AND customer_id = p_customer_id) THEN
        RAISE EXCEPTION 'Customer not found' USING ERRCODE = 'no_data_found';
    END IF;
    SELECT jsonb_build_object(
        'full_name', p.full_name, 'avatar_url', p.avatar_url, 'member_since', p.created_at,
        'orders_with_you', (SELECT count(*) FROM public.vendor_orders WHERE vendor_id = v_shop AND customer_id = p.id AND escrow_status <> 'none'),
        'delivered_with_you', (SELECT count(*) FROM public.vendor_orders WHERE vendor_id = v_shop AND customer_id = p.id AND status = 'delivered'),
        'cancelled_with_you', (SELECT count(*) FROM public.vendor_orders WHERE vendor_id = v_shop AND customer_id = p.id AND cancelled_by = 'customer'),
        'delivered_overall', (SELECT count(*) FROM public.vendor_orders WHERE customer_id = p.id AND status = 'delivered')
    ) INTO v FROM public.profiles p WHERE p.id = p_customer_id;
    RETURN v;
END;
$$;

-- ------------------------------------------------------------
-- Shops hide finished orders from their list (records are kept)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vendor_hide_order(p_vendor_order_id uuid, p_hidden boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v public.vendor_orders%ROWTYPE;
BEGIN
    SELECT * INTO v FROM public.vendor_orders WHERE id = p_vendor_order_id;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM public.vendors WHERE id = v.vendor_id AND profile_id = auth.uid()) THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;
    IF p_hidden AND v.status NOT IN ('delivered', 'cancelled') AND v.escrow_status NOT IN ('released', 'refunded') THEN
        RAISE EXCEPTION 'Only delivered or cancelled orders can be removed from your list' USING ERRCODE = 'check_violation';
    END IF;
    UPDATE public.vendor_orders SET vendor_hidden_at = CASE WHEN p_hidden THEN now() ELSE NULL END WHERE id = v.id;
    RETURN jsonb_build_object('success', true);
END;
$$;

DO $$
DECLARE f text;
BEGIN
    REVOKE ALL ON FUNCTION public._payout_receipt_notice() FROM PUBLIC, anon, authenticated;
    FOREACH f IN ARRAY ARRAY[
        'public.admin_search_users(text,text,integer)', 'public.admin_set_user_active(uuid,boolean,text)',
        'public.admin_recent_reviews(integer)', 'public.get_payout_receipt(uuid)',
        'public.vendor_customer_summary(uuid)', 'public.vendor_hide_order(uuid,boolean)'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    END LOOP;
END $$;
