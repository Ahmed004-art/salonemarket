-- Product photo rules (migration 029). Ends with "ALL GALLERY TESTS PASSED (n)".
DO $test$
DECLARE
    c_ven uuid := gen_random_uuid(); c_ven2 uuid := gen_random_uuid();
    v_shop uuid; v_prod uuid; base text; v_n int := 0;
BEGIN
    PERFORM set_config('request.jwt.claims', '{}', true);
    INSERT INTO auth.users (id, email, aud, role) VALUES (c_ven, 'gal-v@example.test', 'authenticated', 'authenticated'),
        (c_ven2, 'gal-v2@example.test', 'authenticated', 'authenticated');
    INSERT INTO public.profiles (id, full_name) VALUES (c_ven,'V'),(c_ven2,'V2') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven, 'Gal Shop', 'gal-' || substr(c_ven::text,1,6), 'active') RETURNING id INTO v_shop;
    INSERT INTO public.vendors (profile_id, shop_name, slug, status) VALUES (c_ven2, 'Gal Shop 2', 'gal2-' || substr(c_ven2::text,1,6), 'active');
    INSERT INTO public.products (vendor_id, name, slug, price, stock_quantity, status)
    VALUES (v_shop, 'Shoes', 'shoes-' || substr(v_shop::text,1,6), 100, 3, 'active') RETURNING id INTO v_prod;
    base := 'https://x.supabase.co/storage/v1/object/public/product-images/' || v_shop || '/';

    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven, 'role', 'authenticated')::text, true);
    PERFORM public.vendor_set_product_images(v_prod, ARRAY[base || 'b.jpg', base || 'a.jpg', base || 'b.jpg', '']);
    ASSERT (SELECT array_agg(url ORDER BY sort_order) FROM public.product_images WHERE product_id = v_prod) = ARRAY[base || 'b.jpg', base || 'a.jpg'], 'G1 order and dedupe';
    ASSERT (SELECT url FROM public.product_images WHERE product_id = v_prod AND is_primary) = base || 'b.jpg', 'G1 first is main';
    v_n := v_n + 1;

    BEGIN PERFORM public.vendor_set_product_images(v_prod, ARRAY[base||'1',base||'2',base||'3',base||'4',base||'5',base||'6']);
        RAISE EXCEPTION 'G2 six photos accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
    BEGIN PERFORM public.vendor_set_product_images(v_prod, ARRAY['https://evil.example/x.jpg']);
        RAISE EXCEPTION 'G2 outside URL accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
    v_n := v_n + 1;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', c_ven2, 'role', 'authenticated')::text, true);
    BEGIN PERFORM public.vendor_set_product_images(v_prod, ARRAY[base || 'a.jpg']);
        RAISE EXCEPTION 'G3 other shop changed photos';
    EXCEPTION WHEN no_data_found THEN NULL; END;
    v_n := v_n + 1;

    RAISE EXCEPTION 'ALL GALLERY TESTS PASSED (%)', v_n;
END
$test$;
