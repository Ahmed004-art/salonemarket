-- Review and shop-rating rules (migration 028). Ends with
-- "ALL REVIEW TESTS PASSED (n)" and rolls everything back.
DO $test$
DECLARE
    c_cust uuid := gen_random_uuid(); c_ven uuid := gen_random_uuid();
    v_shop uuid; v_prod uuid; v_cart uuid; v_vo uuid; v_res jsonb; v_topup jsonb; v_code text; v_n int := 0; v_rev uuid;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role) VALUES
        (c_cust, 'rev-c@example.test', 'authenticated', 'authenticated'),
        (c_ven, 'rev-v@example.test', 'authenticated', 'authenticated');
    INSERT INTO public.profiles (id, full_name) VALUES (c_cust,'C'),(c_ven,'V') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven, 'Rev Shop', 'rev-' || substr(c_ven::text,1,6), 'active') RETURNING id INTO v_shop;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop, 'Lappa', 'lappa-' || substr(v_shop::text,1,6), 20, 10, 'active') RETURNING id INTO v_prod;
    v_topup := public.create_wallet_topup(c_cust, 50, 'orange_money', NULL, 'rev-topup-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 50, 'pmc-rev-1');
    INSERT INTO public.carts (customer_id) VALUES (c_cust) RETURNING id INTO v_cart;
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 20);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.wallet_checkout('rev-key-0001');
    SELECT id INTO v_vo FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid;

    -- R1 paid but not delivered: no review, no shop rating
    BEGIN PERFORM public.submit_product_review(v_prod, 5, NULL, 'Great'); RAISE EXCEPTION 'R1 review before delivery';
    EXCEPTION WHEN check_violation THEN NULL; END;
    BEGIN PERFORM public.rate_shop_order(v_vo, 5); RAISE EXCEPTION 'R1 shop rating before delivery';
    EXCEPTION WHEN check_violation THEN NULL; END;
    ASSERT NOT (public.check_review_eligibility(v_prod)->>'eligible')::boolean, 'R1 eligibility';
    v_n := v_n + 1;

    -- deliver
    SELECT code INTO v_code FROM public.delivery_codes WHERE vendor_order_id = v_vo;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_update_order_status(v_vo, 'shipped');
    PERFORM public.vendor_confirm_delivery(v_vo, v_code);

    -- R2 pending list, then review + shop rating with filtered tags
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.my_pending_reviews();
    ASSERT jsonb_array_length(v_res) = 1 AND NOT (v_res->0->>'shop_rated')::boolean, 'R2 pending ' || v_res::text;
    v_res := public.submit_product_review(v_prod, 4, 'Nice', 'Good cloth');
    v_rev := (v_res->>'review_id')::uuid;
    PERFORM public.rate_shop_order(v_vo, 5, 'Fast!', ARRAY['On time', 'Hacked tag', 'Well packed']);
    ASSERT (SELECT tags FROM public.shop_ratings WHERE vendor_order_id = v_vo) = ARRAY['On time', 'Well packed'], 'R2 tags filtered';
    ASSERT (SELECT rating_avg = 5 AND rating_count = 1 FROM public.vendors WHERE id = v_shop), 'R2 shop rating from shop ratings';
    ASSERT (SELECT rating_avg = 4 AND rating_count = 1 FROM public.products WHERE id = v_prod), 'R2 product rating';
    ASSERT jsonb_array_length(public.my_pending_reviews()) = 0, 'R2 nothing pending';
    v_n := v_n + 1;

    -- R3 edit instead of duplicate
    PERFORM public.submit_product_review(v_prod, 2, NULL, 'Colour faded');
    ASSERT (SELECT count(*) FROM public.reviews WHERE product_id = v_prod) = 1, 'R3 one review';
    ASSERT (SELECT rating_avg FROM public.products WHERE id = v_prod) = 2, 'R3 updated avg';
    PERFORM public.rate_shop_order(v_vo, 3);
    ASSERT (SELECT rating_avg FROM public.vendors WHERE id = v_shop) = 3, 'R3 shop updated';
    v_n := v_n + 1;

    -- R4 direct table writes are closed
    PERFORM set_config('role', 'authenticated', true);
    BEGIN
        UPDATE public.reviews SET rating = 5 WHERE id = v_rev;
        ASSERT NOT FOUND, 'R4 direct update changed a row';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    PERFORM set_config('role', 'postgres', true);
    ASSERT (SELECT rating FROM public.reviews WHERE id = v_rev) = 2, 'R4 rating unchanged';
    v_n := v_n + 1;

    -- R5 only the shop replies
    BEGIN PERFORM public.vendor_reply_review(v_rev, 'Thanks'); RAISE EXCEPTION 'R5 customer replied as shop';
    EXCEPTION WHEN no_data_found THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_reply_review(v_rev, 'Sorry, send it back and we will replace it.');
    ASSERT (SELECT vendor_reply IS NOT NULL FROM public.reviews WHERE id = v_rev), 'R5 reply saved';
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL REVIEW TESTS PASSED (%)', v_n;
END
$test$;
