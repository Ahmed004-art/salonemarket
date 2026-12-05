-- Live tracking rules (migration 027). Ends with "ALL TRACKING TESTS PASSED (n)"
-- and rolls everything back.
DO $test$
DECLARE
    c_cust uuid := gen_random_uuid(); c_other uuid := gen_random_uuid();
    c_ven uuid := gen_random_uuid(); c_ven2 uuid := gen_random_uuid();
    v_shop uuid; v_prod uuid; v_cart uuid; v_vo uuid; v_res jsonb; v_topup jsonb; v_code text; v_n int := 0;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role) VALUES
        (c_cust, 'track-c@example.test', 'authenticated', 'authenticated'),
        (c_other, 'track-o@example.test', 'authenticated', 'authenticated'),
        (c_ven, 'track-v@example.test', 'authenticated', 'authenticated'),
        (c_ven2, 'track-v2@example.test', 'authenticated', 'authenticated');
    INSERT INTO public.profiles (id, full_name) VALUES (c_cust,'C'),(c_other,'O'),(c_ven,'V'),(c_ven2,'V2') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven, 'Track Shop', 'track-' || substr(c_ven::text,1,6), 'active') RETURNING id INTO v_shop;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven2, 'Other Shop', 'track2-' || substr(c_ven2::text,1,6), 'active');
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop, 'Bread', 'bread-' || substr(v_shop::text,1,6), 5, 50, 'active') RETURNING id INTO v_prod;
    v_topup := public.create_wallet_topup(c_cust, 50, 'orange_money', NULL, 'track-topup-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 50, 'pmc-track-1');
    INSERT INTO public.carts (customer_id) VALUES (c_cust) RETURNING id INTO v_cart;
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 5);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.wallet_checkout('track-key-0001');
    SELECT id INTO v_vo FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid;

    -- T1 can't share before the order is out for delivery; other shops can't share at all
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.vendor_start_tracking(v_vo); RAISE EXCEPTION 'T1 shared before dispatch';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM public.vendor_update_order_status(v_vo, 'shipped');
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven2, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.vendor_start_tracking(v_vo); RAISE EXCEPTION 'T1 other shop shared';
    EXCEPTION WHEN no_data_found THEN NULL; END;
    v_n := v_n + 1;

    -- T2 sharing notifies the customer once and stores the point
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_start_tracking(v_vo);
    PERFORM public.vendor_start_tracking(v_vo);
    ASSERT (SELECT count(*) FROM public.notifications WHERE user_id = c_cust AND (data->>'track')::boolean) = 1, 'T2 one notification';
    v_res := public.vendor_update_location(v_vo, 8.4570, -13.2700, 90, 5, 10);
    ASSERT (v_res->>'active')::boolean, 'T2 active';
    ASSERT (SELECT latitude FROM public.delivery_tracking WHERE vendor_order_id = v_vo) = 8.4570, 'T2 stored';
    BEGIN PERFORM public.vendor_update_location(v_vo, 51.5, -0.12); RAISE EXCEPTION 'T2 London accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
    v_n := v_n + 1;

    -- T3 only this order's customer can read it (RLS)
    PERFORM set_config('role', 'authenticated', true);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    ASSERT (SELECT count(*) FROM public.delivery_tracking WHERE vendor_order_id = v_vo) = 1, 'T3 customer sees';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_other, 'role', 'authenticated')::text, true);
    ASSERT (SELECT count(*) FROM public.delivery_tracking WHERE vendor_order_id = v_vo) = 0, 'T3 stranger sees nothing';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven2, 'role', 'authenticated')::text, true);
    ASSERT (SELECT count(*) FROM public.delivery_tracking WHERE vendor_order_id = v_vo) = 0, 'T3 other shop sees nothing';
    PERFORM set_config('role', 'postgres', true);
    v_n := v_n + 1;

    -- T4 delivery ends sharing and wipes the position
    SELECT code INTO v_code FROM public.delivery_codes WHERE vendor_order_id = v_vo;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_confirm_delivery(v_vo, v_code);
    ASSERT (SELECT NOT is_active AND latitude IS NULL AND end_reason = 'delivered' FROM public.delivery_tracking WHERE vendor_order_id = v_vo), 'T4 ended';
    v_res := public.vendor_update_location(v_vo, 8.4570, -13.2700);
    ASSERT NOT (v_res->>'active')::boolean, 'T4 app told to stop';
    v_n := v_n + 1;

    -- T5 reminder after 15 minutes without sharing (once)
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 5);
    v_res := public.wallet_checkout('track-key-0002');
    SELECT id INTO v_vo FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_update_order_status(v_vo, 'shipped');
    UPDATE public.vendor_orders SET dispatched_at = now() - interval '20 minutes' WHERE id = v_vo;
    PERFORM public.tracking_housekeeping();
    PERFORM public.tracking_housekeeping();
    ASSERT (SELECT count(*) FROM public.notifications WHERE user_id = c_ven AND data->>'vendor_order_id' = v_vo::text AND (data->>'share_location')::boolean) = 1, 'T5 one reminder';
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL TRACKING TESTS PASSED (%)', v_n;
END
$test$;
