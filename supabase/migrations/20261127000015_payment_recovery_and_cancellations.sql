-- ============================================================
-- SaloneMarket: Payment Recovery, Safe Order Cancellation & Inbox Management
-- Migration: 20261127000015_payment_recovery_and_cancellations.sql
--
-- Features:
--   1. customer_hidden_at column on customer_orders (soft-hide cancelled/completed
--      orders from customer view without deleting financial or vendor records)
--   2. dismissed_at column on notifications (soft-dismiss inbox messages while
--      preserving payment/security audit records)
--   3. customer_cancel_unpaid_order RPC (strictly blocks cancelling paid or
--      unresolved processing orders; releases reserved stock atomically once)
--   4. customer_archive_order RPC (soft-hide eligible closed orders)
--   5. dismiss_customer_notification & clear_read_notifications RPCs
-- ============================================================

-- 1. Soft-hide / archive columns (non-destructive)
ALTER TABLE public.customer_orders
    ADD COLUMN IF NOT EXISTS customer_hidden_at timestamptz DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS cancelled_at       timestamptz DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS cancellation_reason text       DEFAULT NULL;

ALTER TABLE public.notifications
    ADD COLUMN IF NOT EXISTS dismissed_at timestamptz DEFAULT NULL;

-- 2. RPC: customer_cancel_unpaid_order
-- Safely cancels an unpaid order owned by auth.uid(), releasing reserved stock
-- atomically and preventing cancellation while a payment attempt is processing.
CREATE OR REPLACE FUNCTION public.customer_cancel_unpaid_order(
    p_customer_order_id UUID,
    p_reason            TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user_id   UUID := auth.uid();
    v_order     RECORD;
    v_item      RECORD;
    v_has_processing BOOLEAN;
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_customer_order_id IS NULL THEN
        RAISE EXCEPTION 'customer_order_id is required' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    -- Lock the order row to prevent concurrent payment initiation or settlement
    SELECT id, customer_id, status, payment_status, total
      INTO v_order
      FROM public.customer_orders
     WHERE id = p_customer_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order % not found', p_customer_order_id USING ERRCODE = 'no_data_found';
    END IF;

    IF v_order.customer_id != v_user_id THEN
        RAISE EXCEPTION 'Forbidden: you do not own this order' USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Idempotent if already cancelled
    IF v_order.status = 'cancelled' THEN
        RETURN jsonb_build_object(
            'success', true,
            'already_cancelled', true,
            'customer_order_id', p_customer_order_id,
            'order_status', 'cancelled',
            'payment_status', v_order.payment_status,
            'stock_restored', false
        );
    END IF;

    -- Block cancellation of paid or confirmed orders
    IF v_order.payment_status = 'paid' OR v_order.status != 'pending_payment' THEN
        RAISE EXCEPTION 'Only unpaid pending orders can be cancelled (current status: %, payment: %)',
            v_order.status, v_order.payment_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Block cancellation if payment is still processing
    IF v_order.payment_status = 'processing' THEN
        RAISE EXCEPTION 'Cannot cancel while a payment is still processing. Please wait for confirmation.'
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT EXISTS (
        SELECT 1
          FROM public.payment_attempts
         WHERE customer_order_id = p_customer_order_id
           AND status = 'processing'
    ) INTO v_has_processing;

    IF v_has_processing THEN
        RAISE EXCEPTION 'Cannot cancel while a payment attempt is still awaiting provider confirmation.'
            USING ERRCODE = 'check_violation';
    END IF;

    -- Release reserved stock exactly once for tracked products
    FOR v_item IN
        SELECT oi.product_id, oi.quantity
          FROM public.order_items oi
         WHERE oi.customer_order_id = p_customer_order_id
           AND oi.product_id IS NOT NULL
    LOOP
        UPDATE public.products
           SET stock_quantity = stock_quantity + v_item.quantity,
               updated_at = now()
         WHERE id = v_item.product_id
           AND track_inventory = true;
    END LOOP;

    -- Mark customer order and vendor sub-orders cancelled
    UPDATE public.customer_orders
       SET status = 'cancelled',
           cancelled_at = now(),
           cancellation_reason = COALESCE(NULLIF(trim(p_reason), ''), 'Cancelled by customer'),
           updated_at = now()
     WHERE id = p_customer_order_id;

    UPDATE public.vendor_orders
       SET status = 'cancelled',
           updated_at = now()
     WHERE customer_order_id = p_customer_order_id
       AND status = 'awaiting_payment';

    -- Record non-destructive cancellation notification
    INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
    VALUES (
        v_user_id,
        'system',
        'Order Cancelled',
        'Order #' || upper(substr(p_customer_order_id::text, 1, 8)) || ' was cancelled and reserved items were released.',
        jsonb_build_object('customer_order_id', p_customer_order_id, 'cancelled_by', 'customer'),
        false
    );

    RETURN jsonb_build_object(
        'success', true,
        'already_cancelled', false,
        'customer_order_id', p_customer_order_id,
        'order_status', 'cancelled',
        'payment_status', v_order.payment_status,
        'stock_restored', true
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.customer_cancel_unpaid_order(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_cancel_unpaid_order(UUID, TEXT) TO authenticated;

-- 3. RPC: customer_archive_order
-- Soft-hides a closed (cancelled, refunded, or fulfilled) order from the customer's
-- order list without deleting financial transactions or vendor records.
CREATE OR REPLACE FUNCTION public.customer_archive_order(
    p_customer_order_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user_id UUID := auth.uid();
    v_order   RECORD;
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id, customer_id, status, payment_status
      INTO v_order
      FROM public.customer_orders
     WHERE id = p_customer_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;

    IF v_order.customer_id != v_user_id THEN
        RAISE EXCEPTION 'Forbidden: you do not own this order' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF v_order.status NOT IN ('cancelled', 'refunded', 'fulfilled') THEN
        RAISE EXCEPTION 'Only cancelled, refunded, or completed orders can be hidden from history.'
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.customer_orders
       SET customer_hidden_at = now(),
           updated_at = now()
     WHERE id = p_customer_order_id;

    RETURN jsonb_build_object('success', true, 'customer_order_id', p_customer_order_id);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.customer_archive_order(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_archive_order(UUID) TO authenticated;

-- 4. RPCs: Inbox notification dismissal (soft-dismissal preserving audit trail)
CREATE OR REPLACE FUNCTION public.dismiss_customer_notification(
    p_notification_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user_id UUID := auth.uid();
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;

    UPDATE public.notifications
       SET dismissed_at = now(),
           is_read = true
     WHERE id = p_notification_id
       AND user_id = v_user_id;

    RETURN jsonb_build_object('success', FOUND);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.dismiss_customer_notification(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.dismiss_customer_notification(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.clear_read_notifications()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user_id UUID := auth.uid();
    v_count   INT;
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;

    UPDATE public.notifications
       SET dismissed_at = now()
     WHERE user_id = v_user_id
       AND is_read = true
       AND dismissed_at IS NULL;

    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN jsonb_build_object('success', true, 'dismissed_count', v_count);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.clear_read_notifications() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.clear_read_notifications() TO authenticated;
