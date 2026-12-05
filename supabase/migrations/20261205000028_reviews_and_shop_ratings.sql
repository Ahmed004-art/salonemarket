-- ============================================================
-- Migration 028: Product reviews after delivery, shop ratings, replies
-- ============================================================
-- * A product can be reviewed only after the customer's delivery code was
--   accepted for an order containing it (not merely after paying).
-- * Shops get their own rating per delivered order (stars, quick tags,
--   comment). The shop's public rating is the average of these, no longer
--   the average of its product reviews.
-- * Customers may edit their review/rating for 30 days. Shops may reply once
--   (editable). Admins can hide abusive reviews.
-- * All writes go through functions; direct table writes are closed.
-- ============================================================

-- ------------------------------------------------------------
-- Product reviews
-- ------------------------------------------------------------
ALTER TABLE public.reviews
    ADD COLUMN IF NOT EXISTS vendor_order_id uuid REFERENCES public.vendor_orders(id),
    ADD COLUMN IF NOT EXISTS vendor_reply text,
    ADD COLUMN IF NOT EXISTS vendor_replied_at timestamptz,
    ADD COLUMN IF NOT EXISTS hidden_reason text;

DROP POLICY IF EXISTS "reviews_insert_customer_with_order" ON public.reviews;
DROP POLICY IF EXISTS "reviews_update_own" ON public.reviews;

-- The shop's own reviews are readable by the shop even if hidden.
DROP POLICY IF EXISTS reviews_select_vendor ON public.reviews;
CREATE POLICY reviews_select_vendor ON public.reviews FOR SELECT TO authenticated
    USING (vendor_id IN (SELECT id FROM public.vendors WHERE profile_id = auth.uid()));

