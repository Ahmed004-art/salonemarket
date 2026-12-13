-- ============================================================
-- "Clear all" for cancelled orders
-- Order lists open on Active orders; cancelled (and, for customers, never
-- paid) orders sit under "Cancelled", where one tap removes them from the
-- person's own list. Nothing is deleted: payments, refunds and ledgers are
-- kept, and SaloneMarket still sees every order.
-- ============================================================

CREATE OR REPLACE FUNCTION public.customer_clear_cancelled_orders() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_n   int;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    UPDATE public.customer_orders
       SET customer_hidden_at = now()
     WHERE customer_id = v_uid AND customer_hidden_at IS NULL
       AND status IN ('cancelled', 'refunded', 'payment_failed');
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN jsonb_build_object('success', true, 'cleared', v_n);
END;
$$;

CREATE OR REPLACE FUNCTION public.vendor_clear_cancelled_orders() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_n   int;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    UPDATE public.vendor_orders
       SET vendor_hidden_at = now()
     WHERE vendor_id IN (SELECT id FROM public.vendors WHERE profile_id = v_uid)
       AND vendor_hidden_at IS NULL AND status = 'cancelled';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN jsonb_build_object('success', true, 'cleared', v_n);
END;
$$;

REVOKE ALL ON FUNCTION public.customer_clear_cancelled_orders() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vendor_clear_cancelled_orders() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_clear_cancelled_orders() TO authenticated;
GRANT EXECUTE ON FUNCTION public.vendor_clear_cancelled_orders() TO authenticated;
