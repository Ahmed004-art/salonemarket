-- ============================================================
-- Migration 022: Load payment method during settlement
-- ============================================================
-- The success path copies v_attempt.method to customer_orders, but the
-- SELECT into v_attempt never loaded that column, so every successful
-- settlement failed with: record "v_attempt" has no field "method".
-- Includes the migration 021 notification fix. CREATE OR REPLACE keeps
-- the existing grants.
-- ============================================================

CREATE OR REPLACE FUNCTION public.settle_order_payment(
    p_customer_order_id    UUID,
    p_payment_attempt_id   UUID,
    p_customer_id          UUID,
    p_payment_status       TEXT,          -- 'succeeded', 'failed', 'cancelled', 'expired'
    p_amount               NUMERIC(12,2),
    p_currency             TEXT DEFAULT 'SLE',
    p_provider_reference   TEXT DEFAULT NULL,
    p_failure_reason       TEXT DEFAULT NULL,
    p_metadata             JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_order             RECORD;
    v_attempt           RECORD;
    v_existing_tx       RECORD;
    v_tx_id             UUID;
    v_tx_reference      TEXT;
    v_vendor_order      RECORD;
BEGIN
    -- 1. Input validations
    IF p_payment_status NOT IN ('succeeded', 'failed', 'cancelled', 'expired') THEN
        RAISE EXCEPTION 'Invalid payment settlement status "%"', p_payment_status
            USING ERRCODE = 'check_violation';
    END IF;
    IF p_currency NOT IN ('SLL', 'SLE') THEN
        RAISE EXCEPTION 'Unsupported currency "%"', p_currency
            USING ERRCODE = 'check_violation';
    END IF;

    -- 2. Lock customer_orders row FOR UPDATE
    SELECT id, customer_id, status, payment_status, total
      INTO v_order
      FROM public.customer_orders
     WHERE id = p_customer_order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Order % not found', p_customer_order_id USING ERRCODE = 'no_data_found';
    END IF;

    -- Validate order ownership
    IF v_order.customer_id != p_customer_id THEN
        RAISE EXCEPTION 'Forbidden: order % does not belong to customer %',
            p_customer_order_id, p_customer_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Validate amount against order total
    IF ABS(v_order.total - p_amount) > 0.01 THEN
        RAISE EXCEPTION 'Amount mismatch: order total is %, settlement amount is %',
            v_order.total, p_amount
            USING ERRCODE = 'check_violation';
    END IF;

    -- 3. Lock payment_attempts row FOR UPDATE
    SELECT id, customer_order_id, customer_id, status, amount, currency,
           reference, failure_reason, is_simulated, provider, provider_reference,
           method
      INTO v_attempt
      FROM public.payment_attempts
     WHERE id = p_payment_attempt_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payment attempt % not found', p_payment_attempt_id USING ERRCODE = 'no_data_found';
    END IF;

    -- Validate attempt belongs to specified order and customer
    IF v_attempt.customer_order_id != p_customer_order_id THEN
        RAISE EXCEPTION 'Payment attempt % does not belong to order %',
            p_payment_attempt_id, p_customer_order_id
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_attempt.customer_id != p_customer_id THEN
        RAISE EXCEPTION 'Payment attempt % does not belong to customer %',
            p_payment_attempt_id, p_customer_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Validate attempt amount matches settlement amount
    IF ABS(v_attempt.amount - p_amount) > 0.01 THEN
        RAISE EXCEPTION 'Amount mismatch: payment attempt amount is %, settlement amount is %',
            v_attempt.amount, p_amount
            USING ERRCODE = 'check_violation';
    END IF;

    -- Validate attempt currency matches settlement currency
    IF v_attempt.currency != p_currency THEN
        RAISE EXCEPTION 'Currency mismatch: payment attempt was initiated in %, requested settlement is %',
            v_attempt.currency, p_currency
            USING ERRCODE = 'check_violation';
    END IF;

    -- Provider reference reuse protection
    IF p_provider_reference IS NOT NULL THEN
        IF EXISTS (
            SELECT 1 FROM public.payment_attempts
             WHERE provider = v_attempt.provider
               AND provider_reference = p_provider_reference
               AND id != p_payment_attempt_id
        ) THEN
            RAISE EXCEPTION 'Provider reference "%" is already used by another payment attempt',
                p_provider_reference
                USING ERRCODE = 'unique_violation';
        END IF;
    END IF;

    -- =========================================================================
    -- CASE A: Order is ALREADY 'confirmed' and 'paid'
    -- =========================================================================
    IF v_order.status = 'confirmed' AND v_order.payment_status = 'paid' THEN
        -- If attempting to record success on already paid order:
        IF p_payment_status = 'succeeded' THEN
            -- Check if this attempt is the one that settled the order
            SELECT id, reference, amount, payment_attempt_id
              INTO v_existing_tx
              FROM public.transactions
             WHERE customer_order_id = p_customer_order_id
               AND status = 'succeeded'
             ORDER BY created_at ASC
             LIMIT 1;

            IF v_existing_tx.payment_attempt_id = p_payment_attempt_id THEN
                -- Idempotent replay: find existing successful transaction
                RETURN jsonb_build_object(
                    'success', true,
                    'idempotent_replay', true,
                    'customer_order_id', p_customer_order_id,
                    'payment_attempt_id', p_payment_attempt_id,
                    'order_status', 'confirmed',
                    'payment_status', 'paid',
                    'transaction_id', v_existing_tx.id,
                    'transaction_reference', v_existing_tx.reference
                );
            ELSE
                -- DUPLICATE PAYMENT RECONCILIATION:
                -- A different attempt was already used to pay this order, and now this attempt also confirmed success.
                -- Record the transaction with reconciliation_needed = true and alert admins for refund.
                v_tx_reference := 'TX-' || upper(substr(gen_random_uuid()::text, 1, 8)) || '-' || to_char(now(), 'YYYYMMDD');

                INSERT INTO public.transactions (
                    payment_attempt_id, customer_order_id, customer_id,
                    reference, type, amount, currency, status,
                    is_simulated, description, metadata
                ) VALUES (
                    p_payment_attempt_id, p_customer_order_id, p_customer_id,
                    v_tx_reference, 'payment', p_amount, p_currency, 'succeeded',
                    v_attempt.is_simulated,
                    'Duplicate payment received for already paid order - Reconciliation required',
                    jsonb_build_object(
                        'reconciliation_needed', true,
                        'reason', 'Duplicate payment received: order was already paid by transaction ' || v_existing_tx.reference,
                        'provider', v_attempt.provider,
                        'provider_reference', p_provider_reference
                    ) || p_metadata
                ) RETURNING id INTO v_tx_id;

                UPDATE public.payment_attempts
                   SET status = 'succeeded',
                       provider_reference = COALESCE(p_provider_reference, provider_reference),
                       completed_at = now(),
                       metadata = metadata || jsonb_build_object('reconciliation_needed', true, 'duplicate_payment', true)
                 WHERE id = p_payment_attempt_id;

                -- Customer alert
                INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
                VALUES (
                    p_customer_id, 'system',
                    'Duplicate Payment Received',
                    'A duplicate payment of ' || p_currency || ' ' || p_amount::text || ' was received for order #' || upper(substr(p_customer_order_id::text, 1, 8)) || '. Our support team has flagged this for a refund.',
                    jsonb_build_object('customer_order_id', p_customer_order_id, 'transaction_id', v_tx_id, 'duplicate_payment', true),
                    false
                );

                -- Admin alert
                INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
                SELECT p.id, 'system', 'Duplicate Payment Alert',
                    'Order #' || upper(substr(p_customer_order_id::text, 1, 8)) || ' received a duplicate payment (Attempt #' || upper(substr(p_payment_attempt_id::text, 1, 8)) || '). Refund required.',
                    jsonb_build_object('customer_order_id', p_customer_order_id, 'payment_attempt_id', p_payment_attempt_id, 'transaction_id', v_tx_id, 'reconciliation_needed', true),
                    false
                FROM public.profiles p WHERE p.role = 'admin';

                RETURN jsonb_build_object(
                    'success', false,
                    'reconciliation_needed', true,
                    'duplicate_payment', true,
                    'error', 'Order has already been paid by a previous payment attempt. Duplicate charge flagged for administrator refund.',
                    'customer_order_id', p_customer_order_id,
                    'payment_attempt_id', p_payment_attempt_id,
                    'transaction_id', v_tx_id,
                    'transaction_reference', v_tx_reference
                );
            END IF;
        ELSE
            -- Never allow a failed or expired attempt to overwrite an already successful payment!
            RETURN jsonb_build_object(
                'success', false,
                'idempotent_replay', true,
                'error', 'Order is already confirmed and paid; cannot overwrite with failure or expiration',
                'customer_order_id', p_customer_order_id,
                'order_status', 'confirmed',
                'payment_status', 'paid'
            );
        END IF;
    END IF;

    -- =========================================================================
    -- CASE B: Order is 'cancelled' (e.g. expired reservation window)
    -- =========================================================================
    IF v_order.status = 'cancelled' THEN
        IF p_payment_status = 'succeeded' THEN
            -- LATE SUCCESS RECONCILIATION:
            -- Customer was charged by provider, but platform order was already cancelled.
            -- Record immutable ledger entry with reconciliation flag.
            v_tx_reference := 'TX-' || upper(substr(gen_random_uuid()::text, 1, 8)) || '-' || to_char(now(), 'YYYYMMDD');

            INSERT INTO public.transactions (
                payment_attempt_id, customer_order_id, customer_id,
                reference, type, amount, currency, status,
                is_simulated, description, metadata
            )
            VALUES (
                p_payment_attempt_id, p_customer_order_id, p_customer_id,
                v_tx_reference, 'payment', p_amount, p_currency, 'succeeded',
                v_attempt.is_simulated,
                'Late payment received after order cancellation - Reconciliation required',
                jsonb_build_object(
                    'reconciliation_needed', true,
                    'reason', 'Payment received after order cancellation',
                    'provider', v_attempt.provider,
                    'provider_reference', p_provider_reference
                ) || p_metadata
            )
            RETURNING id INTO v_tx_id;

            UPDATE public.payment_attempts
               SET status = 'succeeded',
                   provider_reference = COALESCE(p_provider_reference, provider_reference),
                   completed_at = now(),
                   metadata = metadata || jsonb_build_object('reconciliation_needed', true)
             WHERE id = p_payment_attempt_id;

            -- 1. Notify customer of payment hold / reconciliation
            INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
            VALUES (
                p_customer_id, 'system',
                'Payment Received for Cancelled Order',
                'A payment was received for order #' || upper(substr(p_customer_order_id::text, 1, 8)) || ' after it was cancelled. Our support team has flagged this for immediate review or refund.',
                jsonb_build_object('customer_order_id', p_customer_order_id, 'transaction_id', v_tx_id),
                false
            );

            -- 2. Notify all administrators of reconciliation requirement
            INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
            SELECT
                p.id,
                'system',
                'Payment Reconciliation Needed: Cancelled Order Paid',
                'A payment of ' || p_currency || ' ' || p_amount::text || ' was confirmed for cancelled order #' || upper(substr(p_customer_order_id::text, 1, 8)) || '. Immediate review or refund required.',
                jsonb_build_object(
                    'customer_order_id', p_customer_order_id,
                    'payment_attempt_id', p_payment_attempt_id,
                    'transaction_id', v_tx_id,
                    'reconciliation_needed', true
                ),
                false
            FROM public.profiles p
            WHERE p.role = 'admin';

            RETURN jsonb_build_object(
                'success', false,
                'reconciliation_needed', true,
                'error', 'Payment received after order was cancelled. Flagged for admin reconciliation or refund.',
                'customer_order_id', p_customer_order_id,
                'order_status', 'cancelled',
                'payment_status', 'failed',
                'transaction_id', v_tx_id,
                'transaction_reference', v_tx_reference
            );
        ELSE
            -- Idempotent handling for repeated failure on cancelled order
            IF v_attempt.status = p_payment_status THEN
                SELECT id, reference
                  INTO v_existing_tx
                  FROM public.transactions
                 WHERE payment_attempt_id = p_payment_attempt_id
                   AND status = 'failed'
                 LIMIT 1;

                RETURN jsonb_build_object(
                    'success', false,
                    'idempotent_replay', true,
                    'order_status', 'cancelled',
                    'payment_status', 'failed',
                    'attempt_status', v_attempt.status,
                    'customer_order_id', p_customer_order_id,
                    'payment_attempt_id', p_payment_attempt_id,
                    'transaction_id', v_existing_tx.id,
                    'transaction_reference', v_existing_tx.reference
                );
            END IF;

            -- Non-success settlement on cancelled order: update attempt and return
            UPDATE public.payment_attempts
               SET status = p_payment_status,
                   failure_reason = p_failure_reason,
                   provider_reference = COALESCE(p_provider_reference, provider_reference),
                   completed_at = now()
             WHERE id = p_payment_attempt_id;

            RETURN jsonb_build_object(
                'success', true,
                'order_status', 'cancelled',
                'payment_status', 'failed',
                'attempt_status', p_payment_status
            );
        END IF;
    END IF;

    -- =========================================================================
    -- CASE C: Normal Settlement (Order is 'pending_payment' / 'payment_failed')
    -- =========================================================================
    v_tx_reference := 'TX-' || upper(substr(gen_random_uuid()::text, 1, 8)) || '-' || to_char(now(), 'YYYYMMDD');

    IF p_payment_status = 'succeeded' THEN
        -- Prevent multiple successful attempts for the same order without reconciliation
        IF EXISTS (
            SELECT 1 FROM public.payment_attempts
             WHERE customer_order_id = p_customer_order_id
               AND status = 'succeeded'
               AND id != p_payment_attempt_id
        ) THEN
            -- DUPLICATE PAYMENT RECONCILIATION:
            -- Another attempt already marked succeeded for this order.
            v_tx_reference := 'TX-' || upper(substr(gen_random_uuid()::text, 1, 8)) || '-' || to_char(now(), 'YYYYMMDD');

            INSERT INTO public.transactions (
                payment_attempt_id, customer_order_id, customer_id,
                reference, type, amount, currency, status,
                is_simulated, description, metadata
            ) VALUES (
                p_payment_attempt_id, p_customer_order_id, p_customer_id,
                v_tx_reference, 'payment', p_amount, p_currency, 'succeeded',
                v_attempt.is_simulated,
                'Duplicate payment received for order - Reconciliation required',
                jsonb_build_object(
                    'reconciliation_needed', true,
                    'reason', 'Duplicate payment: another attempt already succeeded for this order',
                    'provider', v_attempt.provider,
                    'provider_reference', p_provider_reference
                ) || p_metadata
            ) RETURNING id INTO v_tx_id;

            UPDATE public.payment_attempts
               SET status = 'succeeded',
                   provider_reference = COALESCE(p_provider_reference, provider_reference),
                   completed_at = now(),
                   metadata = metadata || jsonb_build_object('reconciliation_needed', true, 'duplicate_payment', true)
             WHERE id = p_payment_attempt_id;

            -- Admin alert
            INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
            SELECT p.id, 'system', 'Duplicate Payment Alert',
                'Order #' || upper(substr(p_customer_order_id::text, 1, 8)) || ' received duplicate payment success. Reconciliation required.',
                jsonb_build_object('customer_order_id', p_customer_order_id, 'payment_attempt_id', p_payment_attempt_id, 'transaction_id', v_tx_id, 'reconciliation_needed', true),
                false
            FROM public.profiles p WHERE p.role = 'admin';

            RETURN jsonb_build_object(
                'success', false,
                'reconciliation_needed', true,
                'duplicate_payment', true,
                'error', 'Another payment attempt has already succeeded for this order. Flagged for administrator reconciliation.',
                'customer_order_id', p_customer_order_id,
                'payment_attempt_id', p_payment_attempt_id,
                'transaction_id', v_tx_id,
                'transaction_reference', v_tx_reference
            );
        END IF;

        -- 1. Update payment_attempts to 'succeeded'
        UPDATE public.payment_attempts
           SET status = 'succeeded',
               provider_reference = COALESCE(p_provider_reference, provider_reference),
               completed_at = now(),
               metadata = metadata || p_metadata
         WHERE id = p_payment_attempt_id;

        -- 2. Insert into immutable transactions ledger
        INSERT INTO public.transactions (
            payment_attempt_id, customer_order_id, customer_id,
            reference, type, amount, currency, status,
            is_simulated, description, metadata
        )
        VALUES (
            p_payment_attempt_id, p_customer_order_id, p_customer_id,
            v_tx_reference, 'payment', p_amount, p_currency, 'succeeded',
            v_attempt.is_simulated,
            'Order payment settlement for #' || upper(substr(p_customer_order_id::text, 1, 8)),
            jsonb_build_object(
                'provider', v_attempt.provider,
                'provider_reference', p_provider_reference,
                'settled_at', now()
            ) || p_metadata
        )
        RETURNING id INTO v_tx_id;

        -- 3. Update customer_orders to 'confirmed' and 'paid'
        UPDATE public.customer_orders
           SET status = 'confirmed',
               payment_status = 'paid',
               payment_method = v_attempt.method,
               updated_at = now()
         WHERE id = p_customer_order_id;

        -- 4. Update child vendor_orders to 'confirmed'
        UPDATE public.vendor_orders
           SET status = 'confirmed',
               updated_at = now()
         WHERE customer_order_id = p_customer_order_id
           AND status = 'awaiting_payment';

        -- 5. Insert customer notification
        INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
        VALUES (
            p_customer_id, 'payment_received',
            'Payment Successful',
            'Your payment of ' || p_currency || ' ' || p_amount::text || ' was successful. Order confirmed!',
            jsonb_build_object(
                'customer_order_id', p_customer_order_id,
                'transaction_id', v_tx_id,
                'transaction_reference', v_tx_reference
            ),
            false
        );

        -- 6. Insert vendor notifications
        -- notifications.user_id references profiles, so target the shop owner,
        -- not the shop id.
        FOR v_vendor_order IN
            SELECT vo.id, v.profile_id AS owner_id
              FROM public.vendor_orders vo
              JOIN public.vendors v ON v.id = vo.vendor_id
             WHERE vo.customer_order_id = p_customer_order_id
        LOOP
            INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
            VALUES (
                v_vendor_order.owner_id, 'payment_received',
                'New Order Confirmed',
                'Order #' || upper(substr(p_customer_order_id::text, 1, 8)) || ' payment has been confirmed.',
                jsonb_build_object(
                    'customer_order_id', p_customer_order_id,
                    'vendor_order_id', v_vendor_order.id
                ),
                false
            );
        END LOOP;

        RETURN jsonb_build_object(
            'success', true,
            'idempotent_replay', false,
            'customer_order_id', p_customer_order_id,
            'payment_attempt_id', p_payment_attempt_id,
            'order_status', 'confirmed',
            'payment_status', 'paid',
            'transaction_id', v_tx_id,
            'transaction_reference', v_tx_reference
        );

    ELSE
        -- IDEMPOTENCY CHECK FOR FAILED / CANCELLED / EXPIRED SETTLEMENT
        -- If this attempt was already settled with this failure status, return existing result without duplicate ledger entries
        IF v_attempt.status = p_payment_status THEN
            SELECT id, reference
              INTO v_existing_tx
              FROM public.transactions
             WHERE payment_attempt_id = p_payment_attempt_id
               AND status = 'failed'
             LIMIT 1;

            RETURN jsonb_build_object(
                'success', false,
                'idempotent_replay', true,
                'order_status', v_order.status,
                'payment_status', v_order.payment_status,
                'attempt_status', v_attempt.status,
                'customer_order_id', p_customer_order_id,
                'payment_attempt_id', p_payment_attempt_id,
                'transaction_id', v_existing_tx.id,
                'transaction_reference', v_existing_tx.reference,
                'failure_reason', v_attempt.failure_reason
            );
        END IF;

        -- 1. Update payment_attempts to failed/cancelled/expired
        UPDATE public.payment_attempts
           SET status = p_payment_status,
               failure_reason = p_failure_reason,
               provider_reference = COALESCE(p_provider_reference, provider_reference),
               completed_at = now(),
               metadata = metadata || p_metadata
         WHERE id = p_payment_attempt_id;

        -- 2. Insert ledger record for failed payment
        INSERT INTO public.transactions (
            payment_attempt_id, customer_order_id, customer_id,
            reference, type, amount, currency, status,
            is_simulated, description, metadata
        )
        VALUES (
            p_payment_attempt_id, p_customer_order_id, p_customer_id,
            v_tx_reference, 'payment', p_amount, p_currency, 'failed',
            v_attempt.is_simulated,
            'Payment ' || p_payment_status || ': ' || COALESCE(p_failure_reason, 'No reason provided'),
            jsonb_build_object(
                'failure_reason', p_failure_reason,
                'attempt_status', p_payment_status,
                'provider', v_attempt.provider
            ) || p_metadata
        )
        RETURNING id INTO v_tx_id;

        -- 3. Update customer_orders payment_status to 'failed'
        -- NOTE: order status remains 'pending_payment' so customer can retry within the 15-minute window!
        -- Inventory is NOT restored here; stock is restored ONLY on explicit order expiration.
        UPDATE public.customer_orders
           SET payment_status = 'failed',
               updated_at = now()
         WHERE id = p_customer_order_id;

        -- 4. Insert customer notification for failed payment
        INSERT INTO public.notifications (user_id, type, title, body, data, is_read)
        VALUES (
            p_customer_id, 'payment_failed',
            'Payment ' || initcap(p_payment_status),
            'Your payment of ' || p_currency || ' ' || p_amount::text || ' was not completed: ' || COALESCE(p_failure_reason, 'Payment unsuccessful'),
            jsonb_build_object(
                'customer_order_id', p_customer_order_id,
                'payment_attempt_id', p_payment_attempt_id
            ),
            false
        );

        RETURN jsonb_build_object(
            'success', false,
            'order_status', 'pending_payment',
            'payment_status', 'failed',
            'attempt_status', p_payment_status,
            'customer_order_id', p_customer_order_id,
            'payment_attempt_id', p_payment_attempt_id,
            'transaction_id', v_tx_id,
            'transaction_reference', v_tx_reference,
            'failure_reason', p_failure_reason
        );
    END IF;
END;
$$;
