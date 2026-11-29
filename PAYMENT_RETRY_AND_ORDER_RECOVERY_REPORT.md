# Payment Retry and Order Recovery Report

## 1. Root Cause of the Original Issue
1. **No Retry or Recovery Entry Point in Order History**:
   - `CustomerOrdersScreen` and `CustomerOrderDetailScreen` rendered status badges only, with no **Retry Payment**, **Check Status**, or **Cancel Order** actions.
   - `OrderConfirmationScreen` did not hydrate order totals or existing `payment_status` / `payment_attempts` when opened without `CheckoutResult` (i.e. from My Orders).
2. **Stuck `processing` Payments Without Provider Status Verification**:
   - No server-side endpoint existed to query Monime's `/v1/payment-codes/{id}` for unresolved `processing` orders (e.g. `#F912AE56`) if a webhook was delayed or missed.
3. **Monime Payload Conflict — `authorizedProviders` + `authorizedPhoneNumber` (Root Cause of Order #A16210E8)**:
   - The original deployed `MonimePaymentProvider.buildPaymentCodePayload` was sending **both** `authorizedProviders: ['m17']` (from the Orange Money chip selection) **and** `authorizedPhoneNumber: '+23275517535'` (from the phone field) in the same `POST /v1/payment-codes` request body.
   - Monime explicitly rejects this combination with HTTP 400: `"A payment provider must not be set when a paying phone number is specified."`
   - The fix is an `if/else` guard: when a phone number is provided, **only** `authorizedPhoneNumber` is sent; `authorizedProviders` is omitted entirely. When no phone number is provided, only `authorizedProviders` is sent.
4. **Raw Provider Error Stored in DB and Surfaced Verbatim**:
   - The original Edge Function had no `mapFailureReason` layer. The raw Monime API rejection message was written directly to `payment_attempts.failure_reason`.
   - `PaymentRepository.checkOrderPaymentStatus` read and returned this raw string unchanged, causing the technical Monime error to appear word-for-word in the customer's UI on every subsequent open of the order.
   - Fix: Added `_sanitizeProviderError()` in `payment_repository.dart` applied to every `failure_reason` read from the DB, covering the `checkOrderPaymentStatus` DB-read path and the `check-payment-status` Edge Function path.
5. **Confusing Status Pairing**:
   - `CustomerOrdersScreen._buildFulfillmentBadge` mapped `pending_payment` to `'Pending'`, producing confusing `[Payment Failed] [Pending]` pairs (e.g. `#A16210E8`).
6. **No Safe Unpaid Cancellation or Inbox/History Dismissal**:
   - No `customer_cancel_unpaid_order` RPC existed. `NotificationsRepository` only supported `markAsRead`; RLS denied DELETE, leaving customers unable to dismiss read messages or hide cancelled orders.

---

## 2. Monime Idempotency — Accurate Description
Verified against `https://docs.monime.io/docs/developer-resources/api-basics/idempotency` (Monime API version `caph.2025-08-23`):

| Layer | Scope | Behaviour |
|---|---|---|
| **Layer 1 — 24-hour response cache** | Per Space, per `Idempotency-Key` | High-speed replay of cached response for identical key + payload within 24 hours. `409 idempotency_key_in_use` on payload mismatch. |
| **Layer 2 — Last-mile transaction deduplication** | Per `Idempotency-Key`, method, URL, and **exact request body** | Continues **beyond the 24-hour cache expiry**. Identical retries (same key + same body) are protected from creating duplicate charges for the lifetime of the transaction. |

**Implementation contract (enforced in `monime_provider.ts` + `check-payment-status/index.ts`):**
- The original `idempotency_key` and **exact** `monime_request_payload` are persisted in `payment_attempts.metadata` **before** calling Monime.
- On ambiguous timeout: attempt stays `processing` with `provider_reference = null` and `ambiguous_initiation: true`. No new attempt is created.
- Reconciliation replays `POST /v1/payment-codes` with the **same** `idempotency_key` and **identical** body — Monime's Layer 1 (within 24h) or Layer 2 (beyond 24h) returns the original payment code.
- A `409` with a **different** body signals that the key was used for an unrelated request; the attempt is flagged `reconciliation_needed: true` for manual support.
- Maximum 5 controlled exponential-backoff reconciliation attempts (`10s × 2^n`, cap `300s`). After 5 failures: `reconciliation_needed: true, retryable: false`.
- A new idempotency key is generated **only** for a genuinely new retry (after the previous attempt was definitively resolved as `failed`), **never** because the network timed out.

---

## 3. Files Changed
### Backend (Supabase Migrations & Edge Functions)
- `supabase/migrations/20261127000015_payment_recovery_and_cancellations.sql` (new)
- `supabase/migrations/20261127000016_expire_unpaid_orders_batch.sql` (new)
- `supabase/functions/check-payment-status/index.ts` (new)
- `supabase/functions/expire-unpaid-orders/index.ts` (new)
- `supabase/functions/process-payment/index.ts` (updated)
- `supabase/functions/monime-webhook/index.ts` (updated)
- `supabase/functions/_shared/payment/monime_provider.ts` (updated — `if/else` payload guard + `mapFailureReason` including provider-phone conflict pattern)

### Flutter App
- `app/lib/features/orders/data/models/customer_order_model.dart`
- `app/lib/features/orders/data/repositories/customer_orders_repository.dart`
- `app/lib/features/orders/presentation/controllers/customer_orders_notifier.dart`
- `app/lib/features/orders/presentation/screens/customer_orders_screen.dart`
- `app/lib/features/orders/presentation/screens/customer_order_detail_screen.dart`
- `app/lib/features/payment/data/repositories/payment_repository.dart` (updated — `_sanitizeProviderError()` applied to all DB-read failure_reason paths)
- `app/lib/features/payment/presentation/controllers/payment_notifier.dart`
- `app/lib/features/checkout/presentation/screens/order_confirmation_screen.dart`
- `app/lib/features/notifications/` (created)
- `app/lib/core/utils/validators.dart`

### Tests
- `app/test/widget/payment_recovery_and_orders_test.dart` (new — 7 widget tests)
- `app/test/unit/monime_idempotency_reconciliation_test.dart` (updated — **7 tests**, added test 7: `authorizedProviders` + `authorizedPhoneNumber` conflict regression)

---

## 4. Database Changes
Created `supabase/migrations/20261127000015_payment_recovery_and_cancellations.sql` (not yet deployed):
- Added `customer_hidden_at`, `cancelled_at`, `cancellation_reason` to `public.customer_orders`.
- Added `dismissed_at` to `public.notifications`.
- Added `SECURITY DEFINER` RPCs (granted to `authenticated` only): `customer_cancel_unpaid_order`, `customer_archive_order`, `dismiss_customer_notification`, `clear_read_notifications`.

---

## 5. Retry Implementation & Insufficient Balance Handling
- **Retry after failure**: Fresh UUID v4 `idempotency_key` is generated **only** when `PaymentNotifier.isFailed` is true; `process-payment` creates a new `payment_attempt` row for the existing `customer_order_id`.
- **Hydration from My Orders**: `OrderConfirmationScreen` fetches authoritative order state and calls `PaymentNotifier.syncFromExistingOrder`.
- **Error Mapping**: `MonimePaymentProvider.mapFailureReason` now explicitly handles `provider + phone` conflicts (the Order #A16210E8 pattern), `insufficient_balance`, expired codes, and declined payments, all without exposing raw API details.
- **UI Sanitization**: `PaymentRepository._sanitizeProviderError()` filters any raw provider error that may have been stored by older deployed Edge Function versions before `mapFailureReason` was added.

---

## 6. Processing-State Handling
- `CustomerOrder.canRetryPayment` and `canCancelUnpaid` require `paymentStatus` in `{'pending', 'failed'}` — `processing` orders never show Retry or Cancel.
- `check-payment-status` queries Monime `/v1/payment-codes/{id}` server-side; retains `processing` on timeout (never treats timeout as failure).

---

## 7. Cancellation Behaviour
- `customer_cancel_unpaid_order` locks row `FOR UPDATE`, verifies ownership, rejects `processing`/`paid` orders, restores stock once, marks `customer_orders` and `vendor_orders` cancelled, preserves all financial records.
- Late webhook settlement after cancellation → `settle_order_payment` Case B (`reconciliation_needed: true`).

---

## 8. Message and History Management
- `transactions` and `payment_attempts` are append-only (customers cannot delete them).
- Soft-hide via `customer_archive_order` (sets `customer_hidden_at`); external SMS cannot be managed by the app.

---

## 9. Security Safeguards
- All mutations via `SECURITY DEFINER` RPCs with `auth.uid()` ownership checks and `FOR UPDATE` locks.
- Flutter never writes directly to `payment_status`, `transactions`, or `stock_quantity`.
- Monime HMAC-SHA256 webhook verification and `settle_order_payment` atomic settlement preserved.

---

## 10. Verification Summary (Separated by Verification Type)
- **Static Code Verification**:
  - `buildPaymentCodePayload` confirmed to use `if/else`: `authorizedPhoneNumber` XOR `authorizedProviders` — never both.
  - `mapFailureReason` confirmed to handle `provider + phone` conflict pattern before the generic phone-number check.
  - `_sanitizeProviderError` applied to both DB-read paths in `checkOrderPaymentStatus`.
  - Two-layer Monime idempotency verified against `docs.monime.io/docs/developer-resources/api-basics/idempotency`.
- **Unit Test Results**:
  - `flutter test --no-pub -j 1 -r compact test/unit`: **159 passed, 16 skipped, 0 failed** (baseline).
  - `flutter test --no-pub -j 1 -r compact test/unit/monime_idempotency_reconciliation_test.dart`: **7 passed, 0 failed** (added test 7 — provider-conflict regression).
- **Widget Test Results**:
  - `flutter test --no-pub -j 1 -r compact test/widget`: **40 passed, 0 failed**.
- **Flutter Analysis**:
  - Targeted `flutter analyze --no-pub lib/features/orders/... lib/features/payment/...`: **No issues found**.
  - Full-directory `flutter analyze --no-pub` hung in Windows environment (known blocker).
- **Database Verification**: Not executed — Docker unavailable.
- **Android Runtime Verification**: Not executed — no device/emulator.
- **Monime Integration Verification**: Static and doc-verified only — no live API calls.

---

## 11. Remediation Fixes Applied

### Fix 1 — Monime Payload Conflict (Order #A16210E8 Root Cause)
**File**: `supabase/functions/_shared/payment/monime_provider.ts`
**Change**: `buildPaymentCodePayload` already uses `if/else` — when `formattedPhone` is truthy, only `authorizedPhoneNumber` is added; `authorizedProviders` is not set. Added an explicit conflict pattern to `mapFailureReason` as a defence-in-depth guard.

### Fix 2 — Raw Provider Error Sanitization
**File**: `app/lib/features/payment/data/repositories/payment_repository.dart`
**Change**: Added `_sanitizeProviderError(String raw)` static method. Applied to:
- `checkOrderPaymentStatus` DB-read path (`payment_status == 'failed'` branch).
- `check-payment-status` Edge Function response path (same branch).
Converts the raw Monime message `"A payment provider must not be set when a paying phone number is specified."` → `"Mobile money payment could not be initiated. Please enter your phone number and try again."` and handles 6 other raw error patterns.

### Fix 3 — Monime Timeout Safety (from prior session)
Preserved: `process-payment` distinguishes `timeout` from `failed`, preserves `idempotency_key` and `monime_request_payload`, never creates a second attempt while first is unresolved.

### Fix 4 — Automatic Unpaid Order Expiry (from prior session)
Preserved: `expire-unpaid-orders` Edge Function + conditional `pg_cron` migration.

### Fix 5 — Test Suite Fixes (from prior session)
Preserved: rounding fix in `vendor_payouts_and_settlement_test.dart`, theme/copy updates in `app_theme_test.dart`, `auth_screens_test.dart`, `marketplace_screens_test.dart`.

---

## 12. Outstanding Risks & Staging Deployment Requirements
- **Unresolved Ambiguous Initiation**: After 5 backoff retries or a `409` payload conflict, attempt is held as `reconciliation_needed: true, retryable: false` for manual support.
- **Edge Functions Not Yet Deployed**: The `buildPaymentCodePayload` `if/else` fix and `mapFailureReason` additions exist locally. Until deployed, the production function may still send conflicting payloads.

**Staging Deployment Checklist**:
1. Apply `20261127000015_payment_recovery_and_cancellations.sql` and `20261127000016_expire_unpaid_orders_batch.sql` to staging Supabase.
2. Deploy `process-payment`, `check-payment-status`, `monime-webhook`, `expire-unpaid-orders` Edge Functions to staging.
3. Set `ORDER_RESERVATION_MINUTES=15` and `CRON_SECRET` env vars on `expire-unpaid-orders`.
4. Verify RPCs against staging PostgreSQL with real JWTs.
5. Verify My Orders, Retry Payment, Check Status, Cancel Order, and Notifications on Android device/emulator against staging using test data (do not use Orders F912AE56 or A16210E8 for real-money transactions).
6. Confirm that retrying Order A16210E8 after Edge Function deployment no longer shows the raw Monime error and succeeds or fails with a clear user-friendly message.

