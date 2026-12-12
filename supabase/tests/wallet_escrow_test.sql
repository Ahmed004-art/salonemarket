-- Money-rule tests for migration 024 (wallet, escrow, delivery codes, refunds, promos).
-- Runs as one transaction and always ends with an exception, so nothing is kept:
--   "ALL WALLET TESTS PASSED (n)"  -> success
--   any other error                -> the failing check
-- Run against a test project only:
--   npx supabase db query --remote=<test-ref> --yes -f supabase/tests/wallet_escrow_test.sql
DO $test$
DECLARE
    c_admin   uuid := gen_random_uuid();
    c_cust    uuid := gen_random_uuid();
    c_cust2   uuid := gen_random_uuid();
    c_va      uuid := gen_random_uuid();  -- vendor A owner
    c_vb      uuid := gen_random_uuid();  -- vendor B owner
    v_shop_a  uuid; v_shop_b uuid;
    v_pa      uuid; v_pb uuid;
    v_cart    uuid;
    v_topup   jsonb; v_res jsonb; v_res2 jsonb;
    v_order   uuid; v_vo_a uuid; v_vo_b uuid;
    v_code    text;
    v_n       int := 0;
    v_bal     numeric;
    v_ok      boolean;
    v_req     uuid;
    v_promo   uuid;
    v_base_comm numeric;
    v_base_diff numeric;

