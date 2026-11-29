-- ============================================================
-- Migration 018: Lock down internal money-movement RPCs
-- ============================================================
-- PostgreSQL grants EXECUTE on every new function to PUBLIC by default.
-- The functions below are SECURITY DEFINER, perform no caller checks of
-- their own, and are only meant to be called by Edge Functions (service_role)
-- or by other SECURITY DEFINER functions/triggers (which run as the owner and
-- are unaffected by these revokes).
--
-- Before this migration, any client holding the public anon key could e.g.
-- call webhook_fail_payout on a payout that Monime is already disbursing,
-- restoring the vendor's balance and enabling a second withdrawal.
--
-- Callers after this migration:
--   webhook_fail_payout             -> monime-webhook, process-payout (service_role)
--   finalize_completed_payout       -> monime-webhook, process-payout (service_role)
--   reconcile_vendor_order_earnings -> trigger_reconcile_customer_order_earnings (definer)
--   reconcile_vendor_order_refund   -> trigger_reconcile_customer_order_earnings (definer)
--   decrement_stock                 -> checkout RPCs (definer) / service_role
-- ============================================================

REVOKE EXECUTE ON FUNCTION public.webhook_fail_payout(UUID, TEXT, TEXT, JSONB)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.webhook_fail_payout(UUID, TEXT, TEXT, JSONB)
    TO service_role;

REVOKE EXECUTE ON FUNCTION public.finalize_completed_payout(UUID, TEXT, NUMERIC, TEXT, JSONB)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.finalize_completed_payout(UUID, TEXT, NUMERIC, TEXT, JSONB)
    TO service_role;

REVOKE EXECUTE ON FUNCTION public.reconcile_vendor_order_earnings(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_vendor_order_earnings(UUID)
    TO service_role;

REVOKE EXECUTE ON FUNCTION public.reconcile_vendor_order_refund(UUID)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_vendor_order_refund(UUID)
    TO service_role;

REVOKE EXECUTE ON FUNCTION public.decrement_stock(uuid, integer)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.decrement_stock(uuid, integer)
    TO service_role;
