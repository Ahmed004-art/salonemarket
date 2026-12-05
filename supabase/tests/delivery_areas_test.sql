-- Delivery fee rules (migration 025). Same pattern as wallet_escrow_test.sql:
-- ends with "ALL DELIVERY TESTS PASSED (n)" and rolls everything back.
DO $test$
DECLARE
    c_cust uuid := gen_random_uuid();
    c_ven  uuid := gen_random_uuid();
    v_shop uuid; v_prod uuid; v_cart uuid;
    a_lumley uuid; a_wilber uuid; a_kissy uuid; a_bo uuid;
    v_res jsonb; v_topup jsonb; v_n int := 0;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role) VALUES
        (c_cust, 'delivery-test-c@example.test', 'authenticated', 'authenticated'),
        (c_ven,  'delivery-test-v@example.test', 'authenticated', 'authenticated');
    INSERT INTO public.profiles (id, full_name) VALUES (c_cust, 'C'), (c_ven, 'V') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven, 'Fee Shop', 'fee-shop-' || substr(c_ven::text,1,6), 'active')
        RETURNING id INTO v_shop;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop, 'Soap', 'soap-' || substr(v_shop::text,1,6), 10, 100, 'active') RETURNING id INTO v_prod;
    INSERT INTO public.addresses (profile_id, label, full_name, phone, address_line_1, city, district, area_id)
    VALUES (c_cust, 'A', 'C', '076000000', '1 Main', 'Freetown', 'Western Area Urban', 'fn-lumley') RETURNING id INTO a_lumley;
    INSERT INTO public.addresses (profile_id, label, full_name, phone, address_line_1, city, district, area_id)
    VALUES (c_cust, 'B', 'C', '076000000', '2 Main', 'Freetown', 'Western Area Urban', 'fn-wilberforce') RETURNING id INTO a_wilber;
    INSERT INTO public.addresses (profile_id, label, full_name, phone, address_line_1, city, district, area_id)
    VALUES (c_cust, 'C', 'C', '076000000', '3 Main', 'Freetown', 'Western Area Urban', 'fn-kissy') RETURNING id INTO a_kissy;
    INSERT INTO public.addresses (profile_id, label, full_name, phone, address_line_1, city, district, area_id)
    VALUES (c_cust, 'D', 'C', '076000000', '4 Main', 'Bo', 'Bo', 'bo-town') RETURNING id INTO a_bo;

    v_topup := public.create_wallet_topup(c_cust, 100, 'orange_money', NULL, 'delivery-topup-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 100, 'pmc-delivery-1');
    INSERT INTO public.carts (customer_id) VALUES (c_cust) RETURNING id INTO v_cart;

    -- Shop: whole West zone 20, Lumley 30, not Kissy.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_set_delivery_fees('[{"area_id":"fn-west","fee":20},{"area_id":"fn-lumley","fee":30},{"area_id":"fn-kissy","available":false}]');
    BEGIN
        PERFORM public.vendor_set_delivery_fees('[{"area_id":"nowhere","fee":5}]');
        RAISE EXCEPTION 'D0 unknown area accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;

    ASSERT public.delivery_fee_for(v_shop, 'fn-lumley') = '{"status":"fee","fee":30.00}'::jsonb, 'D1 area fee';
    ASSERT public.delivery_fee_for(v_shop, 'fn-wilberforce')->>'fee' = '20.00', 'D1 zone fee';
    ASSERT public.delivery_fee_for(v_shop, 'fn-kissy')->>'status' = 'unavailable', 'D1 unavailable';
    ASSERT public.delivery_fee_for(v_shop, 'bo-town')->>'status' = 'not_set', 'D1 not set';
    v_n := v_n + 1;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 10);
    v_res := public.delivery_quote('fn-lumley');
    ASSERT (v_res->0->>'fee')::numeric = 30, 'D2 quote ' || v_res::text;

    -- Client-sent fees are ignored.
    v_res := public.wallet_checkout('delivery-key-0001', a_lumley, NULL, NULL, '{"fees":{}}'::jsonb || jsonb_build_object('fees', jsonb_build_object(v_shop::text, 1)));
    ASSERT (SELECT delivery_fee FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid) = 30, 'D2 lumley fee';
    -- Delivery fee is never charged to the wallet.
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 90, 'D2 only product price charged';
    v_n := v_n + 1;

    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 10);
    v_res := public.wallet_checkout('delivery-key-0002', a_wilber);
    ASSERT (SELECT delivery_fee FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid) = 20, 'D3 zone fee';
    v_n := v_n + 1;

    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 10);
    BEGIN
        PERFORM public.wallet_checkout('delivery-key-0003', a_kissy);
        RAISE EXCEPTION 'D4 checkout to an unserved area';
    EXCEPTION WHEN check_violation THEN NULL; END;
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 80, 'D4 nothing charged';
    v_res := public.wallet_checkout('delivery-key-0004', a_bo);
    ASSERT (SELECT delivery_fee FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid) = 0, 'D4 not-set fee is 0';
    v_n := v_n + 1;

    -- Nearest-area lookup.
    v_res := public.nearest_delivery_areas(8.4880, -13.2860, 1);
    ASSERT v_res->0->>'id' = 'fn-aberdeen', 'D5 nearest ' || v_res::text;
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL DELIVERY TESTS PASSED (%)', v_n;
END
$test$;