-- Delivered purchase of this product by the caller, newest first.
CREATE OR REPLACE FUNCTION public._delivered_purchase(p_product_id uuid, p_customer uuid)
RETURNS TABLE (order_item_id uuid, vendor_id uuid, vendor_order_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT oi.id, oi.vendor_id, vo.id
      FROM public.order_items oi
      JOIN public.vendor_orders vo ON vo.id = oi.vendor_order_id
     WHERE oi.product_id = p_product_id AND vo.customer_id = p_customer AND vo.status = 'delivered'
     ORDER BY vo.delivered_at DESC NULLS LAST
     LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.check_review_eligibility(p_product_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_existing public.reviews%ROWTYPE;
    v_buy RECORD;
BEGIN
    IF v_uid IS NULL THEN
        RETURN jsonb_build_object('eligible', false, 'reason', 'Sign in to write a review');
    END IF;
    SELECT * INTO v_existing FROM public.reviews WHERE product_id = p_product_id AND customer_id = v_uid;
    IF FOUND THEN
        RETURN jsonb_build_object('eligible', v_existing.created_at > now() - interval '30 days',
            'already_reviewed', true, 'review_id', v_existing.id, 'existing_rating', v_existing.rating,
            'existing_title', v_existing.title, 'existing_comment', v_existing.comment,
            'reason', CASE WHEN v_existing.created_at > now() - interval '30 days'
                           THEN 'You can edit your review' ELSE 'Reviews can be edited for 30 days' END);
    END IF;
    SELECT * INTO v_buy FROM public._delivered_purchase(p_product_id, v_uid);
    IF v_buy.order_item_id IS NULL THEN
        RETURN jsonb_build_object('eligible', false, 'already_reviewed', false,
            'reason', 'You can review this after it has been delivered to you');
    END IF;
    RETURN jsonb_build_object('eligible', true, 'already_reviewed', false,
        'order_item_id', v_buy.order_item_id, 'vendor_id', v_buy.vendor_id, 'reason', 'Verified purchase');
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_product_review(
    p_product_id uuid, p_rating int, p_title text DEFAULT NULL, p_comment text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_existing public.reviews%ROWTYPE;
    v_buy RECORD;
    v_id uuid;
    v_owner uuid;
    v_name text;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Sign in to write a review' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF p_rating IS NULL OR p_rating < 1 OR p_rating > 5 THEN
        RAISE EXCEPTION 'Choose 1 to 5 stars' USING ERRCODE = 'check_violation';
    END IF;
    IF length(COALESCE(p_comment, '')) > 1000 OR length(COALESCE(p_title, '')) > 120 THEN
        RAISE EXCEPTION 'Review is too long' USING ERRCODE = 'check_violation';
    END IF;

    SELECT * INTO v_existing FROM public.reviews WHERE product_id = p_product_id AND customer_id = v_uid FOR UPDATE;
    IF FOUND THEN
        IF v_existing.created_at < now() - interval '30 days' THEN
            RAISE EXCEPTION 'Reviews can be edited for 30 days' USING ERRCODE = 'check_violation';
        END IF;
        UPDATE public.reviews SET rating = p_rating, title = NULLIF(trim(p_title), ''),
               comment = NULLIF(trim(p_comment), ''), updated_at = now()
         WHERE id = v_existing.id;
        RETURN jsonb_build_object('success', true, 'review_id', v_existing.id, 'updated', true);
    END IF;

    SELECT * INTO v_buy FROM public._delivered_purchase(p_product_id, v_uid);
    IF v_buy.order_item_id IS NULL THEN
        RAISE EXCEPTION 'You can review this after it has been delivered to you' USING ERRCODE = 'check_violation';
    END IF;
    INSERT INTO public.reviews (product_id, vendor_id, customer_id, order_item_id, vendor_order_id, rating, title, comment, is_visible)
    VALUES (p_product_id, v_buy.vendor_id, v_uid, v_buy.order_item_id, v_buy.vendor_order_id, p_rating,
            NULLIF(trim(p_title), ''), NULLIF(trim(p_comment), ''), true)
    RETURNING id INTO v_id;

    SELECT v.profile_id, p.name INTO v_owner, v_name
      FROM public.vendors v JOIN public.products p ON p.vendor_id = v.id WHERE p.id = p_product_id;
    PERFORM public._notify(v_owner, 'review_received', p_rating || '★ review on ' || v_name,
        COALESCE(left(p_comment, 140), 'A customer rated your product.'), jsonb_build_object('review_id', v_id, 'product_id', p_product_id));
    RETURN jsonb_build_object('success', true, 'review_id', v_id, 'updated', false);
END;
$$;

CREATE OR REPLACE FUNCTION public.vendor_reply_review(p_review_id uuid, p_reply text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_r public.reviews%ROWTYPE;
BEGIN
    SELECT * INTO v_r FROM public.reviews WHERE id = p_review_id;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM public.vendors WHERE id = v_r.vendor_id AND profile_id = auth.uid()) THEN
        RAISE EXCEPTION 'Review not found' USING ERRCODE = 'no_data_found';
    END IF;
    IF length(COALESCE(p_reply, '')) > 600 THEN RAISE EXCEPTION 'Reply is too long' USING ERRCODE = 'check_violation'; END IF;
    UPDATE public.reviews SET vendor_reply = NULLIF(trim(p_reply), ''), vendor_replied_at = now() WHERE id = p_review_id;
    IF NULLIF(trim(p_reply), '') IS NOT NULL THEN
        PERFORM public._notify(v_r.customer_id, 'review_received', 'The shop replied to your review',
            left(trim(p_reply), 140), jsonb_build_object('review_id', p_review_id, 'product_id', v_r.product_id));
    END IF;
    RETURN jsonb_build_object('success', true);
END;
$$;

-- ------------------------------------------------------------
-- Shop ratings (one per delivered shop order)
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.shop_ratings (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    vendor_order_id  uuid NOT NULL UNIQUE REFERENCES public.vendor_orders(id),
    vendor_id        uuid NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
    customer_id      uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    rating           smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
    tags             text[] NOT NULL DEFAULT '{}',
    comment          text CHECK (length(comment) <= 1000),
    vendor_reply     text CHECK (length(vendor_reply) <= 600),
    vendor_replied_at timestamptz,
    is_visible       boolean NOT NULL DEFAULT true,
    hidden_reason    text,
    created_at       timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_shop_ratings_vendor ON public.shop_ratings (vendor_id, created_at DESC);
ALTER TABLE public.shop_ratings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS shop_ratings_read ON public.shop_ratings;
CREATE POLICY shop_ratings_read ON public.shop_ratings FOR SELECT
    USING (is_visible OR customer_id = auth.uid() OR public.is_admin()
           OR vendor_id IN (SELECT id FROM public.vendors WHERE profile_id = auth.uid()));

-- Tags customers can pick (kept short so they read well on a shop page).
CREATE OR REPLACE FUNCTION public._allowed_rating_tags() RETURNS text[]
LANGUAGE sql IMMUTABLE AS $$
    SELECT ARRAY['On time', 'Friendly rider', 'Well packed', 'As described', 'Great value', 'Quick replies',
                 'Late delivery', 'Poor packaging', 'Not as described', 'Hard to reach'];
$$;

CREATE OR REPLACE FUNCTION public.rate_shop_order(p_vendor_order_id uuid, p_rating int, p_comment text DEFAULT NULL, p_tags text[] DEFAULT '{}')
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo public.vendor_orders%ROWTYPE;
    v_existing public.shop_ratings%ROWTYPE;
    v_tags text[];
    v_owner uuid;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id;
    IF NOT FOUND OR v_vo.customer_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;
    IF v_vo.status <> 'delivered' THEN
        RAISE EXCEPTION 'You can rate the shop after your delivery' USING ERRCODE = 'check_violation';
    END IF;
    IF p_rating IS NULL OR p_rating < 1 OR p_rating > 5 THEN
        RAISE EXCEPTION 'Choose 1 to 5 stars' USING ERRCODE = 'check_violation';
    END IF;
    SELECT COALESCE(array_agg(DISTINCT t), '{}') INTO v_tags
      FROM unnest(COALESCE(p_tags, '{}')) t WHERE t = ANY (public._allowed_rating_tags());

    SELECT * INTO v_existing FROM public.shop_ratings WHERE vendor_order_id = v_vo.id FOR UPDATE;
    IF FOUND THEN
        IF v_existing.created_at < now() - interval '30 days' THEN
            RAISE EXCEPTION 'Ratings can be edited for 30 days' USING ERRCODE = 'check_violation';
        END IF;
        UPDATE public.shop_ratings SET rating = p_rating, comment = NULLIF(trim(p_comment), ''), tags = v_tags, updated_at = now()
         WHERE id = v_existing.id;
        RETURN jsonb_build_object('success', true, 'updated', true);
    END IF;

    INSERT INTO public.shop_ratings (vendor_order_id, vendor_id, customer_id, rating, comment, tags)
    VALUES (v_vo.id, v_vo.vendor_id, v_vo.customer_id, p_rating, NULLIF(trim(p_comment), ''), v_tags);
    SELECT profile_id INTO v_owner FROM public.vendors WHERE id = v_vo.vendor_id;
    PERFORM public._notify(v_owner, 'review_received', 'New ' || p_rating || '★ shop rating',
        COALESCE(left(trim(p_comment), 140), array_to_string(v_tags, ', '), 'A customer rated their delivery.'),
        jsonb_build_object('vendor_order_id', v_vo.id, 'shop_rating', true));
    RETURN jsonb_build_object('success', true, 'updated', false);
END;
$$;

CREATE OR REPLACE FUNCTION public.vendor_reply_shop_rating(p_rating_id uuid, p_reply text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_r public.shop_ratings%ROWTYPE;
BEGIN
    SELECT * INTO v_r FROM public.shop_ratings WHERE id = p_rating_id;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM public.vendors WHERE id = v_r.vendor_id AND profile_id = auth.uid()) THEN
        RAISE EXCEPTION 'Rating not found' USING ERRCODE = 'no_data_found';
    END IF;
    UPDATE public.shop_ratings SET vendor_reply = NULLIF(trim(p_reply), ''), vendor_replied_at = now() WHERE id = p_rating_id;
    RETURN jsonb_build_object('success', true);
END;
$$;

-- Admin moderation for both kinds.
CREATE OR REPLACE FUNCTION public.admin_set_review_visibility(p_kind text, p_id uuid, p_visible boolean, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF NOT public.is_admin() THEN RAISE EXCEPTION 'Administrator permission required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF p_kind = 'product' THEN
        UPDATE public.reviews SET is_visible = p_visible, hidden_reason = CASE WHEN p_visible THEN NULL ELSE p_reason END WHERE id = p_id;
    ELSIF p_kind = 'shop' THEN
        UPDATE public.shop_ratings SET is_visible = p_visible, hidden_reason = CASE WHEN p_visible THEN NULL ELSE p_reason END WHERE id = p_id;
    ELSE
        RAISE EXCEPTION 'Unknown review kind' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    INSERT INTO public.admin_audit_log (admin_id, action, target_type, target_id, details)
    VALUES (auth.uid(), CASE WHEN p_visible THEN 'show_review' ELSE 'hide_review' END, p_kind || '_review', p_id,
            jsonb_build_object('reason', p_reason));
    RETURN jsonb_build_object('success', true);
END;
$$;

-- Shop rating now comes from shop ratings only.
DROP TRIGGER IF EXISTS trg_reviews_vendor_rating ON public.reviews;
CREATE OR REPLACE FUNCTION public._recalc_shop_rating() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v uuid := COALESCE(NEW.vendor_id, OLD.vendor_id);
BEGIN
    UPDATE public.vendors SET
        rating_avg = COALESCE((SELECT avg(rating)::numeric(3,2) FROM public.shop_ratings WHERE vendor_id = v AND is_visible), 0),
        rating_count = (SELECT count(*) FROM public.shop_ratings WHERE vendor_id = v AND is_visible)
     WHERE id = v;
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS trg_shop_ratings_recalc ON public.shop_ratings;
CREATE TRIGGER trg_shop_ratings_recalc AFTER INSERT OR UPDATE OR DELETE ON public.shop_ratings
    FOR EACH ROW EXECUTE FUNCTION public._recalc_shop_rating();
-- Shops start from their shop ratings (none yet).
UPDATE public.vendors v SET
    rating_avg = COALESCE((SELECT avg(rating)::numeric(3,2) FROM public.shop_ratings s WHERE s.vendor_id = v.id AND s.is_visible), 0),
    rating_count = (SELECT count(*) FROM public.shop_ratings s WHERE s.vendor_id = v.id AND s.is_visible);

-- Delivered shop orders the customer hasn't finished rating/reviewing.
CREATE OR REPLACE FUNCTION public.my_pending_reviews() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(x ORDER BY x->>'delivered_at' DESC), '[]'::jsonb) FROM (
        SELECT jsonb_build_object(
            'vendor_order_id', vo.id,
            'customer_order_id', vo.customer_order_id,
            'shop_name', v.shop_name,
            'delivered_at', vo.delivered_at,
            'shop_rated', EXISTS (SELECT 1 FROM public.shop_ratings s WHERE s.vendor_order_id = vo.id),
            'products', COALESCE((
                SELECT jsonb_agg(DISTINCT jsonb_build_object('product_id', oi.product_id, 'name', oi.product_name,
                       'image', oi.product_image_url,
                       'reviewed', EXISTS (SELECT 1 FROM public.reviews r WHERE r.product_id = oi.product_id AND r.customer_id = auth.uid())))
                  FROM public.order_items oi WHERE oi.vendor_order_id = vo.id AND oi.product_id IS NOT NULL), '[]'::jsonb)
        ) AS x
          FROM public.vendor_orders vo JOIN public.vendors v ON v.id = vo.vendor_id
         WHERE vo.customer_id = auth.uid() AND vo.status = 'delivered'
           AND vo.delivered_at > now() - interval '30 days'
    ) q
    WHERE NOT (x->>'shop_rated')::boolean
       OR EXISTS (SELECT 1 FROM jsonb_array_elements(x->'products') p WHERE NOT (p->>'reviewed')::boolean);
$$;

DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY['public._delivered_purchase(uuid,uuid)', 'public._recalc_shop_rating()'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    END LOOP;
    FOREACH f IN ARRAY ARRAY[
        'public.check_review_eligibility(uuid)', 'public.submit_product_review(uuid,integer,text,text)',
        'public.vendor_reply_review(uuid,text)', 'public.rate_shop_order(uuid,integer,text,text[])',
        'public.vendor_reply_shop_rating(uuid,text)', 'public.admin_set_review_visibility(text,uuid,boolean,text)',
        'public.my_pending_reviews()'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    END LOOP;
END $$;
