-- Google sign-in "finish setting up" (migration 037).
-- Ends with "ALL GOOGLE SIGNIN TESTS PASSED (n)" and rolls everything back.
DO $test$
DECLARE
    g_cust uuid := gen_random_uuid(); g_shop uuid := gen_random_uuid(); g_used uuid := gen_random_uuid();
    e_form uuid := gen_random_uuid(); v_n int := 0; v_res jsonb; v_topup jsonb;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);

    -- G1 a first Google sign-in is an unfinished customer with Google's name and photo
    INSERT INTO auth.users (id, email, aud, role, raw_user_meta_data) VALUES
        (g_cust, 'g-c@gmail.test', 'authenticated', 'authenticated',
         '{"name": "Mariama Bangura", "picture": "https://lh3.googleusercontent.com/a/x", "email": "g-c@gmail.test"}'),
        (g_shop, 'g-s@gmail.test', 'authenticated', 'authenticated', '{"name": "Sorie Koroma"}'),
        (g_used, 'g-u@gmail.test', 'authenticated', 'authenticated', '{"name": "Used Account"}'),
        (e_form, 'e-f@example.test', 'authenticated', 'authenticated', '{"full_name": "Form User", "account_type": "customer"}');
    ASSERT (SELECT role = 'customer' AND signup_completed_at IS NULL AND full_name = 'Mariama Bangura'
                   AND avatar_url LIKE 'https://lh3.%' FROM public.profiles WHERE id = g_cust), 'G1 google profile';
    ASSERT (SELECT signup_completed_at IS NOT NULL FROM public.profiles WHERE id = e_form), 'G1 form sign-up complete';
    ASSERT NOT EXISTS (SELECT 1 FROM public.profiles p JOIN auth.users u ON u.id = p.id
                        WHERE p.signup_completed_at IS NULL AND u.created_at < now() - interval '1 minute'), 'G1 existing accounts complete';
    v_n := v_n + 1;

    -- G2 finishing as a customer (phone optional), once only
    PERFORM set_config('request.jwt.claims', json_build_object('sub', g_cust, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.complete_signup('admin', 'Mariama Bangura', NULL); RAISE EXCEPTION 'G2 admin accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    BEGIN PERFORM public.complete_signup('customer', 'Mariama', '12345'); RAISE EXCEPTION 'G2 bad phone accepted';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    v_res := public.complete_signup('customer', '  Mariama Bangura ', '076 555 111');
    ASSERT v_res->>'role' = 'customer', 'G2 result';
    ASSERT (SELECT role = 'customer' AND signup_completed_at IS NOT NULL AND phone = '076555111' AND full_name = 'Mariama Bangura'
              FROM public.profiles WHERE id = g_cust), 'G2 profile';
    BEGIN PERFORM public.complete_signup('vendor', 'Mariama', '076555111', 'Late Shop'); RAISE EXCEPTION 'G2 changed type after setup';
    EXCEPTION WHEN check_violation THEN NULL; END;
    v_n := v_n + 1;

    -- G3 finishing as a shop: phone and shop name required; pending shop created
    PERFORM set_config('request.jwt.claims', json_build_object('sub', g_shop, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.complete_signup('vendor', 'Sorie Koroma', NULL, 'Koroma Fabrics'); RAISE EXCEPTION 'G3 shop without phone';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    BEGIN PERFORM public.complete_signup('vendor', 'Sorie Koroma', '077123456', ' '); RAISE EXCEPTION 'G3 shop without name';
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
    v_res := public.complete_signup('vendor', 'Sorie Koroma', '077123456', 'Koroma Fabrics', 'Lappa and ankara', 'Bo');
    ASSERT v_res->>'role' = 'vendor', 'G3 result';
    ASSERT (SELECT role FROM public.profiles WHERE id = g_shop) = 'vendor', 'G3 role';
    ASSERT (SELECT status = 'pending' AND commission_rate = 0.05 AND shop_name = 'Koroma Fabrics' AND location = 'Bo'
                   AND phone = '077123456' AND email = 'g-s@gmail.test'
              FROM public.vendors WHERE profile_id = g_shop), 'G3 pending shop';
    v_n := v_n + 1;

    -- G4 an unfinished account that already shopped can't become a shop
    v_topup := public.create_wallet_topup(g_used, 10, 'orange_money', NULL, 'g-used-1');
    PERFORM public.settle_wallet_topup((v_topup->>'id')::uuid, 'succeeded', 10, 'pmc-g-1');
    PERFORM set_config('request.jwt.claims', json_build_object('sub', g_used, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.complete_signup('vendor', 'Used Account', '076000111', 'Used Shop'); RAISE EXCEPTION 'G4 used account became a shop';
    EXCEPTION WHEN check_violation THEN NULL; END;
    PERFORM public.complete_signup('customer', 'Used Account', NULL);
    v_n := v_n + 1;

    -- G5 the user can't set themselves complete or change type directly
    PERFORM set_config('request.jwt.claims', json_build_object('sub', g_cust, 'role', 'authenticated')::text, true);
    PERFORM set_config('role', 'authenticated', true);
    BEGIN
        UPDATE public.profiles SET role = 'vendor' WHERE id = g_cust;
        EXECUTE 'RESET ROLE';
        RAISE EXCEPTION 'G5 role changed directly';
    EXCEPTION WHEN insufficient_privilege THEN EXECUTE 'RESET ROLE';
    END;
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL GOOGLE SIGNIN TESTS PASSED (%)', v_n;
END;
$test$;
