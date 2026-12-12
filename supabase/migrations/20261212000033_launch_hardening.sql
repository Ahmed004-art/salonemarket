-- ============================================================
-- Launch hardening (fixes from the pre-launch code review)
-- 1. Orders paid by direct mobile money (Pay Now on an older order) are
--    held until delivery and get a delivery code, like wallet orders.
-- 2. Withdrawals can only be rejected before they are sent to Monime.
-- 3. A cancelled pre-release order can't be marked delivered.
-- 4. Restoring a suspended account only re-opens a shop that was
--    suspended together with the account.
-- 5. Promo preview shows every shop the code applies to (as checkout does).
-- 6. Daily withdrawal/top-up limits can't be passed with parallel requests.
-- Function bodies come from the live definitions with the fix applied.
-- ============================================================

CREATE OR REPLACE FUNCTION public.trigger_reconcile_customer_order_earnings()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_count int := 0;
BEGIN
    -- Vendors are credited only on delivery (code or admin release). When an
    -- order paid outside the wallet (direct mobile money) becomes paid, hold
    -- its money and issue the customer's delivery codes.
    IF NEW.payment_status = 'paid' AND OLD.payment_status IS DISTINCT FROM 'paid' THEN
        WITH held AS (
            UPDATE public.vendor_orders
               SET escrow_status = 'held', updated_at = now()
             WHERE customer_order_id = NEW.id AND escrow_status = 'none' AND status <> 'cancelled'
            RETURNING id, customer_id
        ), codes AS (
            INSERT INTO public.delivery_codes (vendor_order_id, customer_id, code)
            SELECT h.id, h.customer_id, public._new_delivery_code() FROM held h
            ON CONFLICT DO NOTHING
            RETURNING 1
        )
        SELECT count(*) INTO v_count FROM codes;
        IF v_count > 0 THEN
            PERFORM public._notify(NEW.customer_id, 'delivery', 'Your delivery code is ready',
                'Give your delivery code to the shop only when you have your items. Your money is held safely until then. Find it in Wallet > Delivery codes.',
                jsonb_build_object('customer_order_id', NEW.id));
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

