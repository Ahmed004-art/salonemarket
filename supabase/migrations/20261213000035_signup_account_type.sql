-- ============================================================
-- Choose "customer" or "shop" when signing up
--
-- The sign-up form sends user metadata:
--   account_type      'customer' (default) or 'vendor'
--   full_name, phone
--   shop_name, shop_description, shop_location   (shops only)
-- A shop sign-up gets role 'vendor' and a PENDING shop straight away, so
-- it lands in the shop dashboard ("under review") instead of applying
-- later. Selling still needs SaloneMarket's approval: every shop-side
-- function that matters (products, chat, checkout) requires an active shop.
-- Metadata can never grant 'admin'.
-- ============================================================

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_meta   jsonb := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
    v_shop   text := NULLIF(btrim(v_meta ->> 'shop_name'), '');
    v_seller boolean := lower(COALESCE(v_meta ->> 'account_type', '')) = 'vendor' AND v_shop IS NOT NULL;
    v_phone  text := NULLIF(left(btrim(COALESCE(v_meta ->> 'phone', '')), 30), '');
    v_slug   text;
    v_vendor uuid;
BEGIN
    INSERT INTO public.profiles (id, full_name, avatar_url, phone, role)
    VALUES (
        NEW.id,
        left(COALESCE(btrim(v_meta ->> 'full_name'), ''), 120),
        v_meta ->> 'avatar_url',
        v_phone,
        CASE WHEN v_seller THEN 'vendor' ELSE 'customer' END
    )
    ON CONFLICT (id) DO NOTHING;

    IF v_seller THEN
        -- Never block the sign-up itself: if the shop can't be created, the
        -- dashboard asks the owner to finish setting it up.
        BEGIN
            v_slug := trim(both '-' FROM lower(regexp_replace(left(v_shop, 60), '[^a-zA-Z0-9]+', '-', 'g')));
            IF v_slug = '' THEN v_slug := 'shop'; END IF;
            v_slug := v_slug || '-' || substr(replace(NEW.id::text, '-', ''), 1, 6);

            INSERT INTO public.vendors (profile_id, shop_name, slug, description, location, phone, email, status, commission_rate)
            VALUES (
                NEW.id,
                left(v_shop, 80),
                v_slug,
                NULLIF(left(btrim(COALESCE(v_meta ->> 'shop_description', '')), 1000), ''),
                COALESCE(NULLIF(left(btrim(COALESCE(v_meta ->> 'shop_location', '')), 120), ''), 'Freetown, Sierra Leone'),
                v_phone,
                NEW.email,
                'pending',
                0.05
            )
            ON CONFLICT (profile_id) DO NOTHING
            RETURNING id INTO v_vendor;

            IF v_vendor IS NOT NULL THEN
                PERFORM public._notify(p.id, 'system', 'New shop sign-up',
                    'Shop "' || left(v_shop, 80) || '" signed up and is waiting for your approval.',
                    jsonb_build_object('vendor_id', v_vendor, 'shop_name', left(v_shop, 80)))
                  FROM public.profiles p WHERE p.role = 'admin';
            END IF;
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'shop sign-up: could not create shop for %: %', NEW.id, SQLERRM;
        END;
    END IF;
    RETURN NEW;
END;
$$;

-- A shop row a user creates themselves always starts pending at the
-- standard commission (approval is SaloneMarket's decision). Updates were
-- already guarded by prevent_vendor_self_activation.
CREATE OR REPLACE FUNCTION public._vendor_insert_defaults()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_jwt_role text;
BEGIN
    BEGIN
        v_jwt_role := current_setting('request.jwt.claims', true)::jsonb ->> 'role';
    EXCEPTION WHEN OTHERS THEN
        v_jwt_role := NULL;
    END;
    -- Database functions (owned by postgres) and the service role may set
    -- any status; app users inserting directly may not.
    IF current_user IN ('postgres', 'supabase_admin') OR v_jwt_role = 'service_role' THEN
        RETURN NEW;
    END IF;
    NEW.status := 'pending';
    NEW.commission_rate := 0.05;
    NEW.suspended_with_account := false;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_vendor_insert_defaults ON public.vendors;
CREATE TRIGGER trg_vendor_insert_defaults BEFORE INSERT ON public.vendors
    FOR EACH ROW EXECUTE FUNCTION public._vendor_insert_defaults();

REVOKE ALL ON FUNCTION public._vendor_insert_defaults() FROM PUBLIC, anon, authenticated;
