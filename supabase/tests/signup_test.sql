-- Sign-up as customer or shop (migration 035).
-- Ends with "ALL SIGNUP TESTS PASSED (n)" and rolls everything back.
DO $test$
DECLARE
    c_cust uuid := gen_random_uuid(); c_shop uuid := gen_random_uuid(); c_fake uuid := gen_random_uuid();
    c_noshop uuid := gen_random_uuid(); c_direct uuid := gen_random_uuid();
    v_n int := 0; v_status text; v_rate numeric;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);

    -- S1 default sign-up is a customer; phone is saved
    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data) VALUES
        (c_cust, 'su-c@example.test', 'authenticated', 'authenticated', '{"full_name": "Fatmata Sesay", "phone": "076111222"}');
    ASSERT (SELECT role FROM public.profiles WHERE id = c_cust) = 'customer', 'S1 role';
    ASSERT (SELECT phone FROM public.profiles WHERE id = c_cust) = '076111222', 'S1 phone';
    ASSERT NOT EXISTS (SELECT 1 FROM public.vendors WHERE profile_id = c_cust), 'S1 no shop';
    v_n := v_n + 1;

    -- S2 shop sign-up: vendor role + pending shop + admins told
    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data) VALUES
        (c_shop, 'su-s@example.test', 'authenticated', 'authenticated',
         '{"full_name": "Ibrahim Conteh", "phone": "077333444", "account_type": "vendor", "shop_name": "Conteh Phones & Accessories",
           "shop_description": "Phones, chargers, cases", "shop_location": "Lumley, Freetown"}');
    ASSERT (SELECT role FROM public.profiles WHERE id = c_shop) = 'vendor', 'S2 role';
    SELECT status, commission_rate INTO v_status, v_rate FROM public.vendors WHERE profile_id = c_shop;
    ASSERT v_status = 'pending' AND v_rate = 0.05, 'S2 shop ' || COALESCE(v_status, 'missing');
    ASSERT (SELECT shop_name = 'Conteh Phones & Accessories' AND location = 'Lumley, Freetown' AND phone = '077333444'
                   AND email = 'su-s@example.test' AND slug LIKE 'conteh-phones-accessories-%'
              FROM public.vendors WHERE profile_id = c_shop), 'S2 shop details';
    v_n := v_n + 1;

    -- S3 metadata can never make an admin; a "shop" without a shop name is a customer
    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data) VALUES
        (c_fake, 'su-f@example.test', 'authenticated', 'authenticated', '{"account_type": "admin", "role": "admin"}'),
        (c_noshop, 'su-n@example.test', 'authenticated', 'authenticated', '{"account_type": "vendor", "shop_name": "   "}');
    ASSERT (SELECT role FROM public.profiles WHERE id = c_fake) = 'customer', 'S3 fake admin';
    ASSERT (SELECT role FROM public.profiles WHERE id = c_noshop) = 'customer', 'S3 nameless shop';
    v_n := v_n + 1;

    -- S4 a pending shop can't sell, chat or activate itself
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_shop, 'role', 'authenticated')::text, true);
    BEGIN
        PERFORM public.vendor_save_product((SELECT id FROM public.vendors WHERE profile_id = c_shop), NULL, 'Phone', NULL, 100, NULL, NULL, 1, NULL, NULL, 'active', NULL);
        RAISE EXCEPTION 'S4 pending shop saved a product';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE 'S4%' THEN RAISE; END IF;
    END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_cust, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.start_shop_conversation((SELECT id FROM public.vendors WHERE profile_id = c_shop)); RAISE EXCEPTION 'S4 chat with pending shop';
    EXCEPTION WHEN no_data_found THEN NULL; END;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_shop, 'role', 'authenticated')::text, true);
    PERFORM set_config('role', 'authenticated', true);
    BEGIN
        UPDATE public.vendors SET status = 'active' WHERE profile_id = c_shop;
        EXECUTE 'RESET ROLE';
        RAISE EXCEPTION 'S4 shop activated itself';
    EXCEPTION WHEN insufficient_privilege THEN EXECUTE 'RESET ROLE';
    END;
    v_n := v_n + 1;

    -- S5 a shop row created directly is forced to pending at 5%
    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data) VALUES (c_direct, 'su-d@example.test', 'authenticated', 'authenticated', '{}');
    UPDATE public.profiles SET role = 'vendor' WHERE id = c_direct;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_direct, 'role', 'authenticated')::text, true);
    PERFORM set_config('role', 'authenticated', true);
    INSERT INTO public.vendors (profile_id, shop_name, slug, status, commission_rate)
    VALUES (c_direct, 'Sneaky', 'sneaky-' || substr(c_direct::text, 1, 6), 'active', 0);
    EXECUTE 'RESET ROLE';
    SELECT status, commission_rate INTO v_status, v_rate FROM public.vendors WHERE profile_id = c_direct;
    ASSERT v_status = 'pending' AND v_rate = 0.05, 'S5 direct insert ' || v_status || ' ' || v_rate;
    v_n := v_n + 1;

    -- S6 approval still works and keeps the role
    PERFORM set_config('request.jwt.claims', json_build_object('sub', (SELECT id FROM public.profiles WHERE role = 'admin' LIMIT 1), 'role', 'authenticated')::text, true);
    PERFORM public.admin_update_vendor_status((SELECT id FROM public.vendors WHERE profile_id = c_shop), 'active');
    ASSERT (SELECT status FROM public.vendors WHERE profile_id = c_shop) = 'active'
       AND (SELECT role FROM public.profiles WHERE id = c_shop) = 'vendor', 'S6 approved';
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL SIGNUP TESTS PASSED (%)', v_n;
END;
$test$;
