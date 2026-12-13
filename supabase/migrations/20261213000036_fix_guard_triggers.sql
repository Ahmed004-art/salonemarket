-- ============================================================
-- SECURITY FIX: guard triggers that never blocked anyone
--
-- prevent_role_escalation (profiles) and prevent_vendor_self_activation
-- (vendors) were SECURITY DEFINER and let `current_user = 'postgres'`
-- through. Inside a SECURITY DEFINER function current_user is the
-- function owner (postgres), so EVERY caller passed: any signed-in user
-- could PATCH their own profile to role 'admin' (verified on live,
-- rolled back), un-suspend themselves, or a shop could change its own
-- status/commission.
--
-- Guards now run as the caller (SECURITY INVOKER), so current_user is
-- 'authenticated' for app users and 'postgres' only inside our own
-- SECURITY DEFINER database functions (approval, suspension...), which
-- remain allowed. They also cover more columns.
-- ============================================================

-- Profiles: only admins (or our functions) change role or active status.
CREATE OR REPLACE FUNCTION public.prevent_role_escalation()
RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
DECLARE
    v_jwt_role text;
BEGIN
    BEGIN
        v_jwt_role := current_setting('request.jwt.claims', true)::jsonb ->> 'role';
    EXCEPTION WHEN OTHERS THEN
        v_jwt_role := NULL;
    END;
    IF current_user IN ('postgres', 'supabase_admin') OR v_jwt_role = 'service_role' THEN
        RETURN NEW;
    END IF;
    IF NEW.role IS NOT DISTINCT FROM OLD.role AND NEW.is_active IS NOT DISTINCT FROM OLD.is_active
       AND NEW.id IS NOT DISTINCT FROM OLD.id THEN
        RETURN NEW;
    END IF;
    IF public.is_admin() AND NEW.id IS NOT DISTINCT FROM OLD.id THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION 'Only SaloneMarket administrators can change account type or status.'
        USING ERRCODE = 'insufficient_privilege';
END;
$$;

-- Shops: owners edit their own details, never status, commission,
-- ratings or ownership.
CREATE OR REPLACE FUNCTION public.prevent_vendor_self_activation()
RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
DECLARE
    v_jwt_role text;
BEGIN
    BEGIN
        v_jwt_role := current_setting('request.jwt.claims', true)::jsonb ->> 'role';
    EXCEPTION WHEN OTHERS THEN
        v_jwt_role := NULL;
    END;
    IF current_user IN ('postgres', 'supabase_admin') OR v_jwt_role = 'service_role' OR public.is_admin() THEN
        RETURN NEW;
    END IF;
    IF NEW.status IS DISTINCT FROM OLD.status THEN
        RAISE EXCEPTION 'Vendors cannot modify their own shop status. Contact an administrator.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NEW.commission_rate IS DISTINCT FROM OLD.commission_rate THEN
        RAISE EXCEPTION 'Vendors cannot modify commission rate. Contact an administrator.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NEW.rating_avg IS DISTINCT FROM OLD.rating_avg OR NEW.rating_count IS DISTINCT FROM OLD.rating_count
       OR NEW.profile_id IS DISTINCT FROM OLD.profile_id OR NEW.suspended_with_account IS DISTINCT FROM OLD.suspended_with_account THEN
        RAISE EXCEPTION 'These shop details are managed by SaloneMarket.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN NEW;
END;
$$;

-- New shop rows made by users: always pending at the standard commission.
CREATE OR REPLACE FUNCTION public._vendor_insert_defaults()
RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
DECLARE
    v_jwt_role text;
BEGIN
    BEGIN
        v_jwt_role := current_setting('request.jwt.claims', true)::jsonb ->> 'role';
    EXCEPTION WHEN OTHERS THEN
        v_jwt_role := NULL;
    END;
    IF current_user IN ('postgres', 'supabase_admin') OR v_jwt_role = 'service_role' THEN
        RETURN NEW;
    END IF;
    NEW.status := 'pending';
    NEW.commission_rate := 0.05;
    NEW.suspended_with_account := false;
    NEW.rating_avg := 0;
    NEW.rating_count := 0;
    RETURN NEW;
END;
$$;

-- Products: shops can't fake their ratings or move products between shops.
CREATE OR REPLACE FUNCTION public._product_owner_guard()
RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS $$
DECLARE
    v_jwt_role text;
BEGIN
    BEGIN
        v_jwt_role := current_setting('request.jwt.claims', true)::jsonb ->> 'role';
    EXCEPTION WHEN OTHERS THEN
        v_jwt_role := NULL;
    END;
    IF current_user IN ('postgres', 'supabase_admin') OR v_jwt_role = 'service_role' OR public.is_admin() THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'INSERT' THEN
        NEW.rating_avg := 0;
        NEW.rating_count := 0;
    ELSIF NEW.rating_avg IS DISTINCT FROM OLD.rating_avg OR NEW.rating_count IS DISTINCT FROM OLD.rating_count
          OR NEW.vendor_id IS DISTINCT FROM OLD.vendor_id THEN
        RAISE EXCEPTION 'Product ratings are calculated by SaloneMarket.' USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_product_owner_guard ON public.products;
CREATE TRIGGER trg_product_owner_guard BEFORE INSERT OR UPDATE ON public.products
    FOR EACH ROW EXECUTE FUNCTION public._product_owner_guard();

REVOKE ALL ON FUNCTION public.prevent_role_escalation() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.prevent_vendor_self_activation() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public._vendor_insert_defaults() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public._product_owner_guard() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.prevent_role_escalation() TO authenticated;
GRANT EXECUTE ON FUNCTION public.prevent_vendor_self_activation() TO authenticated;
GRANT EXECUTE ON FUNCTION public._vendor_insert_defaults() TO authenticated;
GRANT EXECUTE ON FUNCTION public._product_owner_guard() TO authenticated;
