-- ============================================================
-- Migration 029: Up to 5 photos per product
-- ============================================================
-- vendor_set_product_images replaces a product's photo list in one call.
-- The first URL is the main photo. URLs must point to the shop's own folder
-- in the product-images bucket, so a vendor can't attach someone else's
-- files or outside links.
-- ============================================================

CREATE OR REPLACE FUNCTION public.vendor_set_product_images(p_product_id uuid, p_urls text[])
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vendor public.vendors%ROWTYPE;
    v_url    text;
    v_i      int := 0;
    v_urls   text[];
BEGIN
    SELECT v.* INTO v_vendor FROM public.vendors v JOIN public.products p ON p.vendor_id = v.id
     WHERE p.id = p_product_id AND v.profile_id = auth.uid();
    IF NOT FOUND THEN RAISE EXCEPTION 'Product not found' USING ERRCODE = 'no_data_found'; END IF;

    -- Remove blanks and duplicates, keeping the order the vendor chose.
    v_urls := ARRAY(SELECT u FROM (SELECT DISTINCT ON (trim(u)) trim(u) AS u, o
                                     FROM unnest(COALESCE(p_urls, '{}')) WITH ORDINALITY t(u, o)
                                    WHERE NULLIF(trim(u), '') IS NOT NULL ORDER BY trim(u), o) d ORDER BY o);
    IF array_length(v_urls, 1) > 5 THEN
        RAISE EXCEPTION 'A product can have at most 5 photos' USING ERRCODE = 'check_violation';
    END IF;
    FOREACH v_url IN ARRAY COALESCE(v_urls, '{}') LOOP
        IF position('/storage/v1/object/public/product-images/' || v_vendor.id::text || '/' IN v_url) = 0
           AND position('/storage/v1/object/public/product-images/' || v_vendor.profile_id::text || '/' IN v_url) = 0 THEN
            RAISE EXCEPTION 'Photos must be uploaded from the app' USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;

    DELETE FROM public.product_images WHERE product_id = p_product_id;
    FOREACH v_url IN ARRAY COALESCE(v_urls, '{}') LOOP
        INSERT INTO public.product_images (product_id, url, sort_order, is_primary)
        VALUES (p_product_id, v_url, v_i, v_i = 0);
        v_i := v_i + 1;
    END LOOP;
    UPDATE public.products SET updated_at = now() WHERE id = p_product_id;
    RETURN jsonb_build_object('success', true, 'count', v_i);
END;
$$;

REVOKE ALL ON FUNCTION public.vendor_set_product_images(uuid, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.vendor_set_product_images(uuid, text[]) TO authenticated;
