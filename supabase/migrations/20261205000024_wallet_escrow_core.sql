-- ============================================================
-- Migration 024: Wallet, protected (escrow) payments, delivery codes,
--                refunds, vendor promo codes and platform commission
-- ============================================================
-- Money model (all amounts SLE, numeric(12,2)):
--
--   customer wallet  --checkout-->  escrow (vendor_orders.escrow_status='held')
--   escrow  --delivery code accepted-->  vendor balance (net) + platform (commission)
--   escrow  --refund-->  customer wallet
--   vendor balance  --payout-->  vendor mobile money (vendor_payouts)
--   customer wallet --withdrawal--> customer mobile money (wallet_withdrawals)
--
-- Rules enforced here, not in the app:
--   * Every balance change is a ledger row written by a SECURITY DEFINER
--     function, inside one transaction, with a unique reference so a retry
--     cannot apply it twice.
--   * Wallet balance can never go below zero (CHECK + row lock).
--   * A vendor order's escrow ends exactly once: released OR refunded.
--   * Delivery fees are paid in cash to the rider and never enter the ledger.
--   * Commission is charged on what the customer actually paid for products
--     (after the vendor's promo discount).
-- ============================================================

-- ------------------------------------------------------------
-- 0. Small helpers
-- ------------------------------------------------------------
ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_type_check;
ALTER TABLE public.notifications ADD CONSTRAINT notifications_type_check CHECK (type IN (
    'order_placed', 'order_confirmed', 'order_shipped', 'order_delivered',
    'payment_received', 'payment_failed', 'review_received',
    'vendor_approved', 'vendor_suspended', 'system',
    'wallet', 'refund', 'delivery', 'payout', 'promo'
));

ALTER TABLE public.customer_orders DROP CONSTRAINT IF EXISTS customer_orders_payment_method_check;
ALTER TABLE public.customer_orders ADD CONSTRAINT customer_orders_payment_method_check
    CHECK (payment_method IN ('simulated', 'mobile_money', 'cash_on_delivery', 'wallet'));

CREATE OR REPLACE FUNCTION public._notify(
    p_user_id uuid, p_type text, p_title text, p_body text, p_data jsonb DEFAULT '{}'::jsonb
) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
    INSERT INTO public.notifications (user_id, type, title, body, data)
    SELECT p_user_id, p_type, p_title, p_body, COALESCE(p_data, '{}'::jsonb)
    WHERE p_user_id IS NOT NULL;
$$;

CREATE OR REPLACE FUNCTION public._money(p numeric) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT 'SLE ' || to_char(p, 'FM999,999,990.00') $$;

CREATE OR REPLACE FUNCTION public._short(p uuid) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT upper(substr(p::text, 1, 8)) $$;

-- Generic append-only guard for ledgers.
CREATE OR REPLACE FUNCTION public._prevent_ledger_mutation() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION '% is append-only', TG_TABLE_NAME USING ERRCODE = 'insufficient_privilege';
END;
$$;

-- ------------------------------------------------------------
-- 1. Wallets and the wallet ledger
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.wallets (
    user_id     uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE RESTRICT,
    balance     numeric(12,2) NOT NULL DEFAULT 0 CHECK (balance >= 0),
    currency    text NOT NULL DEFAULT 'SLE' CHECK (currency = 'SLE'),
    is_frozen   boolean NOT NULL DEFAULT false,
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.wallet_transactions (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             uuid NOT NULL REFERENCES public.wallets(user_id) ON DELETE RESTRICT,
    type                text NOT NULL CHECK (type IN (
                            'topup', 'purchase', 'refund',
                            'withdrawal', 'withdrawal_reversal', 'adjustment')),
    amount              numeric(12,2) NOT NULL CHECK (amount <> 0),   -- signed
    balance_after       numeric(12,2) NOT NULL CHECK (balance_after >= 0),
    reference           text NOT NULL UNIQUE,
    customer_order_id   uuid REFERENCES public.customer_orders(id) ON DELETE SET NULL,
    vendor_order_id     uuid REFERENCES public.vendor_orders(id) ON DELETE SET NULL,
    topup_id            uuid,
    withdrawal_id       uuid,
    description         text NOT NULL,
    created_by          uuid REFERENCES public.profiles(id),
    created_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_wallet_tx_user ON public.wallet_transactions (user_id, created_at DESC);

DROP TRIGGER IF EXISTS trg_wallet_tx_immutable ON public.wallet_transactions;
CREATE TRIGGER trg_wallet_tx_immutable BEFORE UPDATE OR DELETE ON public.wallet_transactions
    FOR EACH ROW EXECUTE FUNCTION public._prevent_ledger_mutation();

ALTER TABLE public.wallets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wallet_transactions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS wallets_select_own ON public.wallets;
CREATE POLICY wallets_select_own ON public.wallets FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS wallet_tx_select_own ON public.wallet_transactions;
CREATE POLICY wallet_tx_select_own ON public.wallet_transactions FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR public.is_admin());

-- The only way a wallet balance changes. Idempotent on p_reference.
-- Returns the ledger row id. Raises when the balance would go negative.
CREATE OR REPLACE FUNCTION public._wallet_post(
    p_user_id uuid, p_amount numeric, p_type text, p_reference text, p_description text,
    p_customer_order_id uuid DEFAULT NULL, p_vendor_order_id uuid DEFAULT NULL,
    p_topup_id uuid DEFAULT NULL, p_withdrawal_id uuid DEFAULT NULL, p_created_by uuid DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_wallet   public.wallets%ROWTYPE;
    v_existing uuid;
    v_id       uuid;
BEGIN
    IF p_amount IS NULL OR p_amount = 0 THEN
        RAISE EXCEPTION 'Wallet amount must be non-zero' USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.wallets (user_id) VALUES (p_user_id) ON CONFLICT (user_id) DO NOTHING;
    SELECT * INTO v_wallet FROM public.wallets WHERE user_id = p_user_id FOR UPDATE;

    SELECT id INTO v_existing FROM public.wallet_transactions WHERE reference = p_reference;
    IF FOUND THEN
        RETURN v_existing;               -- idempotent replay
    END IF;

    IF p_amount < 0 AND v_wallet.is_frozen THEN
        RAISE EXCEPTION 'This wallet is frozen. Please contact support.' USING ERRCODE = 'check_violation';
    END IF;
    IF v_wallet.balance + p_amount < 0 THEN
        RAISE EXCEPTION 'Insufficient wallet balance: you have %, this needs %',
            public._money(v_wallet.balance), public._money(-p_amount)
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.wallets SET balance = balance + p_amount, updated_at = now()
     WHERE user_id = p_user_id;

    INSERT INTO public.wallet_transactions (
        user_id, type, amount, balance_after, reference, customer_order_id,
        vendor_order_id, topup_id, withdrawal_id, description, created_by
    ) VALUES (
        p_user_id, p_type, p_amount, v_wallet.balance + p_amount, p_reference,
        p_customer_order_id, p_vendor_order_id, p_topup_id, p_withdrawal_id,
        p_description, p_created_by
    ) RETURNING id INTO v_id;
    RETURN v_id;
END;
$$;

-- ------------------------------------------------------------
-- 2. Wallet top-ups (Monime payment codes)
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.wallet_topups (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
    amount              numeric(12,2) NOT NULL CHECK (amount >= 1 AND amount <= 50000),
    status              text NOT NULL DEFAULT 'pending' CHECK (status IN (
                            'pending', 'processing', 'succeeded', 'failed', 'expired')),
    provider            text NOT NULL CHECK (provider IN ('orange_money', 'afrimoney', 'mobile_money')),
    phone_number        text,
    provider_reference  text UNIQUE,
    ussd_code           text,
    expires_at          timestamptz,
    idempotency_key     text NOT NULL,
    failure_reason      text,
    metadata            jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at          timestamptz NOT NULL DEFAULT now(),
    completed_at        timestamptz,
    UNIQUE (user_id, idempotency_key)
);
CREATE INDEX IF NOT EXISTS idx_wallet_topups_user ON public.wallet_topups (user_id, created_at DESC);
ALTER TABLE public.wallet_topups ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS wallet_topups_select_own ON public.wallet_topups;
CREATE POLICY wallet_topups_select_own ON public.wallet_topups FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR public.is_admin());

-- Called by the wallet-topup Edge Function (service role) before Monime.
CREATE OR REPLACE FUNCTION public.create_wallet_topup(
    p_user_id uuid, p_amount numeric, p_provider text, p_phone text, p_idempotency_key text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_row   public.wallet_topups%ROWTYPE;
    v_today numeric;
BEGIN
    SELECT * INTO v_row FROM public.wallet_topups
     WHERE user_id = p_user_id AND idempotency_key = p_idempotency_key;
    IF FOUND THEN
        RETURN to_jsonb(v_row) || jsonb_build_object('idempotent_replay', true);
    END IF;

    IF p_amount IS NULL OR p_amount < 1 OR p_amount > 50000 THEN
        RAISE EXCEPTION 'Top-up amount must be between SLE 1 and SLE 50,000' USING ERRCODE = 'check_violation';
    END IF;

    -- Daily limit per customer (fraud / mistake protection).
    SELECT COALESCE(SUM(amount), 0) INTO v_today FROM public.wallet_topups
     WHERE user_id = p_user_id AND status = 'succeeded' AND created_at > now() - interval '24 hours';
    IF v_today + p_amount > 100000 THEN
        RAISE EXCEPTION 'Daily top-up limit of SLE 100,000 reached' USING ERRCODE = 'check_violation';
    END IF;

    -- At most 3 unresolved top-ups at once.
    IF (SELECT count(*) FROM public.wallet_topups
         WHERE user_id = p_user_id AND status IN ('pending', 'processing')
           AND created_at > now() - interval '1 hour') >= 3 THEN
        RAISE EXCEPTION 'You have top-ups waiting for approval. Approve or wait for them to expire first.'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.wallets (user_id) VALUES (p_user_id) ON CONFLICT DO NOTHING;
    INSERT INTO public.wallet_topups (user_id, amount, provider, phone_number, idempotency_key, status)
    VALUES (p_user_id, round(p_amount, 2), p_provider, p_phone, p_idempotency_key, 'processing')
    RETURNING * INTO v_row;
    RETURN to_jsonb(v_row) || jsonb_build_object('idempotent_replay', false);
END;
$$;

-- Final outcome of a top-up, from the Monime webhook or a status poll.
-- Credits the wallet exactly once.
CREATE OR REPLACE FUNCTION public.settle_wallet_topup(
    p_topup_id uuid, p_status text, p_amount numeric, p_provider_reference text,
    p_failure_reason text DEFAULT NULL, p_metadata jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_row     public.wallet_topups%ROWTYPE;
    v_balance numeric;
BEGIN
    IF p_status NOT IN ('succeeded', 'failed', 'expired') THEN
        RAISE EXCEPTION 'Invalid top-up status %', p_status USING ERRCODE = 'check_violation';
    END IF;
    SELECT * INTO v_row FROM public.wallet_topups WHERE id = p_topup_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Top-up % not found', p_topup_id USING ERRCODE = 'no_data_found';
    END IF;

    IF v_row.status = 'succeeded' THEN
        RETURN jsonb_build_object('success', true, 'idempotent_replay', true, 'status', 'succeeded');
    END IF;

    IF p_status = 'succeeded' THEN
        IF p_amount IS NULL OR abs(p_amount - v_row.amount) > 0.01 THEN
            RAISE EXCEPTION 'Top-up amount mismatch: expected %, provider reported %', v_row.amount, p_amount
                USING ERRCODE = 'check_violation';
        END IF;
        -- A payment that arrives after we marked the top-up expired is still credited:
        -- the customer's money did arrive.
        UPDATE public.wallet_topups
           SET status = 'succeeded', completed_at = now(),
               provider_reference = COALESCE(p_provider_reference, provider_reference),
               failure_reason = NULL, metadata = metadata || COALESCE(p_metadata, '{}'::jsonb)
         WHERE id = p_topup_id;
        PERFORM public._wallet_post(v_row.user_id, v_row.amount, 'topup', 'TOPUP-' || v_row.id,
            'Wallet top-up via ' || replace(initcap(replace(v_row.provider, '_', ' ')), 'Afrimoney', 'Africell Money'),
            p_topup_id => v_row.id);
        SELECT balance INTO v_balance FROM public.wallets WHERE user_id = v_row.user_id;
        PERFORM public._notify(v_row.user_id, 'wallet', 'Wallet topped up',
            public._money(v_row.amount) || ' was added to your SaloneMarket wallet. New balance: ' || public._money(v_balance) || '.',
            jsonb_build_object('topup_id', v_row.id, 'amount', v_row.amount, 'balance', v_balance));
        RETURN jsonb_build_object('success', true, 'status', 'succeeded', 'balance', v_balance);
    END IF;

    IF v_row.status IN ('failed', 'expired') THEN
        RETURN jsonb_build_object('success', false, 'idempotent_replay', true, 'status', v_row.status);
    END IF;

    UPDATE public.wallet_topups
       SET status = p_status, completed_at = now(), failure_reason = p_failure_reason,
           provider_reference = COALESCE(p_provider_reference, provider_reference),
           metadata = metadata || COALESCE(p_metadata, '{}'::jsonb)
     WHERE id = p_topup_id;
    PERFORM public._notify(v_row.user_id, 'wallet', 'Top-up not completed',
        'Your top-up of ' || public._money(v_row.amount) || ' was not completed. No money was taken.',
        jsonb_build_object('topup_id', v_row.id));
    RETURN jsonb_build_object('success', false, 'status', p_status);
END;
$$;

-- ------------------------------------------------------------
-- 3. Vendor promo codes
-- ------------------------------------------------------------
ALTER TABLE public.promotions
    ADD COLUMN IF NOT EXISTS vendor_id           uuid REFERENCES public.vendors(id) ON DELETE CASCADE,
    ADD COLUMN IF NOT EXISTS usage_limit         integer CHECK (usage_limit IS NULL OR usage_limit > 0),
    ADD COLUMN IF NOT EXISTS per_customer_limit  integer NOT NULL DEFAULT 1 CHECK (per_customer_limit > 0),
    ADD COLUMN IF NOT EXISTS used_count          integer NOT NULL DEFAULT 0 CHECK (used_count >= 0),
    ADD COLUMN IF NOT EXISTS deleted_at          timestamptz,
    ADD COLUMN IF NOT EXISTS updated_at          timestamptz NOT NULL DEFAULT now();

-- Codes are unique per shop (two shops may both use "WELCOME10").
ALTER TABLE public.promotions DROP CONSTRAINT IF EXISTS promotions_code_key;
CREATE UNIQUE INDEX IF NOT EXISTS uq_promotions_vendor_code
    ON public.promotions (COALESCE(vendor_id, '00000000-0000-0000-0000-000000000000'::uuid), upper(code))
    WHERE deleted_at IS NULL;

-- Platform-wide promos would be paid by the platform; not supported yet.
UPDATE public.promotions SET is_active = false WHERE vendor_id IS NULL;

CREATE TABLE IF NOT EXISTS public.promotion_redemptions (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    promotion_id     uuid NOT NULL REFERENCES public.promotions(id) ON DELETE RESTRICT,
    customer_id      uuid NOT NULL REFERENCES public.profiles(id),
    vendor_order_id  uuid NOT NULL UNIQUE REFERENCES public.vendor_orders(id),
    discount_amount  numeric(12,2) NOT NULL CHECK (discount_amount > 0),
    reversed_at      timestamptz,
    created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_promo_redemptions_promo_customer
    ON public.promotion_redemptions (promotion_id, customer_id);
ALTER TABLE public.promotion_redemptions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS promo_redemptions_select ON public.promotion_redemptions;
CREATE POLICY promo_redemptions_select ON public.promotion_redemptions FOR SELECT TO authenticated
    USING (customer_id = auth.uid() OR public.is_admin()
           OR promotion_id IN (SELECT p.id FROM public.promotions p JOIN public.vendors v ON v.id = p.vendor_id
                               WHERE v.profile_id = auth.uid()));

-- Customers must not be able to list every shop's codes; they type a code
-- and the checkout validates it. Vendors see their own, admins see all.
DROP POLICY IF EXISTS "promotions_read_public" ON public.promotions;
DROP POLICY IF EXISTS promotions_vendor_select ON public.promotions;
CREATE POLICY promotions_vendor_select ON public.promotions FOR SELECT TO authenticated
    USING (vendor_id IN (SELECT id FROM public.vendors WHERE profile_id = auth.uid()) OR public.is_admin());

-- Computes the discount a code gives on one shop's subtotal. Does not lock or
-- record anything; used both for the "Apply" preview and inside checkout.
CREATE OR REPLACE FUNCTION public._promo_discount(p_promo public.promotions, p_customer_id uuid, p_subtotal numeric)
RETURNS numeric
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_discount numeric(12,2);
    v_uses     int;
BEGIN
    IF NOT p_promo.is_active OR p_promo.deleted_at IS NOT NULL THEN
        RAISE EXCEPTION 'Promo code % is not active', p_promo.code USING ERRCODE = 'check_violation';
    END IF;
    IF now() < p_promo.starts_at THEN
        RAISE EXCEPTION 'Promo code % starts on %', p_promo.code, to_char(p_promo.starts_at, 'DD Mon YYYY') USING ERRCODE = 'check_violation';
    END IF;
    IF p_promo.expires_at IS NOT NULL AND now() > p_promo.expires_at THEN
        RAISE EXCEPTION 'Promo code % has expired', p_promo.code USING ERRCODE = 'check_violation';
    END IF;
    IF p_promo.usage_limit IS NOT NULL AND p_promo.used_count >= p_promo.usage_limit THEN
        RAISE EXCEPTION 'Promo code % has been fully used', p_promo.code USING ERRCODE = 'check_violation';
    END IF;
    SELECT count(*) INTO v_uses FROM public.promotion_redemptions
     WHERE promotion_id = p_promo.id AND customer_id = p_customer_id AND reversed_at IS NULL;
    IF v_uses >= p_promo.per_customer_limit THEN
        RAISE EXCEPTION 'You have already used promo code %', p_promo.code USING ERRCODE = 'check_violation';
    END IF;
    IF p_subtotal < p_promo.min_order_amount THEN
        RAISE EXCEPTION 'Promo code % needs a minimum of % from this shop', p_promo.code, public._money(p_promo.min_order_amount)
            USING ERRCODE = 'check_violation';
    END IF;

    IF p_promo.discount_type = 'percentage' THEN
        v_discount := round(p_subtotal * least(p_promo.discount_value, 100) / 100.0, 2);
        IF p_promo.max_discount_amount IS NOT NULL THEN
            v_discount := least(v_discount, p_promo.max_discount_amount);
        END IF;
    ELSE
        v_discount := p_promo.discount_value;
    END IF;
    -- Never discount the whole order: the customer always pays at least SLE 1.
    RETURN greatest(0, least(v_discount, p_subtotal - 1));
END;
$$;

-- Preview for the checkout "Apply" button. Returns the shop it applies to and
-- the discount on the customer's current cart for that shop.
CREATE OR REPLACE FUNCTION public.preview_promo_code(p_code text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid      uuid := auth.uid();
    v_promo    public.promotions%ROWTYPE;
    v_subtotal numeric;
    v_discount numeric;
    v_shop     text;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    -- Match the code against shops that are in this customer's cart.
    SELECT p.* INTO v_promo
      FROM public.promotions p
     WHERE upper(p.code) = upper(trim(p_code)) AND p.deleted_at IS NULL AND p.vendor_id IN (
            SELECT ci.vendor_id FROM public.cart_items ci JOIN public.carts c ON c.id = ci.cart_id
             WHERE c.customer_id = v_uid)
     LIMIT 1;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('valid', false, 'message', 'This code is not valid for the shops in your cart.');
    END IF;

    SELECT COALESCE(sum(round(pr.price * ci.quantity, 2)), 0) INTO v_subtotal
      FROM public.cart_items ci JOIN public.carts c ON c.id = ci.cart_id
      JOIN public.products pr ON pr.id = ci.product_id
     WHERE c.customer_id = v_uid AND ci.vendor_id = v_promo.vendor_id;

    BEGIN
        v_discount := public._promo_discount(v_promo, v_uid, v_subtotal);
    EXCEPTION WHEN check_violation THEN
        RETURN jsonb_build_object('valid', false, 'message', SQLERRM);
    END;
    SELECT shop_name INTO v_shop FROM public.vendors WHERE id = v_promo.vendor_id;
    RETURN jsonb_build_object('valid', true, 'code', upper(v_promo.code), 'vendor_id', v_promo.vendor_id,
        'shop_name', v_shop, 'discount_amount', v_discount, 'shop_subtotal', v_subtotal,
        'message', public._money(v_discount) || ' off your items from ' || v_shop);
END;
$$;

-- Vendor promo management.
CREATE OR REPLACE FUNCTION public.vendor_save_promotion(
    p_promotion_id uuid, p_code text, p_description text, p_discount_type text, p_discount_value numeric,
    p_min_order_amount numeric, p_max_discount_amount numeric, p_starts_at timestamptz, p_expires_at timestamptz,
    p_usage_limit integer, p_per_customer_limit integer, p_is_active boolean
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vendor public.vendors%ROWTYPE;
    v_id     uuid;
    v_code   text := upper(regexp_replace(COALESCE(p_code, ''), '\s', '', 'g'));
BEGIN
    SELECT * INTO v_vendor FROM public.vendors WHERE profile_id = auth.uid();
    IF NOT FOUND OR v_vendor.status <> 'active' THEN
        RAISE EXCEPTION 'Only active shops can manage promo codes' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF v_code !~ '^[A-Z0-9_-]{3,20}$' THEN
        RAISE EXCEPTION 'Code must be 3-20 letters, numbers, - or _' USING ERRCODE = 'check_violation';
    END IF;
    IF p_discount_type NOT IN ('percentage', 'fixed_amount') OR p_discount_value IS NULL OR p_discount_value <= 0 THEN
        RAISE EXCEPTION 'Enter a valid discount' USING ERRCODE = 'check_violation';
    END IF;
    IF p_discount_type = 'percentage' AND p_discount_value > 90 THEN
        RAISE EXCEPTION 'Percentage discounts can be at most 90%%' USING ERRCODE = 'check_violation';
    END IF;
    IF p_expires_at IS NOT NULL AND p_expires_at <= COALESCE(p_starts_at, now()) THEN
        RAISE EXCEPTION 'End date must be after the start date' USING ERRCODE = 'check_violation';
    END IF;

    IF p_promotion_id IS NULL THEN
        INSERT INTO public.promotions (vendor_id, code, description, discount_type, discount_value,
            min_order_amount, max_discount_amount, starts_at, expires_at, usage_limit, per_customer_limit, is_active)
        VALUES (v_vendor.id, v_code, p_description, p_discount_type, round(p_discount_value, 2),
            COALESCE(p_min_order_amount, 0), p_max_discount_amount, COALESCE(p_starts_at, now()), p_expires_at,
            p_usage_limit, COALESCE(p_per_customer_limit, 1), COALESCE(p_is_active, true))
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.promotions SET code = v_code, description = p_description, discount_type = p_discount_type,
            discount_value = round(p_discount_value, 2), min_order_amount = COALESCE(p_min_order_amount, 0),
            max_discount_amount = p_max_discount_amount, starts_at = COALESCE(p_starts_at, starts_at),
            expires_at = p_expires_at, usage_limit = p_usage_limit,
            per_customer_limit = COALESCE(p_per_customer_limit, 1), is_active = COALESCE(p_is_active, is_active),
            updated_at = now()
         WHERE id = p_promotion_id AND vendor_id = v_vendor.id AND deleted_at IS NULL
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN RAISE EXCEPTION 'Promo code not found' USING ERRCODE = 'no_data_found'; END IF;
    END IF;
    RETURN jsonb_build_object('success', true, 'promotion_id', v_id, 'code', v_code);
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'You already have a promo code called %', v_code USING ERRCODE = 'unique_violation';
END;
$$;

-- Soft delete: past orders keep pointing at the code.
CREATE OR REPLACE FUNCTION public.vendor_delete_promotion(p_promotion_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    UPDATE public.promotions SET deleted_at = now(), is_active = false, updated_at = now()
     WHERE id = p_promotion_id AND deleted_at IS NULL
       AND vendor_id IN (SELECT id FROM public.vendors WHERE profile_id = auth.uid());
    IF NOT FOUND THEN RAISE EXCEPTION 'Promo code not found' USING ERRCODE = 'no_data_found'; END IF;
    RETURN jsonb_build_object('success', true);
END;
$$;

-- ------------------------------------------------------------
-- 4. Escrow, delivery and refund columns on vendor orders
-- ------------------------------------------------------------
ALTER TABLE public.vendor_orders
    ADD COLUMN IF NOT EXISTS escrow_status          text NOT NULL DEFAULT 'none'
        CHECK (escrow_status IN ('none', 'legacy', 'held', 'released', 'refunded')),
    ADD COLUMN IF NOT EXISTS gross_subtotal         numeric(12,2),
    ADD COLUMN IF NOT EXISTS discount_amount        numeric(12,2) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
    ADD COLUMN IF NOT EXISTS promotion_id           uuid REFERENCES public.promotions(id),
    ADD COLUMN IF NOT EXISTS commission_rate        numeric(5,4),
    ADD COLUMN IF NOT EXISTS dispatched_at          timestamptz,
    ADD COLUMN IF NOT EXISTS delivered_at           timestamptz,
    ADD COLUMN IF NOT EXISTS escrow_settled_at      timestamptz,
    ADD COLUMN IF NOT EXISTS cancelled_at           timestamptz,
    ADD COLUMN IF NOT EXISTS cancellation_reason    text,
    ADD COLUMN IF NOT EXISTS cancelled_by           text CHECK (cancelled_by IN ('customer', 'vendor', 'admin', 'system')),
    ADD COLUMN IF NOT EXISTS code_attempts          integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS code_locked_until      timestamptz,
    ADD COLUMN IF NOT EXISTS vendor_hidden_at       timestamptz;

-- Orders paid by direct mobile money before this release were credited to the
-- vendor at payment time. Mark them so delivery doesn't credit them again.
UPDATE public.vendor_orders vo SET escrow_status = 'legacy'
  FROM public.customer_orders co
 WHERE co.id = vo.customer_order_id AND co.payment_status = 'paid' AND vo.escrow_status = 'none';

CREATE INDEX IF NOT EXISTS idx_vendor_orders_escrow ON public.vendor_orders (escrow_status, status, created_at);

-- Vendors used to be able to UPDATE their vendor_orders rows directly, which
-- would let them mark an order delivered without the customer's code.
-- Every change now goes through the functions below.
DROP POLICY IF EXISTS "vendor_orders_update_vendor" ON public.vendor_orders;

-- One active 6-digit code per vendor order, readable only by its customer.
CREATE TABLE IF NOT EXISTS public.delivery_codes (
    vendor_order_id  uuid PRIMARY KEY REFERENCES public.vendor_orders(id) ON DELETE CASCADE,
    customer_id      uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    code             text NOT NULL CHECK (code ~ '^[0-9]{6}$'),
    created_at       timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.delivery_codes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS delivery_codes_customer_only ON public.delivery_codes;
CREATE POLICY delivery_codes_customer_only ON public.delivery_codes FOR SELECT TO authenticated
    USING (customer_id = auth.uid());

CREATE OR REPLACE FUNCTION public._new_delivery_code() RETURNS text
LANGUAGE sql VOLATILE SET search_path = public, extensions, pg_temp AS $$
    SELECT lpad(((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
$$;

-- Platform commission ledger (the admin's 5%).
CREATE TABLE IF NOT EXISTS public.platform_ledger (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    type             text NOT NULL CHECK (type IN ('commission', 'commission_reversal', 'adjustment')),
    amount           numeric(12,2) NOT NULL,
    vendor_order_id  uuid REFERENCES public.vendor_orders(id) ON DELETE SET NULL,
    vendor_id        uuid REFERENCES public.vendors(id),
    reference        text NOT NULL UNIQUE,
    description      text NOT NULL,
    created_at       timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.platform_ledger ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS platform_ledger_admin ON public.platform_ledger;
CREATE POLICY platform_ledger_admin ON public.platform_ledger FOR SELECT TO authenticated USING (public.is_admin());
DROP TRIGGER IF EXISTS trg_platform_ledger_immutable ON public.platform_ledger;
CREATE TRIGGER trg_platform_ledger_immutable BEFORE UPDATE OR DELETE ON public.platform_ledger
    FOR EACH ROW EXECUTE FUNCTION public._prevent_ledger_mutation();

-- Vendors are no longer credited when an order is paid; only when the
-- customer's delivery code is accepted (or an admin releases a dispute).
CREATE OR REPLACE FUNCTION public.trigger_reconcile_customer_order_earnings()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    RETURN NEW;
END;
$$;

-- Keeps customer_orders.status in step with its vendor orders.
CREATE OR REPLACE FUNCTION public._sync_customer_order_status(p_customer_order_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_total int; v_delivered int; v_cancelled int; v_refunded numeric;
BEGIN
    SELECT count(*), count(*) FILTER (WHERE status = 'delivered'), count(*) FILTER (WHERE status = 'cancelled')
      INTO v_total, v_delivered, v_cancelled
      FROM public.vendor_orders WHERE customer_order_id = p_customer_order_id;
    UPDATE public.customer_orders SET
        status = CASE
            WHEN v_cancelled = v_total THEN 'cancelled'
            WHEN v_delivered + v_cancelled = v_total THEN 'fulfilled'
            WHEN v_delivered > 0 THEN 'partially_fulfilled'
            ELSE status END,
        payment_status = CASE WHEN v_cancelled = v_total AND payment_method = 'wallet' THEN 'refunded' ELSE payment_status END,
        cancelled_at = CASE WHEN v_cancelled = v_total THEN COALESCE(cancelled_at, now()) ELSE cancelled_at END,
        updated_at = now()
     WHERE id = p_customer_order_id;
END;
$$;

-- ------------------------------------------------------------
-- 5. Checkout paid from the wallet
-- ------------------------------------------------------------
-- p_promo_codes: optional array of codes; each applies only to its own shop.
-- p_delivery: optional {"area_id":..., "latitude":..., "longitude":...,
--             "landmark":..., "fees": {"<vendor_id>": 25}} saved for the vendor.
CREATE OR REPLACE FUNCTION public.wallet_checkout(
    p_idempotency_key     text,
    p_shipping_address_id uuid DEFAULT NULL,
    p_notes               text DEFAULT NULL,
    p_promo_codes         text[] DEFAULT NULL,
    p_delivery            jsonb DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid          uuid := auth.uid();
    v_key          text;
    v_existing     RECORD;
    v_cart_id      uuid;
    v_line         RECORD;
    v_vendor       RECORD;
    v_promo        public.promotions%ROWTYPE;
    v_code         text;
    v_discount     numeric(12,2);
    v_net          numeric(12,2);
    v_commission   numeric(12,2);
    v_order_id     uuid;
    v_vo_id        uuid;
    v_vo_ids       uuid[] := ARRAY[]::uuid[];
    v_gross_total  numeric(12,2) := 0;
    v_total        numeric(12,2) := 0;
    v_discount_tot numeric(12,2) := 0;
    v_balance      numeric(12,2);
    v_fee          numeric(12,2);
    v_used_codes   text[] := ARRAY[]::text[];
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF p_idempotency_key IS NULL OR length(p_idempotency_key) < 8 THEN
        RAISE EXCEPTION 'A checkout key is required' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF NOT (SELECT is_active FROM public.profiles WHERE id = v_uid) THEN
        RAISE EXCEPTION 'Your account is suspended' USING ERRCODE = 'insufficient_privilege';
    END IF;
    v_key := 'wallet:' || v_uid || ':' || p_idempotency_key;

    -- Serialise this customer's checkouts on their wallet row, then check the
    -- idempotency log (a double tap returns the first order).
    INSERT INTO public.wallets (user_id) VALUES (v_uid) ON CONFLICT DO NOTHING;
    PERFORM 1 FROM public.wallets WHERE user_id = v_uid FOR UPDATE;
    SELECT customer_order_id, vendor_order_ids, total INTO v_existing
      FROM public.checkout_idempotency_log WHERE key = v_key;
    IF FOUND THEN
        SELECT balance INTO v_balance FROM public.wallets WHERE user_id = v_uid;
        RETURN jsonb_build_object('success', true, 'idempotent_replay', true,
            'customer_order_id', v_existing.customer_order_id,
            'vendor_order_ids', to_jsonb(v_existing.vendor_order_ids),
            'total', v_existing.total, 'wallet_balance', v_balance);
    END IF;

    IF p_shipping_address_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.addresses WHERE id = p_shipping_address_id AND profile_id = v_uid) THEN
        RAISE EXCEPTION 'Delivery address not found' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    SELECT id INTO v_cart_id FROM public.carts WHERE customer_id = v_uid;
    IF v_cart_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.cart_items WHERE cart_id = v_cart_id) THEN
        RAISE EXCEPTION 'Your cart is empty' USING ERRCODE = 'check_violation';
    END IF;

    -- Lock products in a fixed order (avoids deadlocks between checkouts) and
    -- validate with live prices and stock. Client prices are never used.
    FOR v_line IN
        SELECT ci.product_id, ci.quantity, p.name, p.status, p.stock_quantity, p.track_inventory, v.status AS vendor_status
          FROM public.cart_items ci
          JOIN public.products p ON p.id = ci.product_id
          JOIN public.vendors v ON v.id = p.vendor_id
         WHERE ci.cart_id = v_cart_id
         ORDER BY ci.product_id
           FOR UPDATE OF p
    LOOP
        IF v_line.status <> 'active' OR v_line.vendor_status <> 'active' THEN
            RAISE EXCEPTION '"%" is no longer available. Remove it from your cart.', v_line.name USING ERRCODE = 'check_violation';
        END IF;
        IF v_line.track_inventory AND v_line.stock_quantity < v_line.quantity THEN
            RAISE EXCEPTION 'Only % of "%" left in stock', v_line.stock_quantity, v_line.name USING ERRCODE = 'check_violation';
        END IF;
        IF v_line.product_id IN (SELECT id FROM public.products WHERE vendor_id IN (
                SELECT id FROM public.vendors WHERE profile_id = v_uid)) THEN
            RAISE EXCEPTION 'You cannot buy from your own shop' USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;

    INSERT INTO public.customer_orders (customer_id, status, subtotal, delivery_fee, platform_fee, total,
        payment_method, payment_status, shipping_address_id, notes)
    VALUES (v_uid, 'confirmed', 0, 0, 0, 0, 'wallet', 'paid', p_shipping_address_id, left(p_notes, 500))
    RETURNING id INTO v_order_id;

    FOR v_vendor IN
        SELECT p.vendor_id, v.shop_name, v.profile_id, COALESCE(v.commission_rate, 0.05) AS rate,
               sum(round(p.price * ci.quantity, 2))::numeric(12,2) AS gross
          FROM public.cart_items ci
          JOIN public.products p ON p.id = ci.product_id
          JOIN public.vendors v ON v.id = p.vendor_id
         WHERE ci.cart_id = v_cart_id
         GROUP BY p.vendor_id, v.shop_name, v.profile_id, v.commission_rate
         ORDER BY p.vendor_id
    LOOP
        -- Promo code for this shop, if the customer entered one.
        v_discount := 0; v_promo := NULL;
        IF p_promo_codes IS NOT NULL THEN
            SELECT pr.* INTO v_promo FROM public.promotions pr
             WHERE pr.vendor_id = v_vendor.vendor_id AND pr.deleted_at IS NULL
               AND upper(pr.code) IN (SELECT upper(trim(c)) FROM unnest(p_promo_codes) c)
             LIMIT 1 FOR UPDATE;
            IF FOUND THEN
                v_discount := public._promo_discount(v_promo, v_uid, v_vendor.gross);
                v_used_codes := v_used_codes || upper(v_promo.code);
            END IF;
        END IF;

        v_net        := v_vendor.gross - v_discount;
        v_commission := round(v_net * v_vendor.rate, 2);
        v_fee        := COALESCE((p_delivery -> 'fees' ->> v_vendor.vendor_id::text)::numeric, 0);

        INSERT INTO public.vendor_orders (customer_order_id, vendor_id, customer_id, status, subtotal,
            delivery_fee, commission_amount, vendor_payout, escrow_status, gross_subtotal, discount_amount,
            promotion_id, commission_rate)
        VALUES (v_order_id, v_vendor.vendor_id, v_uid, 'confirmed', v_net, greatest(v_fee, 0), v_commission,
            v_net - v_commission, 'held', v_vendor.gross, v_discount, v_promo.id, v_vendor.rate)
        RETURNING id INTO v_vo_id;
        v_vo_ids := v_vo_ids || v_vo_id;

        INSERT INTO public.order_items (vendor_order_id, customer_order_id, product_id, vendor_id, product_name,
            product_image_url, sku, quantity, unit_price, line_total)
        SELECT v_vo_id, v_order_id, p.id, p.vendor_id, p.name,
               (SELECT url FROM public.product_images i WHERE i.product_id = p.id
                 ORDER BY i.is_primary DESC NULLS LAST, i.sort_order NULLS LAST LIMIT 1),
               p.sku, ci.quantity, p.price, round(p.price * ci.quantity, 2)
          FROM public.cart_items ci JOIN public.products p ON p.id = ci.product_id
         WHERE ci.cart_id = v_cart_id AND p.vendor_id = v_vendor.vendor_id;

        IF v_promo.id IS NOT NULL AND v_discount > 0 THEN
            INSERT INTO public.promotion_redemptions (promotion_id, customer_id, vendor_order_id, discount_amount)
            VALUES (v_promo.id, v_uid, v_vo_id, v_discount);
            UPDATE public.promotions SET used_count = used_count + 1 WHERE id = v_promo.id;
        END IF;

        INSERT INTO public.delivery_codes (vendor_order_id, customer_id, code)
        VALUES (v_vo_id, v_uid, public._new_delivery_code());

        PERFORM public._notify(v_vendor.profile_id, 'order_placed', 'New paid order #' || public._short(v_vo_id),
            'A customer paid ' || public._money(v_net) || '. The money is held safely and released to you when you deliver and enter the customer''s delivery code.',
            jsonb_build_object('vendor_order_id', v_vo_id, 'customer_order_id', v_order_id));

        v_gross_total  := v_gross_total + v_vendor.gross;
        v_discount_tot := v_discount_tot + v_discount;
        v_total        := v_total + v_net;
    END LOOP;

    -- Codes typed by the customer that matched no shop in the cart.
    IF p_promo_codes IS NOT NULL THEN
        SELECT c INTO v_code FROM unnest(p_promo_codes) c
         WHERE trim(c) <> '' AND upper(trim(c)) <> ALL (v_used_codes) LIMIT 1;
        IF v_code IS NOT NULL THEN
            RAISE EXCEPTION 'Promo code % is not valid for the shops in your cart', upper(v_code) USING ERRCODE = 'check_violation';
        END IF;
    END IF;

    UPDATE public.customer_orders SET subtotal = v_total, total = v_total,
        delivery_fee = COALESCE((SELECT sum(delivery_fee) FROM public.vendor_orders WHERE customer_order_id = v_order_id), 0),
        updated_at = now()
     WHERE id = v_order_id;
    IF p_delivery IS NOT NULL THEN
        UPDATE public.customer_orders SET delivery_details = p_delivery - 'fees' WHERE id = v_order_id;
    END IF;

    -- Take the money (raises and rolls everything back if the balance is short).
    PERFORM public._wallet_post(v_uid, -v_total, 'purchase', 'PURCHASE-' || v_order_id,
        'Payment for order #' || public._short(v_order_id) || ' (held until delivery)',
        p_customer_order_id => v_order_id);

    UPDATE public.products p SET stock_quantity = p.stock_quantity - ci.quantity, updated_at = now()
      FROM public.cart_items ci
     WHERE ci.cart_id = v_cart_id AND ci.product_id = p.id AND p.track_inventory;

    DELETE FROM public.cart_items WHERE cart_id = v_cart_id;

    INSERT INTO public.checkout_idempotency_log (key, customer_id, customer_order_id, vendor_order_ids, total)
    VALUES (v_key, v_uid, v_order_id, v_vo_ids, v_total);

    SELECT balance INTO v_balance FROM public.wallets WHERE user_id = v_uid;
    PERFORM public._notify(v_uid, 'payment_received', 'Order placed #' || public._short(v_order_id),
        public._money(v_total) || ' was paid from your wallet and is held safely until you receive your items. '
        || 'Your delivery code is in My Delivery Codes. Only share it with the rider once you have your goods.',
        jsonb_build_object('customer_order_id', v_order_id));

    RETURN jsonb_build_object('success', true, 'idempotent_replay', false, 'customer_order_id', v_order_id,
        'vendor_order_ids', to_jsonb(v_vo_ids), 'gross_total', v_gross_total, 'discount_total', v_discount_tot,
        'total', v_total, 'wallet_balance', v_balance);
END;
$$;

ALTER TABLE public.customer_orders ADD COLUMN IF NOT EXISTS delivery_details jsonb;

-- ------------------------------------------------------------
-- 6. Fulfilment: status changes, delivery code, release of funds
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vendor_update_order_status(
    p_vendor_order_id uuid, p_new_status text, p_notes text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo     public.vendor_orders%ROWTYPE;
    v_vendor public.vendors%ROWTYPE;
    v_ok     boolean := false;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found'; END IF;
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vo.vendor_id;
    IF v_vendor.profile_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'You do not own this order' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_new_status = 'delivered' THEN
        RAISE EXCEPTION 'Enter the customer''s delivery code to complete this order' USING ERRCODE = 'check_violation';
    END IF;
    IF p_new_status = 'cancelled' THEN
        RETURN public.vendor_cancel_order(p_vendor_order_id, COALESCE(p_notes, 'Cancelled by the shop'));
    END IF;
    IF v_vo.escrow_status NOT IN ('held', 'legacy') THEN
        RAISE EXCEPTION 'This order is not paid or already closed' USING ERRCODE = 'check_violation';
    END IF;

    v_ok := (v_vo.status = 'confirmed' AND p_new_status IN ('processing', 'ready_for_pickup', 'shipped'))
         OR (v_vo.status = 'processing' AND p_new_status IN ('ready_for_pickup', 'shipped'))
         OR (v_vo.status = 'ready_for_pickup' AND p_new_status = 'shipped');
    IF NOT v_ok THEN
        RAISE EXCEPTION 'Cannot change this order from % to %', v_vo.status, p_new_status USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_orders SET status = p_new_status, notes = COALESCE(p_notes, notes), updated_at = now(),
        dispatched_at = CASE WHEN p_new_status = 'shipped' THEN now() ELSE dispatched_at END
     WHERE id = p_vendor_order_id;

    PERFORM public._notify(v_vo.customer_id,
        CASE WHEN p_new_status = 'shipped' THEN 'order_shipped' ELSE 'order_confirmed' END,
        CASE p_new_status WHEN 'processing' THEN 'Your order is being prepared'
                          WHEN 'ready_for_pickup' THEN 'Your order is packed'
                          ELSE 'Your order is on the way' END,
        v_vendor.shop_name || CASE p_new_status
            WHEN 'processing' THEN ' is preparing your order #' || public._short(v_vo.id) || '.'
            WHEN 'ready_for_pickup' THEN ' has packed your order #' || public._short(v_vo.id) || '.'
            ELSE ' is delivering your order #' || public._short(v_vo.id) || '. Have your delivery code ready, and only give it once you have your items.' END,
        jsonb_build_object('vendor_order_id', v_vo.id, 'customer_order_id', v_vo.customer_order_id, 'status', p_new_status));
    PERFORM public._sync_customer_order_status(v_vo.customer_order_id);
    RETURN jsonb_build_object('success', true, 'vendor_order_id', v_vo.id, 'old_status', v_vo.status, 'new_status', p_new_status);
END;
$$;

-- Moves held money to the vendor (net) and the platform (commission).
CREATE OR REPLACE FUNCTION public._release_escrow(p_vendor_order_id uuid, p_actor text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo     public.vendor_orders%ROWTYPE;
    v_vendor public.vendors%ROWTYPE;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vo.vendor_id;
    IF v_vo.escrow_status NOT IN ('held', 'legacy') THEN
        RAISE EXCEPTION 'Order funds are already %', v_vo.escrow_status USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_orders SET status = 'delivered', delivered_at = now(), updated_at = now(),
        escrow_status = CASE WHEN escrow_status = 'held' THEN 'released' ELSE escrow_status END,
        escrow_settled_at = now()
     WHERE id = p_vendor_order_id;
    DELETE FROM public.delivery_codes WHERE vendor_order_id = p_vendor_order_id;

    IF v_vo.escrow_status = 'held' THEN
        INSERT INTO public.vendor_earnings_ledger (vendor_id, vendor_order_id, customer_order_id, type,
            gross_amount, commission_rate, commission_amount, net_amount, currency, reference, description)
        VALUES (v_vo.vendor_id, v_vo.id, v_vo.customer_order_id, 'order_credit', v_vo.subtotal,
            COALESCE(v_vo.commission_rate, 0.05), v_vo.commission_amount, v_vo.vendor_payout, 'SLE',
            'EARN-' || v_vo.id, 'Delivered order #' || public._short(v_vo.id) || ' (' || p_actor || ')')
        ON CONFLICT (reference) DO NOTHING;
        INSERT INTO public.platform_ledger (type, amount, vendor_order_id, vendor_id, reference, description)
        VALUES ('commission', v_vo.commission_amount, v_vo.id, v_vo.vendor_id, 'COMM-' || v_vo.id,
            'Commission on order #' || public._short(v_vo.id))
        ON CONFLICT (reference) DO NOTHING;

        PERFORM public._notify(v_vendor.profile_id, 'payment_received', 'Delivery confirmed: ' || public._money(v_vo.vendor_payout) || ' added',
            'Order #' || public._short(v_vo.id) || ': customer paid ' || public._money(v_vo.subtotal)
            || ', SaloneMarket fee (' || round(COALESCE(v_vo.commission_rate, 0.05) * 100, 1) || '%) ' || public._money(v_vo.commission_amount)
            || ', added to your balance ' || public._money(v_vo.vendor_payout) || '. You can request a payout any time.',
            jsonb_build_object('vendor_order_id', v_vo.id, 'net', v_vo.vendor_payout, 'commission', v_vo.commission_amount));
    END IF;

    PERFORM public._notify(v_vo.customer_id, 'order_delivered', 'Order delivered',
        'Your order #' || public._short(v_vo.id) || ' from ' || v_vendor.shop_name
        || ' is complete. How did it go? Rate the shop and review your items.',
        jsonb_build_object('vendor_order_id', v_vo.id, 'customer_order_id', v_vo.customer_order_id, 'prompt_review', true));
    PERFORM public._sync_customer_order_status(v_vo.customer_order_id);
    RETURN jsonb_build_object('success', true, 'vendor_order_id', v_vo.id, 'net', v_vo.vendor_payout, 'commission', v_vo.commission_amount);
END;
$$;

-- Vendor enters the customer's code at the door.
CREATE OR REPLACE FUNCTION public.vendor_confirm_delivery(p_vendor_order_id uuid, p_code text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo       public.vendor_orders%ROWTYPE;
    v_owner    uuid;
    v_code     text;
    v_attempts int;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found'; END IF;
    SELECT profile_id INTO v_owner FROM public.vendors WHERE id = v_vo.vendor_id;
    IF v_owner IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'You do not own this order' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF v_vo.escrow_status = 'legacy' AND v_vo.status <> 'delivered' THEN
        -- Paid before delivery codes existed: no code to check.
        RETURN public._release_escrow(p_vendor_order_id, 'confirmed by shop');
    END IF;
    IF v_vo.escrow_status <> 'held' OR v_vo.status IN ('delivered', 'cancelled') THEN
        RAISE EXCEPTION 'This order is already closed' USING ERRCODE = 'check_violation';
    END IF;
    IF EXISTS (SELECT 1 FROM public.refund_requests WHERE vendor_order_id = v_vo.id AND status IN ('pending', 'escalated')) THEN
        RAISE EXCEPTION 'The customer has asked to cancel this order. Respond to the request first.' USING ERRCODE = 'check_violation';
    END IF;
    IF v_vo.code_locked_until IS NOT NULL AND v_vo.code_locked_until > now() THEN
        RAISE EXCEPTION 'Too many wrong codes. Try again after %', to_char(v_vo.code_locked_until AT TIME ZONE 'Africa/Freetown', 'HH24:MI')
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT code INTO v_code FROM public.delivery_codes WHERE vendor_order_id = v_vo.id;
    IF v_code IS NOT NULL AND v_code = regexp_replace(COALESCE(p_code, ''), '\D', '', 'g') THEN
        UPDATE public.vendor_orders SET code_attempts = 0, code_locked_until = NULL WHERE id = v_vo.id;
        RETURN public._release_escrow(p_vendor_order_id, 'delivery code');
    END IF;

    v_attempts := v_vo.code_attempts + 1;
    IF v_attempts >= 5 THEN
        UPDATE public.vendor_orders SET code_attempts = 0, code_locked_until = now() + interval '30 minutes' WHERE id = v_vo.id;
        PERFORM public._notify(v_vo.customer_id, 'delivery', 'Delivery code locked',
            'Someone entered the wrong delivery code 5 times for order #' || public._short(v_vo.id)
            || '. Your money is still safe. If you didn''t receive your items, don''t share your code.',
            jsonb_build_object('vendor_order_id', v_vo.id));
        RETURN jsonb_build_object('success', false, 'locked', true, 'message', 'Wrong code. Code entry is locked for 30 minutes.');
    END IF;
    UPDATE public.vendor_orders SET code_attempts = v_attempts WHERE id = v_vo.id;
    -- Not RAISE: the attempt counter must be saved.
    RETURN jsonb_build_object('success', false, 'attempts_left', 5 - v_attempts,
        'message', 'Wrong code. ' || (5 - v_attempts) || ' attempts left.');
END;
$$;

-- ------------------------------------------------------------
-- 7. Refunds, cancellations and disputes
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.refund_requests (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_order_id  uuid NOT NULL REFERENCES public.vendor_orders(id),
    customer_id      uuid NOT NULL REFERENCES public.profiles(id),
    kind             text NOT NULL CHECK (kind IN ('cancellation', 'dispute')),
    opened_by        text NOT NULL CHECK (opened_by IN ('customer', 'vendor', 'admin')),
    reason           text NOT NULL,
    status           text NOT NULL DEFAULT 'pending' CHECK (status IN (
                         'pending', 'escalated', 'refunded', 'released', 'rejected', 'withdrawn')),
    vendor_response  text,
    admin_notes      text,
    resolved_by      uuid REFERENCES public.profiles(id),
    resolved_at      timestamptz,
    created_at       timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_refund_requests_open ON public.refund_requests (vendor_order_id)
    WHERE status IN ('pending', 'escalated');
ALTER TABLE public.refund_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS refund_requests_select ON public.refund_requests;
CREATE POLICY refund_requests_select ON public.refund_requests FOR SELECT TO authenticated
    USING (customer_id = auth.uid() OR public.is_admin()
           OR vendor_order_id IN (SELECT vo.id FROM public.vendor_orders vo JOIN public.vendors v ON v.id = vo.vendor_id
                                  WHERE v.profile_id = auth.uid()));

-- Returns held money to the customer's wallet and restocks the items.
CREATE OR REPLACE FUNCTION public._refund_escrow(p_vendor_order_id uuid, p_by text, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo     public.vendor_orders%ROWTYPE;
    v_vendor public.vendors%ROWTYPE;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    SELECT * INTO v_vendor FROM public.vendors WHERE id = v_vo.vendor_id;
    IF v_vo.escrow_status <> 'held' THEN
        RAISE EXCEPTION 'This order can no longer be refunded in the app (funds are %)', v_vo.escrow_status
            USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.vendor_orders SET status = 'cancelled', escrow_status = 'refunded', escrow_settled_at = now(),
        cancelled_at = now(), cancelled_by = p_by, cancellation_reason = left(p_reason, 500), updated_at = now()
     WHERE id = v_vo.id;
    DELETE FROM public.delivery_codes WHERE vendor_order_id = v_vo.id;

    UPDATE public.products p SET stock_quantity = p.stock_quantity + oi.quantity, updated_at = now()
      FROM public.order_items oi
     WHERE oi.vendor_order_id = v_vo.id AND oi.product_id = p.id AND p.track_inventory;

    UPDATE public.promotion_redemptions SET reversed_at = now() WHERE vendor_order_id = v_vo.id AND reversed_at IS NULL;
    IF FOUND THEN
        UPDATE public.promotions SET used_count = greatest(used_count - 1, 0) WHERE id = v_vo.promotion_id;
    END IF;

    PERFORM public._wallet_post(v_vo.customer_id, v_vo.subtotal, 'refund', 'REFUND-' || v_vo.id,
        'Refund for order #' || public._short(v_vo.id) || ' from ' || v_vendor.shop_name,
        p_customer_order_id => v_vo.customer_order_id, p_vendor_order_id => v_vo.id);

    PERFORM public._notify(v_vo.customer_id, 'refund', 'Refund: ' || public._money(v_vo.subtotal) || ' back in your wallet',
        'Order #' || public._short(v_vo.id) || ' from ' || v_vendor.shop_name || ' was cancelled and refunded to your SaloneMarket wallet.',
        jsonb_build_object('vendor_order_id', v_vo.id, 'customer_order_id', v_vo.customer_order_id, 'amount', v_vo.subtotal));
    PERFORM public._notify(v_vendor.profile_id, 'refund', 'Order #' || public._short(v_vo.id) || ' cancelled',
        'This order was cancelled (' || p_by || ': ' || left(p_reason, 120) || '). The customer was refunded and the items are back in stock. Do not deliver it.',
        jsonb_build_object('vendor_order_id', v_vo.id));
    PERFORM public._sync_customer_order_status(v_vo.customer_order_id);
    RETURN jsonb_build_object('success', true, 'refunded', v_vo.subtotal, 'vendor_order_id', v_vo.id);
END;
$$;

-- Customer: cancel one shop's part of an order.
-- Before dispatch: instant refund. After dispatch: a request the shop answers.
CREATE OR REPLACE FUNCTION public.customer_cancel_vendor_order(p_vendor_order_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo     public.vendor_orders%ROWTYPE;
    v_recent int;
    v_owner  uuid;
BEGIN
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Please give a reason' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    IF NOT FOUND OR v_vo.customer_id <> auth.uid() THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;
    IF v_vo.escrow_status <> 'held' THEN
        RAISE EXCEPTION 'This order can''t be cancelled in the app. Contact support.' USING ERRCODE = 'check_violation';
    END IF;

    SELECT count(*) INTO v_recent FROM public.vendor_orders
     WHERE customer_id = auth.uid() AND cancelled_by = 'customer' AND cancelled_at > now() - interval '7 days';
    IF v_recent >= 5 THEN
        RAISE EXCEPTION 'You have cancelled 5 orders this week. Please contact support to cancel more.' USING ERRCODE = 'check_violation';
    END IF;

    IF v_vo.status IN ('confirmed', 'processing') THEN
        RETURN public._refund_escrow(v_vo.id, 'customer', p_reason) || jsonb_build_object('mode', 'instant');
    END IF;

    INSERT INTO public.refund_requests (vendor_order_id, customer_id, kind, opened_by, reason)
    VALUES (v_vo.id, v_vo.customer_id, 'cancellation', 'customer', left(p_reason, 500));
    SELECT profile_id INTO v_owner FROM public.vendors WHERE id = v_vo.vendor_id;
    PERFORM public._notify(v_owner, 'refund', 'Cancellation request #' || public._short(v_vo.id),
        'The customer wants to cancel this order: "' || left(p_reason, 120) || '". Accept to refund them, or decline and SaloneMarket will decide within 48 hours.',
        jsonb_build_object('vendor_order_id', v_vo.id));
    RETURN jsonb_build_object('success', true, 'mode', 'request',
        'message', 'Your order is already on the way, so the shop must confirm the cancellation. Your money stays safe meanwhile.');
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'You already have an open request for this order' USING ERRCODE = 'unique_violation';
END;
$$;

-- Shop answers a customer's cancellation request.
CREATE OR REPLACE FUNCTION public.vendor_respond_refund_request(p_request_id uuid, p_accept boolean, p_note text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_req public.refund_requests%ROWTYPE;
    v_vo  public.vendor_orders%ROWTYPE;
BEGIN
    SELECT * INTO v_req FROM public.refund_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND OR v_req.status <> 'pending' OR v_req.opened_by <> 'customer' THEN
        RAISE EXCEPTION 'Request not found or already answered' USING ERRCODE = 'no_data_found';
    END IF;
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = v_req.vendor_order_id;
    IF NOT EXISTS (SELECT 1 FROM public.vendors WHERE id = v_vo.vendor_id AND profile_id = auth.uid()) THEN
        RAISE EXCEPTION 'You do not own this order' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF p_accept THEN
        UPDATE public.refund_requests SET status = 'refunded', vendor_response = p_note, resolved_by = auth.uid(),
            resolved_at = now(), updated_at = now() WHERE id = v_req.id;
        RETURN public._refund_escrow(v_vo.id, 'vendor', 'Cancellation accepted: ' || v_req.reason);
    END IF;

    IF COALESCE(trim(p_note), '') = '' THEN
        RAISE EXCEPTION 'Explain why you are declining' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    UPDATE public.refund_requests SET status = 'escalated', vendor_response = p_note, updated_at = now() WHERE id = v_req.id;
    PERFORM public._notify(v_req.customer_id, 'refund', 'The shop declined your cancellation',
        'SaloneMarket will review order #' || public._short(v_vo.id) || ' within 48 hours. Your money stays protected until then.',
        jsonb_build_object('vendor_order_id', v_vo.id, 'refund_request_id', v_req.id));
    PERFORM public._notify(p.id, 'refund', 'Dispute to review #' || public._short(v_vo.id),
        'A shop declined a cancellation request. Decide whether to refund or release.', jsonb_build_object('refund_request_id', v_req.id))
       FROM public.profiles p WHERE p.role = 'admin';
    RETURN jsonb_build_object('success', true, 'status', 'escalated');
END;
$$;

-- Shop delivered but the customer won't give the code.
CREATE OR REPLACE FUNCTION public.vendor_open_dispute(p_vendor_order_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo public.vendor_orders%ROWTYPE;
    v_id uuid;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM public.vendors WHERE id = v_vo.vendor_id AND profile_id = auth.uid()) THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;
    IF v_vo.escrow_status <> 'held' OR v_vo.status <> 'shipped' THEN
        RAISE EXCEPTION 'You can only report a problem on an order that is out for delivery' USING ERRCODE = 'check_violation';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Describe what happened' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    INSERT INTO public.refund_requests (vendor_order_id, customer_id, kind, opened_by, reason, status)
    VALUES (v_vo.id, v_vo.customer_id, 'dispute', 'vendor', left(p_reason, 500), 'escalated') RETURNING id INTO v_id;
    PERFORM public._notify(v_vo.customer_id, 'delivery', 'The shop reported a delivery problem',
        'For order #' || public._short(v_vo.id) || ': "' || left(p_reason, 120) || '". If you received your items, give the rider your code. Otherwise SaloneMarket will review it.',
        jsonb_build_object('vendor_order_id', v_vo.id));
    PERFORM public._notify(p.id, 'refund', 'Delivery dispute #' || public._short(v_vo.id), left(p_reason, 200),
        jsonb_build_object('refund_request_id', v_id)) FROM public.profiles p WHERE p.role = 'admin';
    RETURN jsonb_build_object('success', true, 'refund_request_id', v_id);
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'There is already an open case for this order' USING ERRCODE = 'unique_violation';
END;
$$;

-- Shop can't fulfil: always an instant refund before delivery.
CREATE OR REPLACE FUNCTION public.vendor_cancel_order(p_vendor_order_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo public.vendor_orders%ROWTYPE;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM public.vendors WHERE id = v_vo.vendor_id AND profile_id = auth.uid()) THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Tell the customer why' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    UPDATE public.refund_requests SET status = 'refunded', resolved_by = auth.uid(), resolved_at = now(), updated_at = now()
     WHERE vendor_order_id = v_vo.id AND status IN ('pending', 'escalated');
    RETURN public._refund_escrow(v_vo.id, 'vendor', p_reason);
END;
$$;

-- Admin decides an escalated case: refund the customer or pay the shop.
CREATE OR REPLACE FUNCTION public.admin_resolve_refund_request(p_request_id uuid, p_outcome text, p_notes text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_req public.refund_requests%ROWTYPE;
    v_res jsonb;
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF p_outcome NOT IN ('refund', 'release', 'reject') THEN
        RAISE EXCEPTION 'Outcome must be refund, release or reject' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    IF COALESCE(trim(p_notes), '') = '' THEN
        RAISE EXCEPTION 'Notes are required for the audit trail' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    SELECT * INTO v_req FROM public.refund_requests WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND OR v_req.status NOT IN ('pending', 'escalated') THEN
        RAISE EXCEPTION 'Case not found or already closed' USING ERRCODE = 'no_data_found';
    END IF;

    IF p_outcome = 'refund' THEN
        v_res := public._refund_escrow(v_req.vendor_order_id, 'admin', 'SaloneMarket decision: ' || p_notes);
    ELSIF p_outcome = 'release' THEN
        v_res := public._release_escrow(v_req.vendor_order_id, 'released by SaloneMarket after review');
    ELSE
        v_res := jsonb_build_object('success', true);
        PERFORM public._notify(v_req.customer_id, 'refund', 'Case closed',
            'SaloneMarket reviewed your case and the order continues: ' || left(p_notes, 150), jsonb_build_object('refund_request_id', v_req.id));
    END IF;
    UPDATE public.refund_requests SET status = CASE p_outcome WHEN 'refund' THEN 'refunded' WHEN 'release' THEN 'released' ELSE 'rejected' END,
        admin_notes = p_notes, resolved_by = auth.uid(), resolved_at = now(), updated_at = now()
     WHERE id = v_req.id;
    INSERT INTO public.admin_audit_log (admin_id, action, target_type, target_id, details)
    VALUES (auth.uid(), 'resolve_refund_request', 'refund_request', v_req.id, jsonb_build_object('outcome', p_outcome, 'notes', p_notes));
    RETURN v_res || jsonb_build_object('outcome', p_outcome);
END;
$$;

-- Shops have 72 hours to start delivering a paid order; after that it is
-- cancelled and refunded automatically. Run every 15 minutes.
CREATE OR REPLACE FUNCTION public.auto_cancel_stale_vendor_orders() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_id uuid; v_n int := 0;
BEGIN
    FOR v_id IN
        SELECT vo.id FROM public.vendor_orders vo
         WHERE vo.escrow_status = 'held' AND vo.status IN ('confirmed', 'processing', 'ready_for_pickup')
           AND vo.created_at < now() - interval '72 hours'
           AND NOT EXISTS (SELECT 1 FROM public.refund_requests r WHERE r.vendor_order_id = vo.id AND r.status IN ('pending', 'escalated'))
         ORDER BY vo.created_at LIMIT 200
    LOOP
        PERFORM public._refund_escrow(v_id, 'system', 'The shop did not send the order within 72 hours');
        v_n := v_n + 1;
    END LOOP;
    RETURN jsonb_build_object('cancelled', v_n);
END;
$$;

-- ------------------------------------------------------------
-- 8. Vendor balance from the ledger (delivered orders only)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vendor_get_payout_summary(p_vendor_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_owner     uuid;
    v_earned    numeric(12,2);
    v_paid      numeric(12,2);
    v_pending   numeric(12,2);
    v_escrow    numeric(12,2);
    v_fees      numeric(12,2);
BEGIN
    SELECT profile_id INTO v_owner FROM public.vendors WHERE id = p_vendor_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Vendor not found' USING ERRCODE = 'no_data_found'; END IF;
    IF v_owner IS DISTINCT FROM auth.uid() AND NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied' USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Earned = credits for delivered orders (+ admin adjustments, − reversals).
    SELECT COALESCE(sum(net_amount), 0), COALESCE(sum(commission_amount) FILTER (WHERE type = 'order_credit'), 0)
      INTO v_earned, v_fees
      FROM public.vendor_earnings_ledger
     WHERE vendor_id = p_vendor_id AND type IN ('order_credit', 'order_refund', 'adjustment');
    SELECT COALESCE(sum(amount) FILTER (WHERE status = 'completed'), 0),
           COALESCE(sum(amount) FILTER (WHERE status IN ('pending', 'approved', 'processing')), 0)
      INTO v_paid, v_pending FROM public.vendor_payouts WHERE vendor_id = p_vendor_id;
    SELECT COALESCE(sum(vendor_payout), 0) INTO v_escrow FROM public.vendor_orders
     WHERE vendor_id = p_vendor_id AND escrow_status = 'held';

    RETURN jsonb_build_object('vendor_id', p_vendor_id, 'currency', 'SLE',
        'total_earned', v_earned, 'total_paid_out', v_paid, 'pending_payout', v_pending,
        'available_balance', greatest(v_earned - v_paid - v_pending, 0),
        'awaiting_delivery', v_escrow, 'total_fees', v_fees);
END;
$$;

-- ------------------------------------------------------------
-- 9. Customer cash-out (wallet -> mobile money), approved by an admin
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.wallet_withdrawals (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    reference           text NOT NULL UNIQUE,
    user_id             uuid NOT NULL REFERENCES public.profiles(id),
    amount              numeric(12,2) NOT NULL CHECK (amount > 0),
    provider            text NOT NULL CHECK (provider IN ('orange_money', 'afrimoney')),
    phone_number        text NOT NULL,
    status              text NOT NULL DEFAULT 'pending' CHECK (status IN (
                            'pending', 'processing', 'completed', 'rejected', 'failed')),
    provider_payout_id  text,
    failure_reason      text,
    admin_notes         text,
    reviewed_by         uuid REFERENCES public.profiles(id),
    created_at          timestamptz NOT NULL DEFAULT now(),
    updated_at          timestamptz NOT NULL DEFAULT now(),
    completed_at        timestamptz
);
CREATE INDEX IF NOT EXISTS idx_wallet_withdrawals_status ON public.wallet_withdrawals (status, created_at);
ALTER TABLE public.wallet_withdrawals ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS wallet_withdrawals_select ON public.wallet_withdrawals;
CREATE POLICY wallet_withdrawals_select ON public.wallet_withdrawals FOR SELECT TO authenticated
    USING (user_id = auth.uid() OR public.is_admin());

CREATE OR REPLACE FUNCTION public.request_wallet_withdrawal(p_amount numeric, p_provider text, p_phone text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid   uuid := auth.uid();
    v_id    uuid := gen_random_uuid();
    v_ref   text := 'WD-' || to_char(now(), 'YYYYMMDD') || '-' || upper(substr(gen_random_uuid()::text, 1, 6));
    v_today numeric;
    v_phone text := regexp_replace(COALESCE(p_phone, ''), '[^0-9+]', '', 'g');
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF p_amount IS NULL OR p_amount < 10 THEN
        RAISE EXCEPTION 'Minimum withdrawal is SLE 10' USING ERRCODE = 'check_violation';
    END IF;
    IF p_provider NOT IN ('orange_money', 'afrimoney') OR v_phone !~ '^(\+?232|0)?[0-9]{8}$' THEN
        RAISE EXCEPTION 'Enter a valid Orange Money or Africell Money number' USING ERRCODE = 'check_violation';
    END IF;
    SELECT COALESCE(sum(amount), 0) INTO v_today FROM public.wallet_withdrawals
     WHERE user_id = v_uid AND status NOT IN ('rejected', 'failed') AND created_at > now() - interval '24 hours';
    IF v_today + p_amount > 20000 THEN
        RAISE EXCEPTION 'Daily withdrawal limit is SLE 20,000' USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO public.wallet_withdrawals (id, reference, user_id, amount, provider, phone_number)
    VALUES (v_id, v_ref, v_uid, round(p_amount, 2), p_provider, v_phone);
    -- Money leaves the spendable balance now; it comes back if the request fails.
    PERFORM public._wallet_post(v_uid, -round(p_amount, 2), 'withdrawal', 'WITHDRAW-' || v_id,
        'Withdrawal ' || v_ref || ' to ' || v_phone || ' (awaiting approval)', p_withdrawal_id => v_id);
    PERFORM public._notify(p.id, 'payout', 'Customer withdrawal ' || v_ref,
        public._money(p_amount) || ' to ' || v_phone || ' is waiting for approval.', jsonb_build_object('withdrawal_id', v_id))
       FROM public.profiles p WHERE p.role = 'admin';
    RETURN jsonb_build_object('success', true, 'withdrawal_id', v_id, 'reference', v_ref, 'status', 'pending');
END;
$$;

-- Admin rejects (money returns to the wallet). Approval and the Monime
-- transfer happen in the process-withdrawal Edge Function, which calls
-- finish_wallet_withdrawal with the provider's final answer.
CREATE OR REPLACE FUNCTION public.admin_reject_wallet_withdrawal(p_withdrawal_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required' USING ERRCODE = 'invalid_parameter_value'; END IF;
    PERFORM public.finish_wallet_withdrawal(p_withdrawal_id, 'rejected', NULL, p_reason, auth.uid());
    INSERT INTO public.admin_audit_log (admin_id, action, target_type, target_id, details)
    VALUES (auth.uid(), 'reject_withdrawal', 'wallet_withdrawal', p_withdrawal_id, jsonb_build_object('reason', p_reason));
    RETURN jsonb_build_object('success', true, 'status', 'rejected');
END;
$$;

CREATE OR REPLACE FUNCTION public.finish_wallet_withdrawal(
    p_withdrawal_id uuid, p_status text, p_provider_payout_id text, p_reason text, p_admin uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_w public.wallet_withdrawals%ROWTYPE;
BEGIN
    SELECT * INTO v_w FROM public.wallet_withdrawals WHERE id = p_withdrawal_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal not found' USING ERRCODE = 'no_data_found'; END IF;
    IF v_w.status IN ('completed', 'rejected', 'failed') THEN
        RETURN jsonb_build_object('success', true, 'idempotent_replay', true, 'status', v_w.status);
    END IF;
    IF p_status NOT IN ('processing', 'completed', 'rejected', 'failed') THEN
        RAISE EXCEPTION 'Invalid withdrawal status %', p_status USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.wallet_withdrawals SET status = p_status, updated_at = now(),
        provider_payout_id = COALESCE(p_provider_payout_id, provider_payout_id),
        failure_reason = CASE WHEN p_status IN ('rejected', 'failed') THEN p_reason ELSE failure_reason END,
        admin_notes = CASE WHEN p_status = 'rejected' THEN p_reason ELSE admin_notes END,
        reviewed_by = COALESCE(p_admin, reviewed_by),
        completed_at = CASE WHEN p_status = 'completed' THEN now() ELSE completed_at END
     WHERE id = v_w.id;

    IF p_status IN ('rejected', 'failed') THEN
        PERFORM public._wallet_post(v_w.user_id, v_w.amount, 'withdrawal_reversal', 'WITHDRAW-REV-' || v_w.id,
            'Withdrawal ' || v_w.reference || ' ' || p_status || '; money returned', p_withdrawal_id => v_w.id);
        PERFORM public._notify(v_w.user_id, 'wallet', 'Withdrawal not completed',
            public._money(v_w.amount) || ' is back in your wallet. Reason: ' || COALESCE(p_reason, 'not given'),
            jsonb_build_object('withdrawal_id', v_w.id));
    ELSIF p_status = 'completed' THEN
        PERFORM public._notify(v_w.user_id, 'wallet', 'Withdrawal sent',
            public._money(v_w.amount) || ' was sent to ' || v_w.phone_number || '. Reference ' || v_w.reference || '.',
            jsonb_build_object('withdrawal_id', v_w.id));
    END IF;
    RETURN jsonb_build_object('success', true, 'status', p_status);
END;
$$;

-- ------------------------------------------------------------
-- 10. Admin audit log and finance overview
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.admin_audit_log (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    admin_id     uuid REFERENCES public.profiles(id),
    action       text NOT NULL,
    target_type  text NOT NULL,
    target_id    uuid,
    details      jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at   timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.admin_audit_log ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS admin_audit_log_admin ON public.admin_audit_log;
CREATE POLICY admin_audit_log_admin ON public.admin_audit_log FOR SELECT TO authenticated USING (public.is_admin());
DROP TRIGGER IF EXISTS trg_admin_audit_immutable ON public.admin_audit_log;
CREATE TRIGGER trg_admin_audit_immutable BEFORE UPDATE OR DELETE ON public.admin_audit_log
    FOR EACH ROW EXECUTE FUNCTION public._prevent_ledger_mutation();

-- Every SLE that entered through Monime is in exactly one bucket.
CREATE OR REPLACE FUNCTION public.admin_get_finance_overview() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v jsonb;
    v_in numeric; v_wallets numeric; v_escrow numeric; v_vendor numeric; v_platform numeric;
    v_paid_vendors numeric; v_paid_customers numeric; v_pending_withdrawals numeric; v_pending_payouts numeric;
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    SELECT COALESCE(sum(amount), 0) INTO v_in FROM public.wallet_topups WHERE status = 'succeeded';
    SELECT COALESCE(sum(balance), 0) INTO v_wallets FROM public.wallets;
    SELECT COALESCE(sum(subtotal), 0) INTO v_escrow FROM public.vendor_orders WHERE escrow_status = 'held';
    SELECT COALESCE(sum(net_amount), 0) INTO v_vendor FROM public.vendor_earnings_ledger
     WHERE type IN ('order_credit', 'order_refund', 'adjustment') AND vendor_order_id IN (
        SELECT id FROM public.vendor_orders WHERE escrow_status = 'released');
    SELECT COALESCE(sum(amount), 0) INTO v_platform FROM public.platform_ledger;
    SELECT COALESCE(sum(amount) FILTER (WHERE status = 'completed'), 0),
           COALESCE(sum(amount) FILTER (WHERE status IN ('pending', 'approved', 'processing')), 0)
      INTO v_paid_vendors, v_pending_payouts FROM public.vendor_payouts;
    SELECT COALESCE(sum(amount) FILTER (WHERE status = 'completed'), 0),
           COALESCE(sum(amount) FILTER (WHERE status IN ('pending', 'processing')), 0)
      INTO v_paid_customers, v_pending_withdrawals FROM public.wallet_withdrawals;

    RETURN jsonb_build_object(
        'topups_received', v_in,
        'customer_wallets', v_wallets,
        'held_for_delivery', v_escrow,
        'vendor_balances', v_vendor - v_paid_vendors,
        'vendor_payouts_pending', v_pending_payouts,
        'vendor_payouts_completed', v_paid_vendors,
        'platform_commission', v_platform,
        'customer_withdrawals_pending', v_pending_withdrawals,
        'customer_withdrawals_completed', v_paid_customers,
        -- Money in = money still held somewhere + money paid out. Zero when everything adds up.
        'unexplained_difference',
            v_in - (v_wallets + v_pending_withdrawals + v_escrow + v_vendor + v_platform + v_paid_customers),
        'as_of', now());
END;
$$;

-- ------------------------------------------------------------
-- 11. Permissions
-- ------------------------------------------------------------
DO $$
DECLARE f text;
BEGIN
    -- Internal helpers and service-only functions: no client access.
    FOREACH f IN ARRAY ARRAY[
        'public._notify(uuid,text,text,text,jsonb)',
        'public._wallet_post(uuid,numeric,text,text,text,uuid,uuid,uuid,uuid,uuid)',
        'public.create_wallet_topup(uuid,numeric,text,text,text)',
        'public.settle_wallet_topup(uuid,text,numeric,text,text,jsonb)',
        'public._promo_discount(public.promotions,uuid,numeric)',
        'public._new_delivery_code()',
        'public._sync_customer_order_status(uuid)',
        'public._release_escrow(uuid,text)',
        'public._refund_escrow(uuid,text,text)',
        'public.auto_cancel_stale_vendor_orders()',
        'public.finish_wallet_withdrawal(uuid,text,text,text,uuid)'
    ] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
    END LOOP;

    -- Signed-in users; each function checks who is calling.
    FOREACH f IN ARRAY ARRAY[
        'public.preview_promo_code(text)',
        'public.vendor_save_promotion(uuid,text,text,text,numeric,numeric,numeric,timestamptz,timestamptz,integer,integer,boolean)',
        'public.vendor_delete_promotion(uuid)',
        'public.wallet_checkout(text,uuid,text,text[],jsonb)',
        'public.vendor_update_order_status(uuid,text,text)',
        'public.vendor_confirm_delivery(uuid,text)',
        'public.customer_cancel_vendor_order(uuid,text)',
        'public.vendor_respond_refund_request(uuid,boolean,text)',
        'public.vendor_open_dispute(uuid,text)',
        'public.vendor_cancel_order(uuid,text)',
        'public.admin_resolve_refund_request(uuid,text,text)',
        'public.vendor_get_payout_summary(uuid)',
        'public.request_wallet_withdrawal(numeric,text,text)',
        'public.admin_reject_wallet_withdrawal(uuid,text)',
        'public.admin_get_finance_overview()'
    ] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', f);
    END LOOP;
END $$;

-- Every existing customer gets a wallet; new sign-ups get one on first use.
INSERT INTO public.wallets (user_id) SELECT id FROM public.profiles ON CONFLICT DO NOTHING;

-- Auto-cancel job, when pg_cron is available.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
        PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'auto-cancel-stale-vendor-orders';
        PERFORM cron.schedule('auto-cancel-stale-vendor-orders', '*/15 * * * *',
            'SELECT public.auto_cancel_stale_vendor_orders()');
    END IF;
END $$;
