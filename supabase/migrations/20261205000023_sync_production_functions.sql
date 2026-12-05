-- ============================================================
-- Migration 023: Sync hand-edited production functions
-- ============================================================
-- These four functions were changed directly on the live project and no
-- longer matched the migrations. Definitions copied verbatim from production
-- on 2026-12-05 so a fresh database matches it. CREATE OR REPLACE keeps grants.
-- ============================================================

CREATE OR REPLACE FUNCTION public.admin_get_platform_stats()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_total_customers       INT := 0;
    v_total_vendors         INT := 0;
    v_pending_vendors       INT := 0;
    v_active_vendors        INT := 0;
    v_suspended_vendors     INT := 0;
    v_total_products        INT := 0;
    v_active_products       INT := 0;
    v_flagged_products      INT := 0;
    v_total_orders          INT := 0;
    v_total_gmv             NUMERIC(12,2) := 0.00;
    v_today_gmv             NUMERIC(12,2) := 0.00;
    v_week_gmv              NUMERIC(12,2) := 0.00;
    v_month_gmv             NUMERIC(12,2) := 0.00;
    v_reconciliation_alerts INT := 0;
BEGIN
    IF NOT public.is_admin() THEN
        RAISE EXCEPTION 'Access denied: Administrator privileges required'
              USING ERRCODE = 'insufficient_privilege';
    END IF;

    BEGIN
        SELECT COALESCE(COUNT(*), 0) INTO v_total_customers
        FROM public.profiles WHERE role = 'customer';
    EXCEPTION WHEN OTHERS THEN v_total_customers := 0; END;

    BEGIN
        SELECT
            COALESCE(COUNT(*), 0),
            COALESCE(COUNT(*) FILTER (WHERE status = 'pending'), 0),
            COALESCE(COUNT(*) FILTER (WHERE status = 'active'), 0),
            COALESCE(COUNT(*) FILTER (WHERE status = 'suspended'), 0)
        INTO v_total_vendors, v_pending_vendors, v_active_vendors, v_suspended_vendors
        FROM public.vendors;
    EXCEPTION WHEN OTHERS THEN END;

    BEGIN
        SELECT
            COALESCE(COUNT(*), 0),
            COALESCE(COUNT(*) FILTER (WHERE status = 'active'), 0),
            COALESCE(COUNT(*) FILTER (WHERE status = 'flagged'), 0)
        INTO v_total_products, v_active_products, v_flagged_products
        FROM public.products;
    EXCEPTION WHEN OTHERS THEN END;

    BEGIN
        SELECT
            COALESCE(COUNT(*), 0),
            COALESCE(SUM(total) FILTER (WHERE payment_status = 'paid'), 0.00),
            COALESCE(SUM(total) FILTER (WHERE payment_status = 'paid' AND created_at >= date_trunc('day', now())), 0.00),
            COALESCE(SUM(total) FILTER (WHERE payment_status = 'paid' AND created_at >= date_trunc('week', now())), 0.00),
            COALESCE(SUM(total) FILTER (WHERE payment_status = 'paid' AND created_at >= date_trunc('month', now())), 0.00)
        INTO v_total_orders, v_total_gmv, v_today_gmv, v_week_gmv, v_month_gmv
        FROM public.customer_orders;
    EXCEPTION WHEN OTHERS THEN END;

    BEGIN
        SELECT COALESCE(COUNT(*), 0) INTO v_reconciliation_alerts
        FROM public.transactions
        WHERE (metadata->>'reconciliation_needed')::boolean = true;
    EXCEPTION WHEN OTHERS THEN
        v_reconciliation_alerts := 0;
    END;

    RETURN jsonb_build_object(
        'total_customers',      v_total_customers,
        'total_vendors',        v_total_vendors,
        'pending_vendors',      v_pending_vendors,
        'active_vendors',       v_active_vendors,
        'suspended_vendors',    v_suspended_vendors,
        'total_products',       v_total_products,
        'active_products',      v_active_products,
        'flagged_products',     v_flagged_products,
        'total_orders',         v_total_orders,
        'total_gmv',            v_total_gmv,
        'today_gmv',            v_today_gmv,
        'week_gmv',             v_week_gmv,
        'month_gmv',            v_month_gmv,
        'reconciliation_alerts', v_reconciliation_alerts
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.is_admin()
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_role TEXT;
    v_uid  UUID := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RETURN false;
    END IF;

    SELECT role INTO v_role
    FROM public.profiles
    WHERE id = v_uid;

    RETURN COALESCE(v_role = 'admin', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.is_vendor()
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_role TEXT;
    v_uid  UUID := auth.uid();
BEGIN
    IF v_uid IS NULL THEN
        RETURN false;
    END IF;

    SELECT role INTO v_role
    FROM public.profiles
    WHERE id = v_uid;

    RETURN COALESCE(v_role = 'vendor', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.vendor_save_product(p_vendor_id uuid, p_product_id uuid DEFAULT NULL::uuid, p_name text DEFAULT NULL::text, p_description text DEFAULT NULL::text, p_price numeric DEFAULT NULL::numeric, p_compare_at_price numeric DEFAULT NULL::numeric, p_cost_price numeric DEFAULT NULL::numeric, p_stock_quantity integer DEFAULT 0, p_category_id uuid DEFAULT NULL::uuid, p_sku text DEFAULT NULL::text, p_status text DEFAULT 'draft'::text, p_image_url text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_user_id       UUID := auth.uid();
    v_vendor        RECORD;
    v_product_id    UUID;
    v_slug          TEXT;
    v_base_slug     TEXT;
    v_slug_candidate TEXT;
    v_count         INT := 0;
BEGIN
    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Verify vendor ownership and active status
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

    -- Validations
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

    IF p_product_id IS NOT NULL THEN
        -- UPDATE existing product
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

        -- Update or insert primary image if provided
        IF p_image_url IS NOT NULL AND length(trim(p_image_url)) > 0 THEN
            INSERT INTO public.product_images (product_id, url, is_primary, sort_order)
            VALUES (p_product_id, trim(p_image_url), true, 0)
            ON CONFLICT DO NOTHING;
        END IF;

        RETURN jsonb_build_object(
            'success', true,
            'product_id', p_product_id,
            'action', 'updated',
            'status', p_status
        );
    ELSE
        -- INSERT new product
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

        IF p_image_url IS NOT NULL AND length(trim(p_image_url)) > 0 THEN
            INSERT INTO public.product_images (product_id, url, is_primary, sort_order)
            VALUES (v_product_id, trim(p_image_url), true, 0);
        END IF;

        RETURN jsonb_build_object(
            'success', true,
            'product_id', v_product_id,
            'action', 'created',
            'status', p_status
        );
    END IF;
END;
$function$;
