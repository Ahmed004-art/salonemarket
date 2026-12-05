-- ============================================================
-- Migration 019: Let sellers see the customer side of their own orders
-- ============================================================
-- Problem: row-level security only allowed a user to read their own profile,
-- their own customer order and their own addresses. Sellers therefore could
-- not see, for orders containing their products:
--   * the order's payment status (always looked "pending"),
--   * the customer's name and phone,
--   * the delivery address.
-- That makes fulfilment impossible.
--
-- Rules added (SELECT only; nothing else changes):
--   1. A seller can read the customer_orders row of any order that contains
--      one of their vendor_orders (payment status, totals, address id).
--   2. A seller can read the customer's profile (name, phone) and the order's
--      delivery address ONLY once that order is paid (or refunded), so
--      abandoned/unpaid orders never expose personal contact details.
--
-- Checks live in SECURITY DEFINER helpers so policies don't recurse through
-- each other's RLS and stay fast.
-- ============================================================

CREATE OR REPLACE FUNCTION public.vendor_can_see_customer_order(p_customer_order_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.vendor_orders vo
        JOIN public.vendors v ON v.id = vo.vendor_id
        WHERE vo.customer_order_id = p_customer_order_id
          AND v.profile_id = auth.uid()
    );
$$;

CREATE OR REPLACE FUNCTION public.vendor_can_see_customer(p_customer_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.vendor_orders vo
        JOIN public.vendors v          ON v.id  = vo.vendor_id
        JOIN public.customer_orders co ON co.id = vo.customer_order_id
        WHERE vo.customer_id = p_customer_id
          AND v.profile_id = auth.uid()
          AND co.payment_status IN ('paid', 'refunded')
    );
$$;

CREATE OR REPLACE FUNCTION public.vendor_can_see_address(p_address_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.customer_orders co
        JOIN public.vendor_orders vo ON vo.customer_order_id = co.id
        JOIN public.vendors v        ON v.id = vo.vendor_id
        WHERE co.shipping_address_id = p_address_id
          AND v.profile_id = auth.uid()
          AND co.payment_status IN ('paid', 'refunded')
    );
$$;

REVOKE EXECUTE ON FUNCTION public.vendor_can_see_customer_order(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.vendor_can_see_customer(uuid)       FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.vendor_can_see_address(uuid)        FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.vendor_can_see_customer_order(uuid) TO authenticated;
GRANT  EXECUTE ON FUNCTION public.vendor_can_see_customer(uuid)       TO authenticated;
GRANT  EXECUTE ON FUNCTION public.vendor_can_see_address(uuid)        TO authenticated;

-- Additional (permissive) SELECT policies — existing own/admin policies stay.
DROP POLICY IF EXISTS "customer_orders_select_vendor" ON public.customer_orders;
CREATE POLICY "customer_orders_select_vendor"
    ON public.customer_orders FOR SELECT
    TO authenticated
    USING (public.vendor_can_see_customer_order(id));

DROP POLICY IF EXISTS "profiles_select_vendor_paid_customers" ON public.profiles;
CREATE POLICY "profiles_select_vendor_paid_customers"
    ON public.profiles FOR SELECT
    TO authenticated
    USING (public.vendor_can_see_customer(id));

DROP POLICY IF EXISTS "addresses_select_vendor_paid_orders" ON public.addresses;
CREATE POLICY "addresses_select_vendor_paid_orders"
    ON public.addresses FOR SELECT
    TO authenticated
    USING (public.vendor_can_see_address(id));
