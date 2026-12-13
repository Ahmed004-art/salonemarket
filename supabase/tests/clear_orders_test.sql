-- "Clear all" cancelled orders (migration 038). Rolls back.
DO $test$
DECLARE
    c uuid := gen_random_uuid(); o uuid := gen_random_uuid(); s uuid := gen_random_uuid();
    v_shop uuid; co1 uuid; co2 uuid; co3 uuid; co4 uuid; v_res jsonb; v_n int := 0;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data) VALUES
        (c, 'co-c@example.test', 'authenticated', 'authenticated', '{"account_type":"customer"}'),
        (o, 'co-o@example.test', 'authenticated', 'authenticated', '{"account_type":"customer"}'),
        (s, 'co-s@example.test', 'authenticated', 'authenticated', '{"account_type":"vendor","shop_name":"Clear Shop"}');
    SELECT id INTO v_shop FROM public.vendors WHERE profile_id = s;
    INSERT INTO public.customer_orders (id, customer_id, status, subtotal, delivery_fee, platform_fee, total, payment_method, payment_status) VALUES
        (gen_random_uuid(), c, 'cancelled', 10, 0, 0, 10, 'wallet', 'refunded') RETURNING id INTO co1;
    INSERT INTO public.customer_orders (customer_id, status, subtotal, delivery_fee, platform_fee, total, payment_method, payment_status)
        VALUES (c, 'payment_failed', 10, 0, 0, 10, 'mobile_money', 'failed') RETURNING id INTO co2;
    INSERT INTO public.customer_orders (customer_id, status, subtotal, delivery_fee, platform_fee, total, payment_method, payment_status)
        VALUES (c, 'confirmed', 10, 0, 0, 10, 'wallet', 'paid') RETURNING id INTO co3;
    INSERT INTO public.customer_orders (customer_id, status, subtotal, delivery_fee, platform_fee, total, payment_method, payment_status)
        VALUES (o, 'cancelled', 10, 0, 0, 10, 'wallet', 'refunded') RETURNING id INTO co4;
    INSERT INTO public.vendor_orders (customer_order_id, vendor_id, customer_id, status, subtotal, commission_amount, vendor_payout) VALUES
        (co1, v_shop, c, 'cancelled', 10, 0.5, 9.5), (co3, v_shop, c, 'confirmed', 10, 0.5, 9.5);

    -- K1 customer clears only their own cancelled/failed orders
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c, 'role', 'authenticated')::text, true);
    v_res := public.customer_clear_cancelled_orders();
    ASSERT (v_res->>'cleared')::int = 2, 'K1 count ' || v_res::text;
    ASSERT (SELECT customer_hidden_at IS NULL FROM public.customer_orders WHERE id = co3), 'K1 active order kept';
    ASSERT (SELECT customer_hidden_at IS NULL FROM public.customer_orders WHERE id = co4), 'K1 other customer untouched';
    v_n := v_n + 1;

    -- K2 shop clears only its cancelled orders
    PERFORM set_config('request.jwt.claims', json_build_object('sub', s, 'role', 'authenticated')::text, true);
    v_res := public.vendor_clear_cancelled_orders();
    ASSERT (v_res->>'cleared')::int = 1, 'K2 count';
    ASSERT (SELECT count(*) FROM public.vendor_orders WHERE vendor_id = v_shop AND vendor_hidden_at IS NULL AND status = 'confirmed') = 1, 'K2 open order kept';
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL CLEAR ORDERS TESTS PASSED (%)', v_n;
END $test$;
