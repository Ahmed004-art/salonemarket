-- Role separation, delivered-only earnings, settings minimums (migration 031).
-- Ends with "ALL ROLE TESTS PASSED (n)" and rolls everything back.
DO $test$
DECLARE
    c_cust uuid := gen_random_uuid(); c_ven uuid := gen_random_uuid(); c_admin uuid := gen_random_uuid();
    v_shop uuid; v_prod uuid; v_cart uuid; v_vo uuid; v_res jsonb; v_topup jsonb; v_code text; v_n int := 0;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role) VALUES
        (c_cust, 'role-c@example.test', 'authenticated', 'authenticated'),
        (c_ven, 'role-v@example.test', 'authenticated', 'authenticated'),
        (c_admin, 'role-a@example.test', 'authenticated', 'authenticated');
    UPDATE public.profiles SET role = 'vendor' WHERE id = c_ven;
    UPDATE public.profiles SET role = 'admin' WHERE id = c_admin;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven, 'Role Shop', 'role-' || substr(c_ven::text,1,6), 'active') RETURNING id INTO v_shop;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop, 'Cup', 'cup-' || substr(v_shop::text,1,6), 10, 9, 'active') RETURNING id INTO v_prod;

    -- R1 only customers top up and buy
    BEGIN PERFORM public.create_wallet_topup(c_ven, 10, 'orange_money', NULL, 'role-t-v'); RAISE EXCEPTION 'R1 vendor topped up';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.create_wallet_topup(c_admin, 10, 'orange_money', NULL, 'role-t-a'); RAISE EXCEPTION 'R1 admin topped up';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    INSERT INTO public.carts (customer_id) VALUES (c_admin) RETURNING id INTO v_cart;
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 10);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.wallet_checkout('role-key-admin'); RAISE EXCEPTION 'R1 admin bought';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    v_n := v_n + 1;

    -- R2 customer buys; dashboard shows awaiting, not earned, until the code
    PERFORM set_config('request.jwt.claims', '{}', true);
    v_topup := public.create_wallet_topup(c_cust, 20, 'orange_money', NULL, 'role-t-c');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 20, 'pmc-role-1');
    INSERT INTO public.carts (customer_id) VALUES (c_cust) RETURNING id INTO v_cart;
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 10);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.wallet_checkout('role-key-cust');
    SELECT id INTO v_vo FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    v_res := public.vendor_get_dashboard_stats(v_shop);
    ASSERT (v_res->>'total_sales')::numeric = 0 AND (v_res->>'awaiting_delivery')::numeric = 9.50, 'R2 before delivery ' || v_res::text;
    SELECT code INTO v_code FROM public.delivery_codes WHERE vendor_order_id = v_vo;
    PERFORM public.vendor_update_order_status(v_vo, 'shipped');
    PERFORM public.vendor_confirm_delivery(v_vo, v_code);
    v_res := public.vendor_get_dashboard_stats(v_shop);
    ASSERT (v_res->>'total_sales')::numeric = 9.50 AND (v_res->>'awaiting_delivery')::numeric = 0 AND (v_res->>'today_sales')::numeric = 9.50, 'R2 after delivery ' || v_res::text;
    v_n := v_n + 1;

    -- R3 payout minimum follows the setting
    INSERT INTO public.vendor_payout_destinations (vendor_id, type, provider, account_number, account_name)
    VALUES (v_shop, 'mobile_money', 'orange_money', '076111222', 'Role Shop');
    UPDATE public.platform_settings SET value = 50 WHERE key = 'min_vendor_payout';
    BEGIN
        PERFORM public.vendor_request_payout(5, (SELECT id FROM public.vendor_payout_destinations WHERE vendor_id = v_shop), NULL);
        RAISE EXCEPTION 'R3 payout below minimum';
    EXCEPTION WHEN check_violation THEN NULL; END;
    UPDATE public.platform_settings SET value = 1 WHERE key = 'min_vendor_payout';
    v_res := public.vendor_request_payout(5, (SELECT id FROM public.vendor_payout_destinations WHERE vendor_id = v_shop), NULL);
    ASSERT (v_res->>'success')::boolean, 'R3 payout at SLE 5 with minimum 1';
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL ROLE TESTS PASSED (%)', v_n;
END
$test$;