BEGIN
    -- ---------- helpers via set_config ----------
    -- act as nobody while seeding
    PERFORM set_config('request.jwt.claims', '{}', true);
    -- The project may already hold real orders: compare against a baseline.
    SELECT COALESCE(sum(amount), 0) INTO v_base_comm FROM public.platform_ledger;

    INSERT INTO auth.users (id, email, raw_user_meta_data, aud, role)
    SELECT u, 'wallet-test-' || substr(u::text,1,8) || '@example.test', jsonb_build_object('full_name', n), 'authenticated', 'authenticated'
      FROM (VALUES (c_admin,'Admin'), (c_cust,'Customer One'), (c_cust2,'Customer Two'), (c_va,'Vendor A'), (c_vb,'Vendor B')) t(u, n);
    INSERT INTO public.profiles (id, full_name) SELECT u, 'x' FROM unnest(ARRAY[c_admin,c_cust,c_cust2,c_va,c_vb]) u
        ON CONFLICT (id) DO NOTHING;
    UPDATE public.profiles SET role = 'admin' WHERE id = c_admin;
    UPDATE public.profiles SET role = 'vendor' WHERE id IN (c_va, c_vb);

    INSERT INTO public.vendors (profile_id, shop_name, slug, status, commission_rate)
    VALUES (c_va, 'Shop A', 'shop-a-' || substr(c_va::text,1,6), 'active', 0.05) RETURNING id INTO v_shop_a;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status, commission_rate)
    VALUES (c_vb, 'Shop B', 'shop-b-' || substr(c_vb::text,1,6), 'active', 0.05) RETURNING id INTO v_shop_b;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop_a, 'Rice 25kg', 'rice-' || substr(v_shop_a::text,1,6), 40.00, 10, 'active') RETURNING id INTO v_pa;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop_b, 'Palm oil', 'oil-' || substr(v_shop_b::text,1,6), 15.50, 5, 'active') RETURNING id INTO v_pb;

    -- ---------- T1 top-up credits exactly once ----------
    v_topup := public.create_wallet_topup(c_cust, 100, 'orange_money', '076000000', 'key-topup-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 100, 'pmc-test-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 100, 'pmc-test-1');
    SELECT balance INTO v_bal FROM public.wallets WHERE user_id = c_cust;
    ASSERT v_bal = 100, 'T1 balance after duplicate settle should be 100, got ' || v_bal;
    -- same idempotency key returns the same top-up
    v_res := public.create_wallet_topup(c_cust, 100, 'orange_money', '076000000', 'key-topup-1');
    ASSERT (v_res->>'id') = (v_topup->>'id') AND (v_res->>'idempotent_replay')::boolean, 'T1 topup idempotency';
    -- wrong amount from provider is refused
    v_topup := public.create_wallet_topup(c_cust, 50, 'orange_money', '076000000', 'key-topup-2');
    BEGIN
        PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 5000, 'pmc-test-2');
        RAISE EXCEPTION 'T1 amount mismatch was accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'expired', NULL, 'pmc-test-2');
    SELECT balance INTO v_bal FROM public.wallets WHERE user_id = c_cust;
    ASSERT v_bal = 100, 'T1 expired top-up must not credit';
    v_n := v_n + 1;

    -- cart: 2 x rice (80.00) from A, 2 x oil (31.00) from B = 111.00
    INSERT INTO public.carts (customer_id) VALUES (c_cust) RETURNING id INTO v_cart;
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price)
    VALUES (v_cart, v_pa, v_shop_a, 2, 1.00), (v_cart, v_pb, v_shop_b, 2, 1.00);  -- client prices are ignored

    -- ---------- T2 insufficient balance rolls back everything ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.wallet_checkout('checkout-key-0001');
        RAISE EXCEPTION 'T2 checkout above balance was accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
    ASSERT (SELECT stock_quantity FROM public.products WHERE id = v_pa) = 10, 'T2 stock must be untouched';
    ASSERT (SELECT count(*) FROM public.cart_items WHERE cart_id = v_cart) = 2, 'T2 cart must be untouched';
    ASSERT NOT EXISTS (SELECT 1 FROM public.customer_orders WHERE customer_id = c_cust), 'T2 no order may exist';
    v_n := v_n + 1;

    -- ---------- T3 promo + checkout ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_va, 'role', 'authenticated')::text, true);
    v_res := public.vendor_save_promotion(NULL, 'rice10', '10% off rice', 'percentage', 10, 50, NULL, now() - interval '1 minute',
        now() + interval '7 days', 100, 1, true);
    v_promo := (v_res->>'promotion_id')::uuid;
    ASSERT v_res->>'code' = 'RICE10', 'T3 code should be upper-cased';

    PERFORM set_config('request.jwt.claims', '{}', true);
    v_topup := public.create_wallet_topup(c_cust, 20, 'orange_money', '076000000', 'key-topup-3');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 20, 'pmc-test-3');  -- balance 120

    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.preview_promo_code('Rice10');
    ASSERT (v_res->>'valid')::boolean AND (v_res->>'discount_amount')::numeric = 8.00, 'T3 preview ' || v_res::text;
    BEGIN
        PERFORM public.wallet_checkout('checkout-key-0002', NULL, NULL, ARRAY['NOPE99']);
        RAISE EXCEPTION 'T3 unknown promo code was accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;

    v_res := public.wallet_checkout('checkout-key-0003', NULL, 'Call on arrival', ARRAY['rice10']);
    v_order := (v_res->>'customer_order_id')::uuid;
    -- A: 80 - 8 = 72 ; B: 31 ; total 103 ; balance 120 - 103 = 17
    ASSERT (v_res->>'total')::numeric = 103.00, 'T3 total ' || v_res::text;
    ASSERT (v_res->>'wallet_balance')::numeric = 17.00, 'T3 balance ' || v_res::text;
    SELECT id INTO v_vo_a FROM public.vendor_orders WHERE customer_order_id = v_order AND vendor_id = v_shop_a;
    SELECT id INTO v_vo_b FROM public.vendor_orders WHERE customer_order_id = v_order AND vendor_id = v_shop_b;
    ASSERT (SELECT subtotal = 72 AND gross_subtotal = 80 AND discount_amount = 8 AND commission_amount = 3.60
                   AND vendor_payout = 68.40 AND escrow_status = 'held' AND status = 'confirmed'
              FROM public.vendor_orders WHERE id = v_vo_a), 'T3 vendor order A amounts';
    ASSERT (SELECT commission_amount = 1.55 AND vendor_payout = 29.45 FROM public.vendor_orders WHERE id = v_vo_b), 'T3 vendor order B amounts';
    ASSERT (SELECT stock_quantity FROM public.products WHERE id = v_pa) = 8, 'T3 stock A';
    ASSERT (SELECT count(*) FROM public.delivery_codes WHERE vendor_order_id IN (v_vo_a, v_vo_b)) = 2, 'T3 two codes';
    ASSERT (SELECT used_count FROM public.promotions WHERE id = v_promo) = 1, 'T3 promo used';
    ASSERT NOT EXISTS (SELECT 1 FROM public.cart_items WHERE cart_id = v_cart), 'T3 cart cleared';
    ASSERT NOT EXISTS (SELECT 1 FROM public.vendor_earnings_ledger WHERE vendor_order_id IN (v_vo_a, v_vo_b)),
        'T3 vendors must NOT be credited at payment';
    v_n := v_n + 1;

    -- ---------- T4 double tap returns the same order ----------
    v_res2 := public.wallet_checkout('checkout-key-0003', NULL, NULL, ARRAY['rice10']);
    ASSERT v_res2->>'customer_order_id' = v_order::text AND (v_res2->>'idempotent_replay')::boolean, 'T4 replay';
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 17, 'T4 no second charge';
    v_n := v_n + 1;

    -- ---------- T5 promo once per customer ----------
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_pa, v_shop_a, 2, 40);
    BEGIN
        PERFORM public.wallet_checkout('checkout-key-0004', NULL, NULL, ARRAY['RICE10']);
        RAISE EXCEPTION 'T5 promo reused';
    EXCEPTION WHEN check_violation THEN NULL; END;
    DELETE FROM public.cart_items WHERE cart_id = v_cart;
    v_n := v_n + 1;

    -- ---------- T6 vendor can't skip the code ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_va, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.vendor_update_order_status(v_vo_a, 'delivered');
        RAISE EXCEPTION 'T6 delivered without code';
    EXCEPTION WHEN check_violation THEN NULL; END;
    -- the other shop can't touch it
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_vb, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.vendor_confirm_delivery(v_vo_a, '000000');
        RAISE EXCEPTION 'T6 other shop confirmed delivery';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    v_n := v_n + 1;

    -- ---------- T7 wrong codes lock; right code then releases ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_va, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_update_order_status(v_vo_a, 'shipped');
    SELECT code INTO v_code FROM public.delivery_codes WHERE vendor_order_id = v_vo_a;
    FOR i IN 1..4 LOOP
        v_res := public.vendor_confirm_delivery(v_vo_a, CASE WHEN v_code = '111111' THEN '222222' ELSE '111111' END);
        ASSERT NOT (v_res->>'success')::boolean, 'T7 wrong code accepted';
    END LOOP;
    v_res := public.vendor_confirm_delivery(v_vo_a, CASE WHEN v_code = '111111' THEN '222222' ELSE '111111' END);
    ASSERT (v_res->>'locked')::boolean, 'T7 should lock after 5 wrong codes ' || v_res::text;
    BEGIN
        PERFORM public.vendor_confirm_delivery(v_vo_a, v_code);
        RAISE EXCEPTION 'T7 code accepted while locked';
    EXCEPTION WHEN check_violation THEN NULL; END;
    UPDATE public.vendor_orders SET code_locked_until = now() - interval '1 second' WHERE id = v_vo_a;
    v_res := public.vendor_confirm_delivery(v_vo_a, v_code);
    ASSERT (v_res->>'success')::boolean, 'T7 right code rejected ' || v_res::text;
    ASSERT (SELECT status = 'delivered' AND escrow_status = 'released' FROM public.vendor_orders WHERE id = v_vo_a), 'T7 released';
    ASSERT (SELECT net_amount FROM public.vendor_earnings_ledger WHERE vendor_order_id = v_vo_a) = 68.40, 'T7 vendor credit';
    ASSERT (SELECT amount FROM public.platform_ledger WHERE vendor_order_id = v_vo_a) = 3.60, 'T7 commission';
    ASSERT NOT EXISTS (SELECT 1 FROM public.delivery_codes WHERE vendor_order_id = v_vo_a), 'T7 code deleted';
    v_res := public.vendor_get_payout_summary(v_shop_a);
    ASSERT (v_res->>'available_balance')::numeric = 68.40, 'T7 vendor available ' || v_res::text;
    v_n := v_n + 1;

    -- ---------- T8 delivered orders can't be refunded or re-released ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.customer_cancel_vendor_order(v_vo_a, 'changed my mind');
        RAISE EXCEPTION 'T8 refund after delivery';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_va, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.vendor_confirm_delivery(v_vo_a, v_code);
        RAISE EXCEPTION 'T8 second release';
    EXCEPTION WHEN check_violation THEN NULL; END;
    v_n := v_n + 1;

    -- ---------- T9 cancel after dispatch -> request -> decline -> admin refund ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_vb, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_update_order_status(v_vo_b, 'shipped');
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.customer_cancel_vendor_order(v_vo_b, 'Ordered the wrong size');
    ASSERT v_res->>'mode' = 'request', 'T9 should need shop approval ' || v_res::text;
    SELECT id INTO v_req FROM public.refund_requests WHERE vendor_order_id = v_vo_b AND status = 'pending';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_vb, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.vendor_confirm_delivery(v_vo_b, '123456');
        RAISE EXCEPTION 'T9 delivery allowed during open request';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM public.vendor_respond_refund_request(v_req, false, 'Already handed to rider');
    ASSERT (SELECT status FROM public.refund_requests WHERE id = v_req) = 'escalated', 'T9 escalated';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.admin_resolve_refund_request(v_req, 'refund', 'customer decides');
        RAISE EXCEPTION 'T9 customer resolved own case';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    PERFORM public.admin_resolve_refund_request(v_req, 'refund', 'Customer reported wrong size before delivery');
    ASSERT (SELECT status = 'cancelled' AND escrow_status = 'refunded' FROM public.vendor_orders WHERE id = v_vo_b), 'T9 refunded';
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 48.00, 'T9 wallet 17 + 31';
    ASSERT (SELECT stock_quantity FROM public.products WHERE id = v_pb) = 5, 'T9 stock restored';
    ASSERT (SELECT status FROM public.customer_orders WHERE id = v_order) = 'fulfilled', 'T9 order fulfilled (A delivered, B cancelled)';
    -- refund can't happen twice
    BEGIN
        PERFORM public.admin_resolve_refund_request(v_req, 'refund', 'again');
        RAISE EXCEPTION 'T9 second refund';
    EXCEPTION WHEN no_data_found THEN NULL; END;
    v_n := v_n + 1;

    -- ---------- T10 instant cancel before dispatch + promo released ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_pb, v_shop_b, 1, 15.50);
    v_res := public.wallet_checkout('checkout-key-0005');
    SELECT id INTO v_vo_b FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid;
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 32.50, 'T10 paid 15.50';
    v_res := public.customer_cancel_vendor_order(v_vo_b, 'Found it cheaper');
    ASSERT v_res->>'mode' = 'instant', 'T10 instant ' || v_res::text;
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 48.00, 'T10 refunded';
    ASSERT (SELECT payment_status FROM public.customer_orders WHERE id = (SELECT customer_order_id FROM public.vendor_orders WHERE id = v_vo_b)) = 'refunded', 'T10 order refunded';
    v_n := v_n + 1;

    -- ---------- T11 auto-cancel after 72 hours ----------
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_pb, v_shop_b, 1, 15.50);
    v_res := public.wallet_checkout('checkout-key-0006');
    UPDATE public.vendor_orders SET created_at = now() - interval '73 hours' WHERE customer_order_id = (v_res->>'customer_order_id')::uuid;
    PERFORM set_config('request.jwt.claims', '{}', true);
    v_res := public.auto_cancel_stale_vendor_orders();
    ASSERT (v_res->>'cancelled')::int >= 1, 'T11 auto-cancel';
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 48.00, 'T11 refunded';
    v_n := v_n + 1;

    -- ---------- T12 withdrawal holds money; rejection returns it ----------
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.request_wallet_withdrawal(500, 'orange_money', '076000000');
        RAISE EXCEPTION 'T12 overdraw';
    EXCEPTION WHEN check_violation THEN NULL; END;
    v_res := public.request_wallet_withdrawal(20, 'orange_money', '076 000 000');
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 28.00, 'T12 held';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    PERFORM public.admin_reject_wallet_withdrawal((v_res->>'withdrawal_id')::uuid, 'Number name mismatch');
    PERFORM public.admin_reject_wallet_withdrawal((v_res->>'withdrawal_id')::uuid, 'again');  -- idempotent
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust) = 48.00, 'T12 returned once';
    v_n := v_n + 1;

    -- ---------- T13 the books balance ----------
    v_res := public.admin_get_finance_overview();
    ASSERT (v_res->>'unexplained_difference')::numeric = 0, 'T13 books do not balance: ' || v_res::text;
    ASSERT (v_res->>'platform_commission')::numeric - v_base_comm = 3.60, 'T13 commission ' || v_res::text;
    v_n := v_n + 1;

    -- ---------- T14 ledgers are append-only ----------
    BEGIN
        UPDATE public.wallet_transactions SET amount = 1000 WHERE user_id = c_cust;
        RAISE EXCEPTION 'T14 ledger edited';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
        UPDATE public.wallets SET balance = -1 WHERE user_id = c_cust;
        RAISE EXCEPTION 'T14 negative balance';
    EXCEPTION WHEN check_violation THEN NULL; END;
    -- the cached balance equals the ledger
    ASSERT (SELECT balance FROM public.wallets WHERE user_id = c_cust)
         = (SELECT sum(amount) FROM public.wallet_transactions WHERE user_id = c_cust), 'T14 balance != ledger';
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL WALLET TESTS PASSED (%)', v_n;
END
$test$;
