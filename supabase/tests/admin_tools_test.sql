-- Admin tools, receipts, customer summary, hiding orders (migration 030).
-- Ends with "ALL ADMIN TOOL TESTS PASSED (n)" and rolls everything back.
DO $test$
DECLARE
    c_admin uuid := gen_random_uuid(); c_cust uuid := gen_random_uuid(); c_ven uuid := gen_random_uuid();
    v_shop uuid; v_prod uuid; v_cart uuid; v_vo uuid; v_res jsonb; v_topup jsonb; v_code text; v_payout uuid; v_n int := 0;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role) VALUES
        (c_admin, 'adm-a@example.test', 'authenticated', 'authenticated'),
        (c_cust, 'adm-c@example.test', 'authenticated', 'authenticated'),
        (c_ven, 'adm-v@example.test', 'authenticated', 'authenticated');
    INSERT INTO public.profiles (id, full_name) VALUES (c_admin,'A'),(c_cust,'Cust Omer'),(c_ven,'V') ON CONFLICT (id) DO NOTHING;
    UPDATE public.profiles SET role = 'admin' WHERE id = c_admin;
    -- Profiles are created by the auth.users trigger, so set the name explicitly.
    UPDATE public.profiles SET full_name = 'Cust Omer' WHERE id = c_cust;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven, 'Adm Shop', 'adm-' || substr(c_ven::text,1,6), 'active') RETURNING id INTO v_shop;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop, 'Fan', 'fan-' || substr(v_shop::text,1,6), 60, 5, 'active') RETURNING id INTO v_prod;
    v_topup := public.create_wallet_topup(c_cust, 100, 'orange_money', NULL, 'adm-topup-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 100, 'pmc-adm-1');
    INSERT INTO public.carts (customer_id) VALUES (c_cust) RETURNING id INTO v_cart;
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 60);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.wallet_checkout('adm-key-0001');
    SELECT id INTO v_vo FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid;

    -- A1 customer summary: only the shop that sold to them
    BEGIN PERFORM public.vendor_customer_summary(c_cust); RAISE EXCEPTION 'A1 non-shop read summary';
    EXCEPTION WHEN no_data_found THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    v_res := public.vendor_customer_summary(c_cust);
    ASSERT v_res->>'full_name' = 'Cust Omer' AND (v_res->>'orders_with_you')::int = 1, 'A1 summary ' || v_res::text;
    v_n := v_n + 1;

    -- A2 can't hide an open order; can after delivery
    BEGIN PERFORM public.vendor_hide_order(v_vo); RAISE EXCEPTION 'A2 hid open order';
    EXCEPTION WHEN check_violation THEN NULL; END;
    SELECT code INTO v_code FROM public.delivery_codes WHERE vendor_order_id = v_vo;
    PERFORM public.vendor_update_order_status(v_vo, 'shipped');
    PERFORM public.vendor_confirm_delivery(v_vo, v_code);
    PERFORM public.vendor_hide_order(v_vo);
    ASSERT (SELECT vendor_hidden_at IS NOT NULL FROM public.vendor_orders WHERE id = v_vo), 'A2 hidden';
    v_n := v_n + 1;

    -- A3 payout receipt only when completed, only for owner/admin; notice sent
    INSERT INTO public.vendor_payouts (payout_reference, vendor_id, amount, status, destination_type, destination_provider,
        destination_account_number, destination_account_name, requested_by)
    VALUES ('PO-TEST-' || substr(v_shop::text,1,6), v_shop, 50, 'processing', 'mobile_money', 'orange_money', '076123456', 'V', c_ven)
    RETURNING id INTO v_payout;
    BEGIN PERFORM public.get_payout_receipt(v_payout); RAISE EXCEPTION 'A3 receipt before completion';
    EXCEPTION WHEN check_violation THEN NULL; END;
    UPDATE public.vendor_payouts SET status = 'completed', completed_at = now() WHERE id = v_payout;
    v_res := public.get_payout_receipt(v_payout);
    ASSERT v_res->>'destination_account' LIKE '%3456' AND v_res->>'destination_account' NOT LIKE '076%', 'A3 masked ' || v_res::text;
    ASSERT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = c_ven AND data->>'payout_id' = v_payout::text AND (data->>'receipt')::boolean), 'A3 notice';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.get_payout_receipt(v_payout); RAISE EXCEPTION 'A3 customer read receipt';
    EXCEPTION WHEN no_data_found THEN NULL; END;
    v_n := v_n + 1;

    -- A4 suspension: only admins; freezes wallet, blocks top-up and checkout; restore undoes
    BEGIN PERFORM public.admin_set_user_active(c_ven, false, 'x'); RAISE EXCEPTION 'A4 customer suspended someone';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.admin_set_user_active(c_admin, false, 'self'); RAISE EXCEPTION 'A4 self-suspension';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM public.admin_set_user_active(c_cust, false, 'Repeated fake cancellations');
    ASSERT (SELECT NOT is_active FROM public.profiles WHERE id = c_cust) AND (SELECT is_frozen FROM public.wallets WHERE user_id = c_cust), 'A4 suspended';
    BEGIN PERFORM public.create_wallet_topup(c_cust, 10, 'orange_money', NULL, 'adm-topup-2'); RAISE EXCEPTION 'A4 suspended top-up';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 60);
    BEGIN PERFORM public.wallet_checkout('adm-key-0002'); RAISE EXCEPTION 'A4 suspended checkout';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN PERFORM public.request_wallet_withdrawal(20, 'orange_money', '076000000'); RAISE EXCEPTION 'A4 suspended withdrawal';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    PERFORM public.admin_set_user_active(c_cust, true, 'Appeal accepted');
    ASSERT (SELECT is_active FROM public.profiles WHERE id = c_cust) AND NOT (SELECT is_frozen FROM public.wallets WHERE user_id = c_cust), 'A4 restored';
    ASSERT (SELECT count(*) FROM public.admin_audit_log WHERE target_id = c_cust) = 2, 'A4 audited';
    v_n := v_n + 1;

    -- A5 admin search finds by email and shows balance
    v_res := public.admin_search_users('adm-c@example');
    ASSERT jsonb_array_length(v_res) = 1 AND (v_res->0->>'wallet_balance')::numeric = 40, 'A5 search ' || v_res::text;
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL ADMIN TOOL TESTS PASSED (%)', v_n;
END
$test$;
