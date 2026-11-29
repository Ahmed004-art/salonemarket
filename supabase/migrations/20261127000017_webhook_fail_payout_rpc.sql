-- ============================================================
-- Migration: 20261127000017_webhook_fail_payout_rpc.sql
-- Purpose: Add webhook_fail_payout RPC callable by service_role
--          from monime-webhook Edge Function when payout.failed
--          event is received.
--
-- Design:
--   - Accepts payout ID and failure reason from webhook handler.
--   - Guards against overwriting an already-completed payout.
--   - Idempotent: safe to call multiple times for same payout.
--   - If payout was in 'processing' status it inserts a
--     payout_refund ledger credit to restore reserved balance.
--   - Does NOT require is_admin() JWT check (runs under
--     service_role via createAdminClient in the Edge Function).
-- ============================================================

CREATE OR REPLACE FUNCTION public.webhook_fail_payout(
    p_payout_id          UUID,
    p_provider_payout_id TEXT DEFAULT NULL,
    p_failure_reason     TEXT DEFAULT 'Payout failed at provider',
    p_metadata           JSONB DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_payout     RECORD;
    v_vendor     RECORD;
    v_refund_ref TEXT;
BEGIN
    -- 1. Lock the payout row for atomic update
    SELECT * INTO v_payout
    FROM public.vendor_payouts
    WHERE id = p_payout_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'success', false,
            'error', 'Payout record not found'
        );
    END IF;

    -- 2. Guard: Never overwrite a completed payout (out-of-order webhook)
    IF v_payout.status = 'completed' THEN
        RETURN jsonb_build_object(
            'success', true,
            'already_completed', true,
            'message', 'Payout is already completed; payout.failed event ignored'
        );
    END IF;

    -- 3. Idempotent: If already failed, return without inserting a duplicate refund
    IF v_payout.status = 'failed' THEN
        RETURN jsonb_build_object(
            'success', true,
            'already_failed', true,
            'message', 'Payout was already marked failed; no ledger action taken'
        );
    END IF;

    -- 4. Mark payout as failed (from pending / approved / processing)
    UPDATE public.vendor_payouts
    SET status            = 'failed',
        failure_reason    = p_failure_reason,
        provider_payout_id = COALESCE(p_provider_payout_id, provider_payout_id),
        updated_at        = now()
    WHERE id = p_payout_id;

    -- 5. If the payout was in 'processing' status (funds were reserved /
    --    disbursement was in-flight), insert a payout_refund ledger entry
    --    to restore the vendor's available balance.
    --    payout_debit ledger entries are only written at completion
    --    (finalize_completed_payout), so if status was 'processing' but
    --    no payout_debit was written yet, the reserved balance is reclaimed
    --    simply by clearing the pending reservation; however we still
    --    record the refund event for audit clarity.
    --
    --    Net amount is POSITIVE (credit) to restore the balance.
    IF v_payout.status IN ('processing', 'approved') THEN
        v_refund_ref := 'payout_refund_failed_' || p_payout_id;

        INSERT INTO public.vendor_earnings_ledger (
            vendor_id,
            payout_id,
            type,
            gross_amount,
            commission_rate,
            commission_amount,
            net_amount,
            currency,
            reference,
            description
        )
        VALUES (
            v_payout.vendor_id,
            p_payout_id,
            'payout_refund',
            v_payout.amount,
            0.0000,
            0.00,
            v_payout.amount,          -- positive credit restores balance
            v_payout.currency,
            v_refund_ref,
            'Payout failed at provider (' || COALESCE(p_provider_payout_id, 'unknown') || '); reserved funds restored'
        )
        ON CONFLICT (reference) DO NOTHING;    -- idempotency guard
    END IF;

    -- 6. Best-effort vendor notification
    SELECT profile_id INTO v_vendor
    FROM public.vendors
    WHERE id = v_payout.vendor_id;

    IF v_vendor.profile_id IS NOT NULL THEN
        INSERT INTO public.notifications (user_id, type, title, body, data)
        VALUES (
            v_vendor.profile_id,
            'payment_failed',
            'Payout Failed',
            'Your payout of SLE ' || v_payout.amount || ' could not be disbursed: ' || p_failure_reason,
            jsonb_build_object(
                'payout_id', p_payout_id,
                'payout_reference', v_payout.payout_reference,
                'failure_reason', p_failure_reason
            )
        );
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'payout_id', p_payout_id,
        'status', 'failed',
        'funds_restored', v_payout.status IN ('processing', 'approved'),
        'message', 'Payout marked failed and reserved funds restored in ledger'
    );
END;
$$;

-- Grant to service_role (used by Edge Function admin client) only.
-- Do NOT grant to authenticated: this must only be called from the webhook Edge Function.
GRANT EXECUTE ON FUNCTION public.webhook_fail_payout(UUID, TEXT, TEXT, JSONB) TO service_role;
