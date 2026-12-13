-- ============================================================
-- Google sign-in: finish setting up after the first sign-in
--
-- Email sign-ups choose "buy" or "sell" on the form, so their account is
-- complete at once. A first Google sign-in only gives us name, email and
-- photo: the account starts as an unfinished customer account and the app
-- shows "Finish setting up" (buy or sell, phone, shop details) before
-- anything else. complete_signup() can be used once per account.
-- ============================================================

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS signup_completed_at timestamptz;
-- Every account that exists today is already set up.
UPDATE public.profiles SET signup_completed_at = COALESCE(created_at, now()) WHERE signup_completed_at IS NULL;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_meta   jsonb := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
    v_shop   text := NULLIF(btrim(v_meta ->> 'shop_name'), '');
    -- Our sign-up form always sends account_type; Google/OAuth sign-ins don't.
    v_form   boolean := v_meta ? 'account_type';
    v_seller boolean := lower(COALESCE(v_meta ->> 'account_type', '')) = 'vendor' AND v_shop IS NOT NULL;
    v_phone  text := NULLIF(left(btrim(COALESCE(v_meta ->> 'phone', '')), 30), '');
    v_name   text := left(btrim(COALESCE(NULLIF(v_meta ->> 'full_name', ''), NULLIF(v_meta ->> 'name', ''), '')), 120);
    v_photo  text := COALESCE(NULLIF(v_meta ->> 'avatar_url', ''), NULLIF(v_meta ->> 'picture', ''));
BEGIN
    INSERT INTO public.profiles (id, full_name, avatar_url, phone, role, signup_completed_at)
    VALUES (NEW.id, v_name, v_photo, v_phone,
            CASE WHEN v_seller THEN 'vendor' ELSE 'customer' END,
            CASE WHEN v_form THEN now() END)
    ON CONFLICT (id) DO NOTHING;

    IF v_seller THEN
        PERFORM public._create_pending_shop(NEW.id, v_shop, v_meta ->> 'shop_description', v_meta ->> 'shop_location', v_phone, NEW.email);
    END IF;
    RETURN NEW;
END;
$$;

-- A pending shop for a new shop account (never blocks the sign-up).
CREATE OR REPLACE FUNCTION public._create_pending_shop(
    p_user_id uuid, p_shop_name text, p_description text, p_location text, p_phone text, p_email text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_shop   text := left(btrim(p_shop_name), 80);
    v_slug   text;
    v_vendor uuid;
BEGIN
    v_slug := trim(both '-' FROM lower(regexp_replace(left(v_shop, 60), '[^a-zA-Z0-9]+', '-', 'g')));
    IF v_slug = '' THEN v_slug := 'shop'; END IF;
    v_slug := v_slug || '-' || substr(replace(p_user_id::text, '-', ''), 1, 6);

    INSERT INTO public.vendors (profile_id, shop_name, slug, description, location, phone, email, status, commission_rate)
    VALUES (p_user_id, v_shop, v_slug,
            NULLIF(left(btrim(COALESCE(p_description, '')), 1000), ''),
            COALESCE(NULLIF(left(btrim(COALESCE(p_location, '')), 120), ''), 'Freetown, Sierra Leone'),
            p_phone, p_email, 'pending', 0.05)
    ON CONFLICT (profile_id) DO NOTHING
    RETURNING id INTO v_vendor;

    IF v_vendor IS NOT NULL THEN
        PERFORM public._notify(p.id, 'system', 'New shop sign-up',
            'Shop "' || v_shop || '" signed up and is waiting for your approval.',
            jsonb_build_object('vendor_id', v_vendor, 'shop_name', v_shop))
          FROM public.profiles p WHERE p.role = 'admin';
    END IF;
    RETURN v_vendor;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'could not create shop for %: %', p_user_id, SQLERRM;
    RETURN NULL;
END;
$$;

-- "Finish setting up" after a first Google sign-in. Once only.
CREATE OR REPLACE FUNCTION public.complete_signup(
    p_account_type text, p_full_name text, p_phone text,
    p_shop_name text DEFAULT NULL, p_shop_description text DEFAULT NULL, p_shop_location text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid    uuid := auth.uid();
    v_prof   public.profiles%ROWTYPE;
    v_name   text := left(btrim(COALESCE(p_full_name, '')), 120);
    v_phone  text := NULLIF(regexp_replace(COALESCE(p_phone, ''), '[^0-9+]', '', 'g'), '');
    v_seller boolean := lower(COALESCE(p_account_type, '')) = 'vendor';
    v_email  text;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    SELECT * INTO v_prof FROM public.profiles WHERE id = v_uid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Account not found' USING ERRCODE = 'no_data_found'; END IF;
    IF v_prof.signup_completed_at IS NOT NULL THEN
        RAISE EXCEPTION 'Your account is already set up.' USING ERRCODE = 'check_violation';
    END IF;
    IF lower(COALESCE(p_account_type, '')) NOT IN ('customer', 'vendor') THEN
        RAISE EXCEPTION 'Choose whether you want to buy or sell' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF length(v_name) < 2 THEN
        RAISE EXCEPTION 'Enter your full name' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF v_phone IS NOT NULL AND v_phone !~ '^(\+?232|0)?[23789][0-9]{7}$' THEN
        RAISE EXCEPTION 'Enter a valid Sierra Leone phone number' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF v_seller THEN
        IF v_phone IS NULL THEN
            RAISE EXCEPTION 'Shops need a phone number' USING ERRCODE = 'invalid_parameter_value';
        END IF;
        IF length(btrim(COALESCE(p_shop_name, ''))) < 2 THEN
            RAISE EXCEPTION 'Enter your shop name' USING ERRCODE = 'invalid_parameter_value';
        END IF;
        -- Customer and shop accounts are separate: an account that has
        -- already shopped can't turn into a shop.
        IF EXISTS (SELECT 1 FROM public.customer_orders WHERE customer_id = v_uid)
           OR EXISTS (SELECT 1 FROM public.wallet_transactions WHERE user_id = v_uid) THEN
            RAISE EXCEPTION 'This account has already been used to shop. Open your shop with a different Google account or email.'
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    UPDATE public.profiles
       SET full_name = v_name,
           phone = COALESCE(v_phone, phone),
           role = CASE WHEN v_seller THEN 'vendor' ELSE 'customer' END,
           signup_completed_at = now(),
           updated_at = now()
     WHERE id = v_uid;

    IF v_seller THEN
        SELECT email INTO v_email FROM auth.users WHERE id = v_uid;
        PERFORM public._create_pending_shop(v_uid, p_shop_name, p_shop_description, p_shop_location, v_phone, v_email);
    END IF;
    RETURN jsonb_build_object('success', true, 'role', CASE WHEN v_seller THEN 'vendor' ELSE 'customer' END);
END;
$$;

REVOKE ALL ON FUNCTION public._create_pending_shop(uuid, text, text, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.complete_signup(text, text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_signup(text, text, text, text, text, text) TO authenticated;