-- Orders that were paid this way since the release and are still open.
WITH held AS (
    UPDATE public.vendor_orders vo SET escrow_status = 'held', updated_at = now()
      FROM public.customer_orders co
     WHERE co.id = vo.customer_order_id AND co.payment_status = 'paid'
       AND vo.escrow_status = 'none' AND vo.status <> 'cancelled'
    RETURNING vo.id, vo.customer_id
)
INSERT INTO public.delivery_codes (vendor_order_id, customer_id, code)
SELECT id, customer_id, public._new_delivery_code() FROM held
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.admin_reject_wallet_withdrawal(p_withdrawal_id uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'invalid_parameter_value'; END IF;
    -- Once sent to Monime, only Monime's answer (completed/failed) may close
    -- it; refunding it here could pay the customer twice.
    IF NOT EXISTS (SELECT 1 FROM public.wallet_withdrawals WHERE id = p_withdrawal_id AND status = 'pending') THEN
        RAISE EXCEPTION 'Only withdrawals that have not been sent yet can be rejected. Use Check status for one that is being sent.'
            USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public.finish_wallet_withdrawal(p_withdrawal_id, 'rejected', NULL, p_reason, auth.uid());
    INSERT INTO public.admin_audit_log (admin_id, action, target_type, target_id, details)
    VALUES (auth.uid(), 'reject_withdrawal', 'wallet_withdrawal', p_withdrawal_id, jsonb_build_object('reason', p_reason));
    RETURN jsonb_build_object('success', true, 'status', 'rejected');
END;
$function$;

CREATE OR REPLACE FUNCTION public.vendor_confirm_delivery(p_vendor_order_id uuid, p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_vo       public.vendor_orders%ROWTYPE;
    v_owner    uuid;
    v_code     text;
    v_attempts int;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found'; END IF;
    SELECT profile_id INTO v_owner FROM public.vendors WHERE id = v_vo.vendor_id;
    IF v_owner IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'You do not own this order' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF v_vo.escrow_status = 'legacy' AND v_vo.status NOT IN ('delivered', 'cancelled') THEN
        -- Paid before delivery codes existed: no code to check.
        RETURN public._release_escrow(p_vendor_order_id, 'confirmed by shop');
    END IF;
    IF v_vo.escrow_status <> 'held' OR v_vo.status IN ('delivered', 'cancelled') THEN
        RAISE EXCEPTION 'This order is already closed' USING ERRCODE = 'check_violation';
    END IF;
    IF EXISTS (SELECT 1 FROM public.refund_requests WHERE vendor_order_id = v_vo.id AND status IN ('pending', 'escalated')) THEN
        RAISE EXCEPTION 'The customer has asked to cancel this order. Respond to the request first.' USING ERRCODE = 'check_violation';
    END IF;
    IF v_vo.code_locked_until IS NOT NULL AND v_vo.code_locked_until > now() THEN
        RAISE EXCEPTION 'Too many wrong codes. Try again after %', to_char(v_vo.code_locked_until AT TIME ZONE 'Africa/Freetown', 'HH24:MI')
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT code INTO v_code FROM public.delivery_codes WHERE vendor_order_id = v_vo.id;
    IF v_code IS NOT NULL AND v_code = regexp_replace(COALESCE(p_code, ''), '\D', '', 'g') THEN
        UPDATE public.vendor_orders SET code_attempts = 0, code_locked_until = NULL WHERE id = v_vo.id;
        RETURN public._release_escrow(p_vendor_order_id, 'delivery code');
    END IF;

    v_attempts := v_vo.code_attempts + 1;
    IF v_attempts >= 5 THEN
        UPDATE public.vendor_orders SET code_attempts = 0, code_locked_until = now() + interval '30 minutes' WHERE id = v_vo.id;
        PERFORM public._notify(v_vo.customer_id, 'delivery', 'Delivery code locked',
            'Someone entered the wrong delivery code 5 times for order #' || public._short(v_vo.id)
            || '. Your money is still safe. If you didn''t receive your items, don''t share your code.',
            jsonb_build_object('vendor_order_id', v_vo.id));
        RETURN jsonb_build_object('success', false, 'locked', true, 'message', 'Wrong code. Code entry is locked for 30 minutes.');
    END IF;
    UPDATE public.vendor_orders SET code_attempts = v_attempts WHERE id = v_vo.id;
    -- Not RAISE: the attempt counter must be saved.
    RETURN jsonb_build_object('success', false, 'attempts_left', 5 - v_attempts,
        'message', 'Wrong code. ' || (5 - v_attempts) || ' attempts left.');
END;
$function$;

CREATE OR REPLACE FUNCTION public._release_escrow(p_vendor_order_id uuid, p_actor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_vo     public.vendor_orders%ROWTYPE;
    v_vendor public.vendors%ROWTYPE;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vo.vendor_id;
    IF v_vo.status IN ('delivered', 'cancelled') THEN
        RAISE EXCEPTION 'This order is already %', v_vo.status USING ERRCODE = 'check_violation';
    END IF;
    IF v_vo.escrow_status NOT IN ('held', 'legacy') THEN
        RAISE EXCEPTION 'Order funds are already %', v_vo.escrow_status USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_orders SET status = 'delivered', delivered_at = now(), updated_at = now(),
        escrow_status = CASE WHEN escrow_status = 'held' THEN 'released' ELSE escrow_status END,
        escrow_settled_at = now()
     WHERE id = p_vendor_order_id;
    DELETE FROM public.delivery_codes WHERE vendor_order_id = p_vendor_order_id;

    IF v_vo.escrow_status = 'held' THEN
        INSERT INTO public.vendor_earnings_ledger (vendor_id, vendor_order_id, customer_order_id, type,
            gross_amount, commission_rate, commission_amount, net_amount, currency, reference, description)
        VALUES (v_vo.vendor_id, v_vo.id, v_vo.customer_order_id, 'order_credit', v_vo.subtotal,
            COALESCE(v_vo.commission_rate, 0.05), v_vo.commission_amount, v_vo.vendor_payout, 'SLE',
            'EARN-' || v_vo.id, 'Delivered order #' || public._short(v_vo.id) || ' (' || p_actor || ')')
        ON CONFLICT (reference) DO NOTHING;
        INSERT INTO public.platform_ledger (type, amount, vendor_order_id, vendor_id, reference, description)
        VALUES ('commission', v_vo.commission_amount, v_vo.id, v_vo.vendor_id, 'COMM-' || v_vo.id,
            'Commission on order #' || public._short(v_vo.id))
        ON CONFLICT (reference) DO NOTHING;

        PERFORM public._notify(v_vendor.profile_id, 'payment_received', 'Delivery confirmed: ' || public._money(v_vo.vendor_payout) || ' added',
            'Order #' || public._short(v_vo.id) || ': customer paid ' || public._money(v_vo.subtotal)
            || ', SaloneMarket fee (' || round(COALESCE(v_vo.commission_rate, 0.05) * 100, 1) || '%) ' || public._money(v_vo.commission_amount)
            || ', added to your balance ' || public._money(v_vo.vendor_payout) || '. You can request a payout any time.',
            jsonb_build_object('vendor_order_id', v_vo.id, 'net', v_vo.vendor_payout, 'commission', v_vo.commission_amount));
    END IF;

    PERFORM public._notify(v_vo.customer_id, 'order_delivered', 'Order delivered',
        'Your order #' || public._short(v_vo.id) || ' from ' || v_vendor.shop_name
        || ' is complete. How did it go? Rate the shop and review your items.',
        jsonb_build_object('vendor_order_id', v_vo.id, 'customer_order_id', v_vo.customer_order_id, 'prompt_review', true));
    PERFORM public._sync_customer_order_status(v_vo.customer_order_id);
    RETURN jsonb_build_object('success', true, 'vendor_order_id', v_vo.id, 'net', v_vo.vendor_payout, 'commission', v_vo.commission_amount);
END;
$function$;

ALTER TABLE public.vendors ADD COLUMN IF NOT EXISTS suspended_with_account boolean NOT NULL DEFAULT false;
-- Shops of currently suspended accounts were suspended with the account.
UPDATE public.vendors v SET suspended_with_account = true
  FROM public.profiles p
 WHERE p.id = v.profile_id AND p.is_active = false AND v.status = 'suspended';

-- Any other change of a shop's status (e.g. shop moderation) makes it a
-- separate decision that restoring the account must not undo.
CREATE OR REPLACE FUNCTION public._vendor_status_source() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
    IF current_setting('salonemarket.account_toggle', true) IS DISTINCT FROM 'on' THEN
        NEW.suspended_with_account := false;
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_vendor_status_source ON public.vendors;
CREATE TRIGGER trg_vendor_status_source BEFORE UPDATE OF status ON public.vendors
    FOR EACH ROW EXECUTE FUNCTION public._vendor_status_source();

CREATE OR REPLACE FUNCTION public.admin_set_user_active(p_user_id uuid, p_active boolean, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
    PERFORM set_config('salonemarket.account_toggle', 'on', true);
    IF p_active THEN
        -- Re-open only shops that were suspended together with the account.
        UPDATE public.vendors SET status = 'active', suspended_with_account = false, updated_at = now()
         WHERE profile_id = p_user_id AND status = 'suspended' AND suspended_with_account;
    ELSE
        UPDATE public.vendors SET status = 'suspended', suspended_with_account = true, updated_at = now()
         WHERE profile_id = p_user_id AND status = 'active';
    END IF;
    PERFORM set_config('salonemarket.account_toggle', 'off', true);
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
$function$;

CREATE OR REPLACE FUNCTION public.preview_promo_code(p_code text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid      uuid := auth.uid();
    v_promo    public.promotions%ROWTYPE;
    v_subtotal numeric;
    v_discount numeric;
    v_total    numeric := 0;
    v_shop     text;
    v_shops    jsonb := '[]'::jsonb;
    v_n        int;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    -- wallet_checkout applies a code to every shop in the cart that has it,
    -- so the preview must show (and validate) all of them.
    FOR v_promo IN
        SELECT p.* FROM public.promotions p
         WHERE upper(p.code) = upper(trim(p_code)) AND p.deleted_at IS NULL AND p.vendor_id IN (
                SELECT ci.vendor_id FROM public.cart_items ci JOIN public.carts c ON c.id = ci.cart_id
                 WHERE c.customer_id = v_uid)
         ORDER BY p.vendor_id
    LOOP
        SELECT COALESCE(sum(round(pr.price * ci.quantity, 2)), 0) INTO v_subtotal
          FROM public.cart_items ci JOIN public.carts c ON c.id = ci.cart_id
          JOIN public.products pr ON pr.id = ci.product_id
         WHERE c.customer_id = v_uid AND ci.vendor_id = v_promo.vendor_id;
        SELECT shop_name INTO v_shop FROM public.vendors WHERE id = v_promo.vendor_id;
        BEGIN
            v_discount := public._promo_discount(v_promo, v_uid, v_subtotal);
        EXCEPTION WHEN check_violation THEN
            RETURN jsonb_build_object('valid', false, 'message', SQLERRM || ' (' || v_shop || ')');
        END;
        v_shops := v_shops || jsonb_build_object('vendor_id', v_promo.vendor_id, 'shop_name', v_shop,
            'code', upper(v_promo.code), 'discount_amount', v_discount, 'shop_subtotal', v_subtotal);
        v_total := v_total + v_discount;
    END LOOP;

    v_n := jsonb_array_length(v_shops);
    IF v_n = 0 THEN
        RETURN jsonb_build_object('valid', false, 'message', 'This code is not valid for the shops in your cart.');
    END IF;
    RETURN jsonb_build_object('valid', true, 'code', upper(trim(p_code)),
        'vendor_id', v_shops -> 0 ->> 'vendor_id', 'shop_name', v_shops -> 0 ->> 'shop_name',
        'discount_amount', (v_shops -> 0 ->> 'discount_amount')::numeric,
        'shop_subtotal', (v_shops -> 0 ->> 'shop_subtotal')::numeric,
        'total_discount', v_total, 'shops', v_shops,
        'message', public._money(v_total) || ' off your items from '
            || CASE WHEN v_n = 1 THEN v_shops -> 0 ->> 'shop_name' ELSE v_n || ' shops' END);
END;
$$;

CREATE OR REPLACE FUNCTION public.request_wallet_withdrawal(p_amount numeric, p_provider text, p_phone text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_uid   uuid := auth.uid();
    v_id    uuid := gen_random_uuid();
    v_ref   text := 'WD-' || to_char(now(), 'YYYYMMDD') || '-' || upper(substr(gen_random_uuid()::text, 1, 6));
    v_today numeric;
    v_phone text := regexp_replace(COALESCE(p_phone, ''), '[^0-9+]', '', 'g');
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF p_amount IS NULL OR p_amount < public.setting('min_customer_withdrawal', 10) THEN
        RAISE EXCEPTION 'Minimum withdrawal is SLE %', public.setting('min_customer_withdrawal', 10) USING ERRCODE = 'check_violation';
    END IF;
    IF p_provider NOT IN ('orange_money', 'afrimoney') OR v_phone !~ '^(\+?232|0)?[0-9]{8}$' THEN
        RAISE EXCEPTION 'Enter a valid Orange Money or Africell Money number' USING ERRCODE = 'check_violation';
    END IF;
    -- Serialise this customer's requests so parallel ones can't both pass the limit.
    INSERT INTO public.wallets (user_id) VALUES (v_uid) ON CONFLICT DO NOTHING;
    PERFORM 1 FROM public.wallets WHERE user_id = v_uid FOR UPDATE;
    SELECT COALESCE(sum(amount), 0) INTO v_today FROM public.wallet_withdrawals
     WHERE user_id = v_uid AND status NOT IN ('rejected', 'failed') AND created_at > now() - interval '24 hours';
    IF v_today + p_amount > 20000 THEN
        RAISE EXCEPTION 'Daily withdrawal limit is SLE 20,000' USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.wallet_withdrawals (id, reference, user_id, amount, provider, phone_number)
    VALUES (v_id, v_ref, v_uid, round(p_amount, 2), p_provider, v_phone);
    -- Money leaves the spendable balance now; it comes back if the request fails.
    PERFORM public._wallet_post(v_uid, -round(p_amount, 2), 'withdrawal', 'WITHDRAW-' || v_id,
        'Withdrawal ' || v_ref || ' to ' || v_phone || ' (awaiting approval)', p_withdrawal_id => v_id);
    PERFORM public._notify(p.id, 'payout', 'Customer withdrawal ' || v_ref,
        public._money(p_amount) || ' to ' || v_phone || ' is waiting for approval.', jsonb_build_object('withdrawal_id', v_id))
       FROM public.profiles p WHERE p.role = 'admin';
    RETURN jsonb_build_object('success', true, 'withdrawal_id', v_id, 'reference', v_ref, 'status', 'pending');
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_wallet_topup(p_user_id uuid, p_amount numeric, p_provider text, p_phone text, p_idempotency_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_row   public.wallet_topups%ROWTYPE;
    v_today numeric;
BEGIN
    SELECT * INTO v_row FROM public.wallet_topups
     WHERE user_id = p_user_id AND idempotency_key = p_idempotency_key;
    IF FOUND THEN
        RETURN to_jsonb(v_row) || jsonb_build_object('idempotent_replay', true);
    END IF;

    IF NOT COALESCE((SELECT is_active FROM public.profiles WHERE id = p_user_id), false) THEN
        RAISE EXCEPTION 'Your account is suspended. Contact support.' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF (SELECT role FROM public.profiles WHERE id = p_user_id) <> 'customer' THEN
        RAISE EXCEPTION 'Only customer accounts have a shopping wallet.' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF p_amount IS NULL OR p_amount < 1 OR p_amount > 50000 THEN
        RAISE EXCEPTION 'Top-up amount must be between SLE 1 and SLE 50,000' USING ERRCODE = 'check_violation';
    END IF;

    -- Daily limit per customer (fraud / mistake protection). Top-ups still
    -- waiting for approval count too, and parallel requests are serialised.
    INSERT INTO public.wallets (user_id) VALUES (p_user_id) ON CONFLICT DO NOTHING;
    PERFORM 1 FROM public.wallets WHERE user_id = p_user_id FOR UPDATE;
    SELECT COALESCE(SUM(amount), 0) INTO v_today FROM public.wallet_topups
     WHERE user_id = p_user_id AND status IN ('succeeded', 'pending', 'processing')
       AND created_at > now() - interval '24 hours';
    IF v_today + p_amount > 100000 THEN
        RAISE EXCEPTION 'Daily top-up limit of SLE 100,000 reached' USING ERRCODE = 'check_violation';
    END IF;

    -- At most 3 unresolved top-ups at once.
    IF (SELECT count(*) FROM public.wallet_topups
         WHERE user_id = p_user_id AND status IN ('pending', 'processing')
           AND created_at > now() - interval '1 hour') >= 3 THEN
        RAISE EXCEPTION 'You have top-ups waiting for approval. Approve or wait for them to expire first.'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.wallets (user_id) VALUES (p_user_id) ON CONFLICT DO NOTHING;
    INSERT INTO public.wallet_topups (user_id, amount, provider, phone_number, idempotency_key, status)
    VALUES (p_user_id, round(p_amount, 2), p_provider, p_phone, p_idempotency_key, 'processing')
    RETURNING * INTO v_row;
    RETURN to_jsonb(v_row) || jsonb_build_object('idempotent_replay', false);
END;
$function$;
