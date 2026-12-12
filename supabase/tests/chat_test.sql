-- In-app chat (migration 034).
-- Ends with "ALL CHAT TESTS PASSED (n)" and rolls everything back.
DO $test$
DECLARE
    c_admin uuid := gen_random_uuid(); c_cust uuid := gen_random_uuid(); c_other uuid := gen_random_uuid();
    c_ven uuid := gen_random_uuid(); c_ven2 uuid := gen_random_uuid();
    v_shop uuid; v_shop2 uuid; v_prod uuid; v_prod2 uuid; v_cart uuid; v_conv uuid; v_sup uuid;
    v_vo uuid; v_res jsonb; v_topup jsonb; v_req uuid; v_n int := 0; v_cnt int; v_list jsonb; i int;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role) VALUES
        (c_admin, 'ch-a@example.test', 'authenticated', 'authenticated'),
        (c_cust, 'ch-c@example.test', 'authenticated', 'authenticated'),
        (c_other, 'ch-o@example.test', 'authenticated', 'authenticated'),
        (c_ven, 'ch-v@example.test', 'authenticated', 'authenticated'),
        (c_ven2, 'ch-v2@example.test', 'authenticated', 'authenticated');
    INSERT INTO public.profiles (id, full_name) VALUES (c_admin,'A'),(c_cust,'Aminata'),(c_other,'O'),(c_ven,'V'),(c_ven2,'V2') ON CONFLICT (id) DO NOTHING;
    UPDATE public.profiles SET role = 'admin' WHERE id = c_admin;
    UPDATE public.profiles SET role = 'vendor' WHERE id IN (c_ven, c_ven2);
    UPDATE public.profiles SET full_name = 'Aminata', phone = '076555444' WHERE id = c_cust;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status, phone) VALUES (c_ven, 'Chat Shop', 'ch-' || substr(c_ven::text,1,6), 'active', '077000111') RETURNING id INTO v_shop;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven2, 'Other Shop', 'ch2-' || substr(c_ven2::text,1,6), 'active') RETURNING id INTO v_shop2;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop, 'Radio', 'radio-' || substr(v_shop::text,1,6), 80, 5, 'active') RETURNING id INTO v_prod;
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop2, 'Lamp', 'lamp-' || substr(v_shop2::text,1,6), 30, 5, 'active') RETURNING id INTO v_prod2;

    -- C1 only customers start shop chats; outsiders can't see them
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven2, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.start_shop_conversation(v_shop); RAISE EXCEPTION 'C1 shop started a chat';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_conv := public.start_shop_conversation(v_shop);
    ASSERT public.start_shop_conversation(v_shop) = v_conv, 'C1 same chat reused';
    ASSERT public.chat_role(v_conv) = 'customer', 'C1 customer role';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    ASSERT public.chat_role(v_conv) = 'shop', 'C1 shop role';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_other, 'role', 'authenticated')::text, true);
    ASSERT public.chat_role(v_conv) IS NULL, 'C1 outsider sees chat';
    BEGIN PERFORM public.send_message(v_conv, 'text', 'hi'); RAISE EXCEPTION 'C1 outsider sent';
    EXCEPTION WHEN no_data_found THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    ASSERT public.chat_role(v_conv) IS NULL, 'C1 admin sees a private chat';
    v_n := v_n + 1;

    -- C2 sending: retries don't duplicate; limits; warnings
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_res := public.send_message(v_conv, 'text', '  Do you have this in blue?  ', '{}', NULL, 'client-1');
    ASSERT v_res->>'body' = 'Do you have this in blue?' AND NOT (v_res->>'idempotent_replay')::boolean, 'C2 sent ' || v_res::text;
    v_res := public.send_message(v_conv, 'text', 'Do you have this in blue?', '{}', NULL, 'client-1');
    ASSERT (v_res->>'idempotent_replay')::boolean, 'C2 replay';
    ASSERT (SELECT count(*) FROM public.messages WHERE conversation_id = v_conv) = 1, 'C2 no duplicate';
    BEGIN PERFORM public.send_message(v_conv, 'text', '   '); RAISE EXCEPTION 'C2 empty sent';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    BEGIN PERFORM public.send_message(v_conv, 'text', repeat('a', 2001)); RAISE EXCEPTION 'C2 long sent';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    BEGIN PERFORM public.send_message(v_conv, 'order', 'fake'); RAISE EXCEPTION 'C2 forged system card';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    v_res := public.send_message(v_conv, 'text', 'call me on 076 123 456 instead');
    ASSERT (v_res->'meta'->>'warn')::boolean, 'C2 phone warning';
    v_res := public.send_message(v_conv, 'text', 'I will send Orange Money directly');
    ASSERT (v_res->'meta'->>'warn')::boolean, 'C2 payment warning';
    v_res := public.send_message(v_conv, 'text', 'I need 2 pieces, size 42');
    ASSERT v_res->'meta'->>'warn' IS NULL, 'C2 false warning';
    v_n := v_n + 1;

    -- C3 product cards come from the database, only this shop's products
    v_res := public.send_message(v_conv, 'product', NULL, jsonb_build_object('product_id', v_prod, 'name', 'FAKE', 'price', 1));
    ASSERT v_res->'meta'->>'name' = 'Radio' AND (v_res->'meta'->>'price')::numeric = 80, 'C3 product card ' || v_res::text;
    BEGIN PERFORM public.send_message(v_conv, 'product', NULL, jsonb_build_object('product_id', v_prod2)); RAISE EXCEPTION 'C3 other shop product';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    BEGIN PERFORM public.send_message(v_conv, 'image', NULL, '{}', v_conv || '/00000000-0000-0000-0000-000000000000.jpg'); RAISE EXCEPTION 'C3 image without upload';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    v_res := public.send_message(v_conv, 'location', NULL, '{"lat": 8.4840, "lng": -13.2299, "label": "Near the big mango tree"}');
    ASSERT (v_res->'meta'->>'lat')::numeric = 8.484, 'C3 location';
    v_n := v_n + 1;

    -- C4 unread counts and read state
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    v_list := public.my_conversations();
    ASSERT (v_list->0->>'unread')::int = 6 AND v_list->0->>'title' = 'Aminata' AND v_list->0->>'call_phone' IS NULL,
        'C4 shop inbox ' || (v_list->0)::text;
    PERFORM public.mark_conversation_read(v_conv);
    ASSERT (public.my_conversations()->0->>'unread')::int = 0, 'C4 read';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_list := public.my_conversations();
    ASSERT (v_list->0->>'unread')::int = 0 AND v_list->0->>'title' = 'Chat Shop' AND v_list->0->>'call_phone' = '077000111',
        'C4 customer inbox ' || (v_list->0)::text;
    ASSERT public.conversation_info(v_conv)->>'others_read_at' IS NOT NULL, 'C4 read ticks';
    v_n := v_n + 1;

    -- C5 a paid order and its status changes appear in the chat
    v_topup := public.create_wallet_topup(c_cust, 500, 'orange_money', NULL, 'ch-topup-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 500, 'pmc-ch-1');
    INSERT INTO public.carts (customer_id) VALUES (c_cust) RETURNING id INTO v_cart;
    INSERT INTO public.cart_items (cart_id, product_id, vendor_id, quantity, unit_price) VALUES (v_cart, v_prod, v_shop, 1, 80);
    v_res := public.wallet_checkout('ch-key-0001');
    SELECT id INTO v_vo FROM public.vendor_orders WHERE customer_order_id = (v_res->>'customer_order_id')::uuid;
    ASSERT EXISTS (SELECT 1 FROM public.messages WHERE conversation_id = v_conv AND kind = 'order' AND meta->>'event' = 'paid'
                   AND meta->>'vendor_order_id' = v_vo::text AND alert_roles = ARRAY['shop']), 'C5 paid card';
    ASSERT NOT EXISTS (SELECT 1 FROM public.messages m WHERE m.conversation_id = v_conv AND m.body ~ '[0-9]{6}'
                       AND m.body LIKE '%' || (SELECT code FROM public.delivery_codes WHERE vendor_order_id = v_vo) || '%'),
        'C5 delivery code leaked into chat';
    ASSERT jsonb_array_length(public.conversation_info(v_conv)->'active_orders') = 1, 'C5 active order';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    ASSERT public.my_conversations()->0->>'call_phone' = '076555444', 'C5 shop sees phone after an order';
    PERFORM public.vendor_update_order_status(v_vo, 'shipped');
    ASSERT EXISTS (SELECT 1 FROM public.messages WHERE conversation_id = v_conv AND meta->>'event' = 'shipped'), 'C5 shipped line';
    v_n := v_n + 1;

    -- C6 cancel request -> shop declines -> SaloneMarket joins and decides, all in the chat
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    PERFORM public.customer_cancel_vendor_order(v_vo, 'I found it cheaper');
    SELECT id INTO v_req FROM public.refund_requests WHERE vendor_order_id = v_vo;
    ASSERT EXISTS (SELECT 1 FROM public.messages WHERE conversation_id = v_conv AND kind = 'case'
                   AND meta->>'refund_request_id' = v_req::text AND meta->>'status' = 'pending'), 'C6 request card';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    ASSERT public.chat_role(v_conv) IS NULL, 'C6 admin before help';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_respond_refund_request(v_req, false, 'Already with the rider');
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    ASSERT public.chat_role(v_conv) = 'admin', 'C6 admin can help';
    v_res := public.send_message(v_conv, 'text', 'Hello both, SaloneMarket here. Checking now.');
    ASSERT v_res->>'sender_role' = 'admin', 'C6 admin message';
    PERFORM public.admin_resolve_refund_request(v_req, 'refund', 'Shop agreed on the phone');
    ASSERT EXISTS (SELECT 1 FROM public.messages WHERE conversation_id = v_conv AND kind = 'case' AND meta->>'status' = 'refunded'), 'C6 decision card';
    ASSERT EXISTS (SELECT 1 FROM public.messages WHERE conversation_id = v_conv AND meta->>'event' = 'cancelled'), 'C6 cancelled line';
    v_n := v_n + 1;

    -- C7 support chat
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_other, 'role', 'authenticated')::text, true);
    v_sup := public.start_support_conversation();
    ASSERT public.start_support_conversation() = v_sup, 'C7 one support chat';
    ASSERT (SELECT count(*) FROM public.messages WHERE conversation_id = v_sup AND sender_role = 'system') = 1, 'C7 welcome';
    PERFORM public.send_message(v_sup, 'text', 'How do I withdraw?');
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    ASSERT public.chat_role(v_sup) = 'admin', 'C7 admin answers support';
    BEGIN PERFORM public.start_support_conversation(); RAISE EXCEPTION 'C7 admin opened support chat';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    ASSERT public.chat_role(v_sup) IS NULL, 'C7 others see support chat';
    v_n := v_n + 1;

    -- C8 reporting opens a chat to SaloneMarket
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    v_conv := public.start_shop_conversation(v_shop2);
    PERFORM public.send_message(v_conv, 'text', 'hello');
    PERFORM public.report_conversation(v_conv, 'Asked me to pay outside the app');
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_admin, 'role', 'authenticated')::text, true);
    ASSERT public.chat_role(v_conv) = 'admin', 'C8 reported chat visible to admin';
    v_n := v_n + 1;

    -- C9 rate limit
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    SELECT count(*) INTO v_cnt FROM public.messages WHERE sender_id = c_cust AND created_at > now() - interval '1 minute';
    FOR i IN 1 .. (20 - v_cnt) LOOP PERFORM public.send_message(v_conv, 'text', 'msg ' || i); END LOOP;
    BEGIN PERFORM public.send_message(v_conv, 'text', 'one too many'); RAISE EXCEPTION 'C9 rate limit not applied';
    EXCEPTION WHEN check_violation THEN NULL; END;
    v_n := v_n + 1;

    -- C10 table access goes through the rules (as the API would)
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_other, 'role', 'authenticated')::text, true);
    PERFORM set_config('role', 'authenticated', true);
    SELECT count(*) INTO v_cnt FROM public.messages WHERE conversation_id = v_conv;
    EXECUTE 'RESET ROLE';
    ASSERT v_cnt = 0, 'C10 outsider read messages through the API';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    PERFORM set_config('role', 'authenticated', true);
    SELECT count(*) INTO v_cnt FROM public.messages WHERE conversation_id = v_conv;
    EXECUTE 'RESET ROLE';
    ASSERT v_cnt > 0, 'C10 member reads messages';
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL CHAT TESTS PASSED (%)', v_n;
END;
$test$;
