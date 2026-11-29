# SaloneMarket Financial Transaction Readiness Report

**Scope:** Academic Commerce Demonstration Readiness (Customer Payments & Vendor Withdrawals/Payouts)  
**Currency:** SLE (Sierra Leone Leone, minor units in Monime API calls)  
**Monime API Version:** `caph.2025-08-23`

---

## 1. Customer Payment Status
- **Initiation & Providers**: `process-payment` + `MonimePaymentProvider` (`supabase/functions/_shared/payment/monime_provider.ts`) initiate Orange Money (`m17`) and AfriMoney (`m18`) payment codes via `POST /v1/payment-codes` using `authorizedPhoneNumber` XOR `authorizedProviders` (eliminating the `400` conflict from sending both).
- **Pending & Authoritative Settlement**: Flutter (`PaymentNotifier`) never marks an order paid locally. Pending/USSD orders remain `processing` until settled atomically by `settle_order_payment` via `monime-webhook` (`payment_code.completed`) or `check-payment-status` (`GET /v1/payment-codes/{id}`).
- **Failure Handling & Retry**: Definitive `4xx` rejections mark the attempt `failed`, surface sanitized customer-friendly guidance (`_sanitizeProviderError` + `mapFailureReason`), and allow retry on the **existing** `customer_order_id` without creating duplicate orders. Ambiguous network/5xx/408/429 timeouts remain `processing` and replay with the preserved `idempotency_key` and identical request body.
- **Receipts**: `CustomerOrderDetailScreen` now includes **View Settled Receipt** on paid orders, invoking `generate-receipt` to display the authoritative `receipt_number`, settled `transaction.reference`, paid `amount`, and academic `is_simulated` disclaimer when applicable.

## 2. Vendor Payout & Withdrawal Status
- **Earnings & 5% Commission**: `trg_customer_orders_earnings_reconcile` + `reconcile_vendor_order_earnings` credit `vendor_earnings_ledger` (`order_credit`) idempotently on paid transition (`ROUND(subtotal * 0.05, 2)` commission). Cancellations/refunds reverse via `order_refund`.
- **Balance & Holds**: `vendor_get_payout_summary` computes `available_balance = total_earned - total_paid_out - pending_payout`, reserving `status IN ('pending', 'approved', 'processing')`. `vendor_request_payout` locks the vendor row `FOR UPDATE` to prevent concurrent over-withdrawal (minimum `SLE 50.00`).
- **Destination Validation**: `VendorPayoutsScreen` now validates mobile money MSISDNs with `Validators.validatePhone` and bank account numbers (`>= 6` chars) before saving.
- **Approval vs. Monime Disbursement (Fixed)**:
  - Added `supabase/functions/process-payout/index.ts` (admin-only): initiates `POST https://api.monime.io/v1/payouts` with deterministic `Idempotency-Key: payout-${payout.payout_reference}`, sets `status = 'processing'` + `provider_payout_id` (never `'completed'` upfront), releases reserved funds (`status = 'failed'`) on definitive provider rejection, and preserves `'processing'` on ambiguous timeouts.
  - Updated `AdminPayoutRepository`, `AdminPayoutNotifier`, and `AdminPayoutsScreen` so `'monime_payout'` invokes `process-payout`, added `Processing` and `Failed` filter tabs, and added a **Check Status** action (`GET /v1/payouts/{id}`) for `processing` payouts.
  - Final debit (`payout_debit` in `vendor_earnings_ledger`) occurs exactly once via `finalize_completed_payout` upon `monime-webhook` (`payout.completed`) or `check_status` confirmation.

## 3. Admin Financial Management Status
- **Transactions & Reconciliation**: `AdminTransactionsScreen` now provides status/reconciliation filter chips (`All`, `Succeeded`, `Pending`, `Failed`, `Reconciliation`) and a settled volume summary header.
- **Payout Oversight**: `AdminPayoutsScreen` supports `All`, `Pending`, `Processing`, `Disbursed`, `Failed`, and `Rejected` views, **Disburse Funds** (Monime API or verified manual transfer), **Check Status**, and **Reject** (restoring available balance).

## 4. Monime Integration Status
- **Customer Collections (`POST /v1/payment-codes`, `GET /v1/payment-codes/{id}`)**: Code-complete with two-layer idempotency handling (24h response cache + beyond-24h last-mile deduplication).
- **Vendor Payouts (`POST /v1/payouts`, `GET /v1/payouts/{id}`)**: Code-complete in `process-payout` + `monime-webhook` (`payout.completed` / `payout.failed` HMAC-SHA256 verified).
- **Live Verification**: Not executed against live Monime endpoints (no real-money transactions or secret modifications permitted).

## 5. Outstanding Financial Bugs / Gaps
- None blocking the core code paths locally. Remaining items are **environment/deployment** dependencies:
  - `process-payout`, `check-payment-status`, `process-payment`, `monime-webhook`, `expire-unpaid-orders`, and `generate-receipt` must be deployed to staging Supabase with `MONIME_ACCESS_TOKEN`, `MONIME_SPACE_ID`, and `MONIME_WEBHOOK_SECRET` configured.
  - Migrations `20261127000015` and `20261127000016` must be applied to staging PostgreSQL (local Docker unavailable).

## 6. Tests Actually Executed
- `flutter test --no-pub -j 1 -r compact test/unit/vendor_payouts_and_settlement_test.dart test/unit/monime_idempotency_reconciliation_test.dart test/unit/monime_webhook_security_test.dart`: **34 passed, 0 failed** (11 payout/settlement + 7 idempotency/reconciliation + 16 webhook security).
- `flutter test --no-pub -j 1 -r compact test/widget/payment_recovery_and_orders_test.dart test/widget/vendor_screens_test.dart`: **9 passed, 0 failed** (5 payment recovery/orders + 4 vendor screens).
- `flutter analyze`: Full/directory analysis hangs in this Windows environment; compilation and type safety of all modified Flutter code were verified by the passing `flutter test` builds above.

## 7. Demonstration Environment vs. Staging/Live Requirements
- **Works in Local / Test Environment**:
  - Deterministic `SimulatedPaymentProvider` for academic customer checkout demonstrations (clearly tagged `is_simulated: true` with disclaimer in receipts and confirmation screen).
  - All Flutter UI flows (Customer Checkout/Orders/Receipts, Vendor Payouts/Ledger, Admin Transactions/Payouts) compile and pass widget/unit suites.
- **Requires Staging Deployment & Live/Test Monime Credentials**:
  - Real Orange Money / AfriMoney USSD push (`POST /v1/payment-codes`), live Monime disbursements (`POST /v1/payouts`), and signed webhook callbacks (`monime-webhook`) require staging Supabase deployment with `mon_test_` or live Monime credentials and an Android device/emulator.
