-- ============================================================
-- SaloneMarket: Vendor Save Product Primary Image Replacement
-- Migration: 20261127000014_vendor_product_image_replace.sql
--
-- Ensures that when a vendor updates a product with a new image URL,
-- any previous primary image is demoted and the new image becomes primary.
-- ============================================================

CREATE OR REPLACE FUNCTION public.vendor_save_product(
    p_vendor_id         UUID,
    p_product_id        UUID DEFAULT NULL,
    p_name              TEXT DEFAULT NULL,
    p_description       TEXT DEFAULT NULL,
    p_price             NUMERIC(12,2) DEFAULT 0,
    p_compare_at_price  NUMERIC(12,2) DEFAULT NULL,
    p_cost_price        NUMERIC(12,2) DEFAULT NULL,
    p_stock_quantity    INT DEFAULT 0,
    p_category_id       UUID DEFAULT NULL,
    p_sku               TEXT DEFAULT NULL,
    p_status            TEXT DEFAULT 'draft',
    p_image_url         TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_user_id        UUID := auth.uid();
    v_vendor         RECORD;
    v_product_id     UUID;
    v_slug           TEXT;
    v_base_slug      TEXT;
    v_slug_candidate TEXT;
    v_count          INT := 0;
    v_trimmed_url    TEXT;
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT * INTO v_vendor FROM public.vendors WHERE id = p_vendor_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor shop not found' USING ERRCODE = 'no_data_found';
    END IF;

    IF v_vendor.profile_id != v_user_id AND NOT public.is_admin() THEN
        RAISE EXCEPTION 'Forbidden: You do not own this vendor store' USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF v_vendor.status != 'active' AND NOT public.is_admin() THEN
        RAISE EXCEPTION 'Vendor store is %; only approved active stores can manage products', v_vendor.status
            USING ERRCODE = 'check_violation';
    END IF;

    IF p_name IS NULL OR length(trim(p_name)) = 0 THEN
        RAISE EXCEPTION 'Product name is required' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    IF p_price IS NULL OR p_price < 0 THEN
        RAISE EXCEPTION 'Price must be greater than or equal to 0' USING ERRCODE = 'check_violation';
    END IF;

    IF p_stock_quantity IS NULL OR p_stock_quantity < 0 THEN
        RAISE EXCEPTION 'Stock quantity cannot be negative' USING ERRCODE = 'check_violation';
    END IF;

    IF p_status NOT IN ('draft', 'active', 'inactive') THEN
        RAISE EXCEPTION 'Invalid product status %', p_status USING ERRCODE = 'check_violation';
    END IF;

    v_trimmed_url := NULLIF(trim(COALESCE(p_image_url, '')), '');

    IF p_product_id IS NOT NULL THEN
        SELECT id INTO v_product_id FROM public.products
        WHERE id = p_product_id AND vendor_id = p_vendor_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product not found or not owned by vendor' USING ERRCODE = 'no_data_found';
        END IF;

        UPDATE public.products
        SET name = trim(p_name),
            description = p_description,
            price = p_price,
            compare_at_price = p_compare_at_price,
            cost_price = p_cost_price,
            stock_quantity = p_stock_quantity,
            category_id = p_category_id,
            sku = p_sku,
            status = p_status,
            updated_at = now()
        WHERE id = p_product_id;

        IF v_trimmed_url IS NOT NULL THEN
            IF NOT EXISTS (
                SELECT 1 FROM public.product_images
                WHERE product_id = p_product_id
                  AND url = v_trimmed_url
                  AND is_primary = true
            ) THEN
                UPDATE public.product_images
                SET is_primary = false,
                    sort_order = sort_order + 1
                WHERE product_id = p_product_id AND is_primary = true;

                INSERT INTO public.product_images (product_id, url, is_primary, sort_order)
                VALUES (p_product_id, v_trimmed_url, true, 0);
            END IF;
        END IF;

        RETURN jsonb_build_object(
            'success', true,
            'product_id', p_product_id,
            'action', 'updated',
            'status', p_status
        );
    ELSE
        v_base_slug := lower(regexp_replace(trim(p_name), '[^a-zA-Z0-9]+', '-', 'g'));
        v_base_slug := trim(both '-' from v_base_slug);
        IF length(v_base_slug) = 0 THEN
            v_base_slug := 'product-' || substr(gen_random_uuid()::text, 1, 8);
        END IF;

        v_slug_candidate := v_base_slug;
        WHILE EXISTS (SELECT 1 FROM public.products WHERE vendor_id = p_vendor_id AND slug = v_slug_candidate) LOOP
            v_count := v_count + 1;
            v_slug_candidate := v_base_slug || '-' || v_count::text;
        END LOOP;
        v_slug := v_slug_candidate;

        INSERT INTO public.products (
            vendor_id, category_id, name, slug, description,
            price, compare_at_price, cost_price, sku,
            stock_quantity, track_inventory, status
        )
        VALUES (
            p_vendor_id, p_category_id, trim(p_name), v_slug, p_description,
            p_price, p_compare_at_price, p_cost_price, p_sku,
            p_stock_quantity, true, p_status
        )
        RETURNING id INTO v_product_id;

        IF v_trimmed_url IS NOT NULL THEN
            INSERT INTO public.product_images (product_id, url, is_primary, sort_order)
            VALUES (v_product_id, v_trimmed_url, true, 0);
        END IF;

        RETURN jsonb_build_object(
            'success', true,
            'product_id', v_product_id,
            'action', 'created',
            'slug', v_slug,
            'status', p_status
        );
    END IF;
END;
$$;
