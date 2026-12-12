-- Launch hardening (migration 033).
-- Ends with "ALL LAUNCH HARDENING TESTS PASSED (n)" and rolls everything back.
DO $test$
DECLARE
    c_admin uuid := gen_random_uuid(); c_cust uuid := gen_random_uuid();
    c_ven uuid := gen_random_uuid(); c_ven2 uuid := gen_random_uuid();
    v_shop uuid; v_shop2 uuid; v_prod uuid; v_prod2 uuid; v_cart uuid;
    v_co uuid; v_vo uuid; v_res jsonb; v_topup jsonb; v_wd uuid; v_n int := 0;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role) VALUES
        (c_admin, 'lh-a@example.test', 'authenticated', 'authenticated'),
        (c_cust, 'lh-c@example.test', 'authenticated', 'authenticated'),
        (c_ven, 'lh-v@example.test', 'authenticated', 'authenticated'),
        (c_ven2, 'lh-v2@example.test', 'authenticated', 'authenticated');
    INSERT INTO public.profiles (id, full_name) VALUES (c_admin,'A'),(c_cust,'C'),(c_ven,'V'),(c_ven2,'V2') ON CONFLICT (id) DO NOTHING;
    UPDATE public.profiles SET role = 'admin' WHERE id = c_admin;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven, 'LH Shop', 'lh-' || substr(c_ven::text,1,6), 'active') RETURNING id INTO v_shop;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven2, 'LH Shop 2', 'lh2-' || substr(c_ven2::text,1,6), 'active') RETURNING id INTO v_shop2;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop, 'Kettle', 'kettle-' || substr(v_shop::text,1,6), 100, 10, 'active') RETURNING id INTO v_prod;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop2, 'Iron', 'iron-' || substr(v_shop2::text,1,6), 100, 10, 'active') RETURNING id INTO v_prod2;

    -- H1 an order paid by direct mobile money is held until delivery and gets a code
    INSERT INTO public.customer_orders (customer_id, status, subtotal, delivery_fee, platform_fee, total, payment_method, payment_status)
    VALUES (c_cust, 'pending_payment', 100, 0, 0, 100, 'mobile_money', 'pending') RETURNING id INTO v_co;
    INSERT INTO public.vendor_orders (customer_order_id, vendor_id, customer_id, status, subtotal, commission_amount, vendor_payout)
    VALUES (v_co, v_shop, c_cust, 'awaiting_payment', 100, 5, 95) RETURNING id INTO v_vo;
    UPDATE public.customer_orders SET payment_status = 'paid', status = 'confirmed' WHERE id = v_co;
    UPDATE public.vendor_orders SET status = 'confirmed' WHERE id = v_vo;
    ASSERT (SELECT escrow_status FROM public.vendor_orders WHERE id = v_vo) = 'held', 'H1 held';
    ASSERT EXISTS (SELECT 1 FROM public.delivery_codes WHERE vendor_order_id = v_vo AND customer_id = c_cust), 'H1 code';
    ASSERT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = c_cust AND title = 'Your delivery code is ready'), 'H1 notice';
    -- ...and the shop can now move it forward
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_update_order_status(v_vo, 'processing');
    v_n := v_n + 1;

    -- H2 a cancelled pre-release order can't be marked delivered
    INSERT INTO public.customer_orders (customer_id, status, subtotal, delivery_fee, platform_fee, total, payment_method, payment_status)
    VALUES (c_cust, 'cancelled', 50, 0, 0, 50, 'mobile_money', 'paid') RETURNING id INTO v_co;
    INSERT INTO public.vendor_orders (customer_order_id, vendor_id, customer_id, status, subtotal, commission_amount, vendor_payout, escrow_status)
    VALUES (v_co, v_shop, c_cust, 'cancelled', 50, 2.5, 47.5, 'legacy') RETURNING id INTO v_vo;
    BEGIN PERFORM public.vendor_confirm_delivery(v_vo, ''); RAISE EXCEPTION 'H2 delivered a cancelled order';
    EXCEPTION WHEN check_violation THEN NULL; END;
    ASSERT (SELECT status FROM public.vendor_orders WHERE id = v_vo) = 'cancelled', 'H2 still cancelled';
    v_n := v_n + 1;

    -- H3 withdrawals can only be rejected before they are sent
    v_topup := public.create_wallet_topup(c_cust, 300, 'orange_money', NULL, 'lh-topup-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 300, 'pmc-lh-1');
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_wd := (public.request_wallet_withdrawal(20, 'orange_money', '076111222')->>'withdrawal_id')::uuid;
    PERFORM public.finish_wallet_withdrawal(v_wd, 'processing', NULL, NULL);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.admin_reject_wallet_withdrawal(v_wd, 'changed mind'); RAISE EXCEPTION 'H3 rejected a sent withdrawal';
    EXCEPTION WHEN check_violation THEN NULL; END;
    ASSERT NOT EXISTS (SELECT 1 FROM public.wallet_transactions WHERE reference = 'WITHDRAW-REV-' || v_wd), 'H3 no refund';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_wd := (public.request_wallet_withdrawal(20, 'orange_money', '076111222')->>'withdrawal_id')::uuid;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    PERFORM public.admin_reject_wallet_withdrawal(v_wd, 'Number does not match account');
    ASSERT (SELECT status FROM public.wallet_withdrawals WHERE id = v_wd) = 'rejected', 'H3 pending rejected';
    v_n := v_n + 1;

    -- H4 restoring an account doesn't re-open a shop suspended separately
    PERFORM public.admin_update_vendor_status(v_shop2, 'suspended');
    PERFORM public.admin_set_user_active(c_ven2, false, 'Investigation');
    PERFORM public.admin_set_user_active(c_ven2, true, 'Cleared');
    ASSERT (SELECT status FROM public.vendors WHERE id = v_shop2) = 'suspended', 'H4 moderated shop stays suspended';
    PERFORM public.admin_set_user_active(c_ven, false, 'Investigation');
    ASSERT (SELECT status FROM public.vendors WHERE id = v_shop) = 'suspended', 'H4 suspended with account';
    PERFORM public.admin_set_user_active(c_ven, true, 'Cleared');
    ASSERT (SELECT status FROM public.vendors WHERE id = v_shop) = 'active', 'H4 restored with account';
    PERFORM public.admin_update_vendor_status(v_shop2, 'active');
    v_n := v_n + 1;

    -- H5 a code two shops share: preview shows both, and checkout charges what the preview showed
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_save_promotion(NULL, 'SHARE10', 'x', 'fixed_amount', 10, NULL, NULL, NULL, NULL, NULL, 1, true);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven2, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_save_promotion(NULL, 'SHARE10', 'x', 'fixed_amount', 10, NULL, NULL, NULL, NULL, NULL, 1, true);
    INSERT INTO public.carts (customer_id) VALUES (c_cust) RETURNING id INTO v_cart;
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES
        (v_cart, v_prod, v_shop, 1, 100), (v_cart, v_prod2, v_shop2, 1, 100);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.preview_promo_code('share10');
    ASSERT (v_res->>'valid')::boolean AND jsonb_array_length(v_res->'shops') = 2 AND (v_res->>'total_discount')::numeric = 20,
        'H5 preview ' || v_res::text;
    v_res := public.wallet_checkout('lh-key-0001', NULL, NULL, ARRAY['SHARE10']);
    ASSERT (SELECT sum(discount_amount) FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid) = 20,
        'H5 checkout discount matches preview';
    v_n := v_n + 1;

    -- H6 top-ups waiting for approval count toward the daily limit
    PERFORM public.create_wallet_topup(c_cust, 50000, 'orange_money', NULL, 'lh-big-1');
    PERFORM public.create_wallet_topup(c_cust, 49000, 'orange_money', NULL, 'lh-big-2');
    BEGIN PERFORM public.create_wallet_topup(c_cust, 2000, 'orange_money', NULL, 'lh-big-3'); RAISE EXCEPTION 'H6 limit passed with pending top-ups';
    EXCEPTION WHEN check_violation THEN
        ASSERT SQLERRM LIKE 'Daily top-up limit%', 'H6 wrong error: ' || SQLERRM;
    END;
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL LAUNCH HARDENING TESTS PASSED (%)', v_n;
END;
$test$;
