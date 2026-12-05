-- ============================================================
-- Migration 025: Delivery areas, vendor delivery fees, pinned locations
-- ============================================================
-- * delivery_areas: zones (Freetown East/Central/West, Western Rural and
--   every district) and the areas inside them, each with a map point and
--   a matching radius. Coordinates are approximate town/neighbourhood
--   centres, used to suggest the nearest area; the customer always confirms.
-- * vendor_delivery_fees: a shop's fee per area or for a whole zone
--   (area setting wins over zone setting). Fees are paid in cash to the
--   rider and are never charged in the app.
-- * addresses gain area_id, latitude, longitude, landmark.
-- * wallet_checkout now takes delivery fees from the shop's settings for the
--   customer's address, not from the app, and refuses shops that don't
--   deliver there.
-- ============================================================

CREATE TABLE IF NOT EXISTS public.delivery_areas (
    id          text PRIMARY KEY,
    name        text NOT NULL,
    zone_id     text REFERENCES public.delivery_areas(id),   -- NULL for zones
    district    text NOT NULL,
    latitude    double precision NOT NULL,
    longitude   double precision NOT NULL,
    radius_km   double precision NOT NULL DEFAULT 2.0,
    is_popular  boolean NOT NULL DEFAULT false,
    sort_order  integer NOT NULL DEFAULT 100
);
ALTER TABLE public.delivery_areas ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS delivery_areas_read ON public.delivery_areas;
CREATE POLICY delivery_areas_read ON public.delivery_areas FOR SELECT USING (true);

INSERT INTO public.delivery_areas (id, name, zone_id, district, latitude, longitude, radius_km, is_popular, sort_order) VALUES
-- Zones
('fn-central', 'Freetown Central', NULL, 'Western Area Urban', 8.4840, -13.2340, 3, true, 1),
('fn-east',    'Freetown East',    NULL, 'Western Area Urban', 8.4700, -13.1900, 6, true, 2),
('fn-west',    'Freetown West',    NULL, 'Western Area Urban', 8.4650, -13.2650, 6, true, 3),
('wa-rural',   'Western Area Rural', NULL, 'Western Area Rural', 8.3400, -13.1500, 15, true, 4),
('d-bo',       'Bo District',      NULL, 'Bo',        7.9647, -11.7383, 40, true, 10),
('d-kenema',   'Kenema District',  NULL, 'Kenema',    7.8768, -11.1903, 40, true, 11),
('d-bombali',  'Bombali District', NULL, 'Bombali',   8.8817, -12.0443, 40, true, 12),
('d-kono',     'Kono District',    NULL, 'Kono',      8.6439, -10.9714, 40, true, 13),
('d-portloko', 'Port Loko District', NULL, 'Port Loko', 8.7667, -12.7833, 40, true, 14),
('d-tonkolili','Tonkolili District', NULL, 'Tonkolili', 8.7236, -11.9486, 40, false, 15),
('d-kambia',   'Kambia District',  NULL, 'Kambia',    9.1250, -12.9167, 35, false, 16),
('d-karene',   'Karene District',  NULL, 'Karene',    9.4967, -12.2406, 40, false, 17),
('d-koinadugu','Koinadugu District', NULL, 'Koinadugu', 9.5833, -11.5500, 45, false, 18),
('d-falaba',   'Falaba District',  NULL, 'Falaba',    9.8500, -11.3200, 45, false, 19),
('d-kailahun', 'Kailahun District', NULL, 'Kailahun', 8.2789, -10.5739, 40, false, 20),
('d-moyamba',  'Moyamba District', NULL, 'Moyamba',   8.1606, -12.4333, 40, false, 21),
('d-bonthe',   'Bonthe District',  NULL, 'Bonthe',    7.5264, -12.5050, 40, false, 22),
('d-pujehun',  'Pujehun District', NULL, 'Pujehun',   7.3581, -11.7208, 40, false, 23),
-- Freetown Central
('fn-cbd',          'Central Business District', 'fn-central', 'Western Area Urban', 8.4844, -13.2344, 1.0, true, 1),
('fn-tower-hill',   'Tower Hill',        'fn-central', 'Western Area Urban', 8.4795, -13.2330, 0.8, false, 2),
('fn-kroo-town',    'Kroo Town',         'fn-central', 'Western Area Urban', 8.4890, -13.2430, 0.9, false, 3),
('fn-brookfields',  'Brookfields',       'fn-central', 'Western Area Urban', 8.4740, -13.2450, 1.0, true, 4),
('fn-tengbeh',      'Tengbeh Town',      'fn-central', 'Western Area Urban', 8.4720, -13.2500, 0.9, false, 5),
('fn-new-england',  'New England',       'fn-central', 'Western Area Urban', 8.4700, -13.2400, 0.9, false, 6),
('fn-kingtom',      'Kingtom',           'fn-central', 'Western Area Urban', 8.4880, -13.2500, 1.0, false, 7),
('fn-ginger-hall',  'Ginger Hall',       'fn-central', 'Western Area Urban', 8.4830, -13.2260, 0.8, false, 8),
('fn-mountain-cut', 'Mountain Cut',      'fn-central', 'Western Area Urban', 8.4770, -13.2250, 0.9, false, 9),
('fn-fourah-bay',   'Fourah Bay',        'fn-central', 'Western Area Urban', 8.4880, -13.2190, 0.9, false, 10),
('fn-cline-town',   'Cline Town',        'fn-central', 'Western Area Urban', 8.4910, -13.2130, 1.0, false, 11),
-- Freetown West
('fn-aberdeen',     'Aberdeen',          'fn-west', 'Western Area Urban', 8.4880, -13.2860, 1.5, true, 1),
('fn-lumley',       'Lumley',            'fn-west', 'Western Area Urban', 8.4570, -13.2700, 1.5, true, 2),
('fn-wilberforce',  'Wilberforce',       'fn-west', 'Western Area Urban', 8.4720, -13.2620, 1.2, true, 3),
('fn-hill-station', 'Hill Station',      'fn-west', 'Western Area Urban', 8.4600, -13.2450, 1.5, true, 4),
('fn-murray-town',  'Murray Town',       'fn-west', 'Western Area Urban', 8.4890, -13.2720, 1.0, false, 5),
('fn-congo-cross',  'Congo Cross',       'fn-west', 'Western Area Urban', 8.4800, -13.2580, 0.9, true, 6),
('fn-wilkinson',    'Wilkinson Road',    'fn-west', 'Western Area Urban', 8.4770, -13.2640, 0.9, false, 7),
('fn-signal-hill',  'Signal Hill',       'fn-west', 'Western Area Urban', 8.4650, -13.2550, 1.0, false, 8),
('fn-spur-road',    'Spur Road',         'fn-west', 'Western Area Urban', 8.4640, -13.2620, 1.0, false, 9),
('fn-juba',         'Juba',              'fn-west', 'Western Area Urban', 8.4480, -13.2640, 1.2, false, 10),
('fn-goderich',     'Goderich',          'fn-west', 'Western Area Urban', 8.4320, -13.2860, 1.8, false, 11),
('fn-lakka',        'Lakka',             'fn-west', 'Western Area Urban', 8.4020, -13.2780, 1.8, false, 12),
('fn-hamilton',     'Hamilton',          'fn-west', 'Western Area Urban', 8.3930, -13.2700, 1.8, false, 13),
('fn-regent',       'Regent',            'fn-west', 'Western Area Urban', 8.4420, -13.2280, 1.5, false, 14),
('fn-gloucester',   'Gloucester',        'fn-west', 'Western Area Urban', 8.4520, -13.2330, 1.2, false, 15),
('fn-leicester',    'Leicester',         'fn-west', 'Western Area Urban', 8.4440, -13.2410, 1.2, false, 16),
-- Freetown East
('fn-kissy',        'Kissy',             'fn-east', 'Western Area Urban', 8.4730, -13.1890, 1.8, true, 1),
('fn-ferry-jn',     'Ferry Junction',    'fn-east', 'Western Area Urban', 8.4690, -13.1980, 1.0, false, 2),
('fn-shell',        'Shell / Kissy Mess Mess', 'fn-east', 'Western Area Urban', 8.4740, -13.2030, 1.0, false, 3),
('fn-wellington',   'Wellington',        'fn-east', 'Western Area Urban', 8.4400, -13.1530, 2.0, true, 4),
('fn-calaba-town',  'Calaba Town',       'fn-east', 'Western Area Urban', 8.4170, -13.1360, 1.5, false, 5),
('fn-allen-town',   'Allen Town',        'fn-east', 'Western Area Urban', 8.4050, -13.1300, 1.5, false, 6),
('fn-old-wharf',    'Old Wharf / Kissy Dockyard', 'fn-east', 'Western Area Urban', 8.4800, -13.2060, 1.0, false, 7),
-- Western Area Rural
('wa-jui',          'Jui',               'wa-rural', 'Western Area Rural', 8.3900, -13.1320, 1.8, false, 1),
('wa-hastings',     'Hastings',          'wa-rural', 'Western Area Rural', 8.3780, -13.1350, 2.0, true, 2),
('wa-grafton',      'Grafton',           'wa-rural', 'Western Area Rural', 8.3820, -13.1620, 2.0, false, 3),
('wa-waterloo',     'Waterloo',          'wa-rural', 'Western Area Rural', 8.3380, -13.0710, 3.0, true, 4),
('wa-york',         'York',              'wa-rural', 'Western Area Rural', 8.3300, -13.2600, 3.0, false, 5),
('wa-tokeh',        'Tokeh / River No. 2', 'wa-rural', 'Western Area Rural', 8.3150, -13.2350, 3.0, false, 6),
('wa-kent',         'Kent',              'wa-rural', 'Western Area Rural', 8.1700, -13.1700, 3.0, false, 7),
('wa-tombo',        'Tombo',             'wa-rural', 'Western Area Rural', 8.2300, -13.0900, 3.0, false, 8),
-- Provincial towns
('bo-town',         'Bo City',           'd-bo', 'Bo', 7.9647, -11.7383, 6, true, 1),
('bo-njala',        'Njala',             'd-bo', 'Bo', 8.1150, -12.0790, 5, false, 2),
('kn-town',         'Kenema City',       'd-kenema', 'Kenema', 7.8768, -11.1903, 6, true, 1),
('kn-blama',        'Blama',             'd-kenema', 'Kenema', 7.8740, -11.3460, 5, false, 2),
('bm-makeni',       'Makeni',            'd-bombali', 'Bombali', 8.8817, -12.0443, 6, true, 1),
('ko-koidu',        'Koidu (Sefadu)',    'd-kono', 'Kono', 8.6439, -10.9714, 6, true, 1),
('pl-port-loko',    'Port Loko Town',    'd-portloko', 'Port Loko', 8.7667, -12.7833, 5, false, 1),
('pl-lungi',        'Lungi',             'd-portloko', 'Port Loko', 8.6167, -13.2000, 6, true, 2),
('pl-lunsar',       'Lunsar',            'd-portloko', 'Port Loko', 8.6833, -12.5333, 5, false, 3),
('tk-magburaka',    'Magburaka',         'd-tonkolili', 'Tonkolili', 8.7236, -11.9486, 5, false, 1),
('tk-mile91',       'Mile 91',           'd-tonkolili', 'Tonkolili', 8.4630, -12.2100, 4, false, 2),
('kb-kambia',       'Kambia Town',       'd-kambia', 'Kambia', 9.1250, -12.9167, 5, false, 1),
('kr-kamakwie',     'Kamakwie',          'd-karene', 'Karene', 9.4967, -12.2406, 5, false, 1),
('kd-kabala',       'Kabala',            'd-koinadugu', 'Koinadugu', 9.5833, -11.5500, 5, false, 1),
('kl-kailahun',     'Kailahun Town',     'd-kailahun', 'Kailahun', 8.2789, -10.5739, 5, false, 1),
('kl-segbwema',     'Segbwema',          'd-kailahun', 'Kailahun', 7.9950, -10.9500, 5, false, 2),
('my-moyamba',      'Moyamba Town',      'd-moyamba', 'Moyamba', 8.1606, -12.4333, 5, false, 1),
('bn-bonthe',       'Bonthe Town',       'd-bonthe', 'Bonthe', 7.5264, -12.5050, 5, false, 1),
('bn-mattru',       'Mattru Jong',       'd-bonthe', 'Bonthe', 7.6190, -11.8340, 5, false, 2),
('pj-pujehun',      'Pujehun Town',      'd-pujehun', 'Pujehun', 7.3581, -11.7208, 5, false, 1)
ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, zone_id = EXCLUDED.zone_id, district = EXCLUDED.district,
    latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude, radius_km = EXCLUDED.radius_km,
    is_popular = EXCLUDED.is_popular, sort_order = EXCLUDED.sort_order;

-- ------------------------------------------------------------
-- Shop settings
-- ------------------------------------------------------------
ALTER TABLE public.vendors
    ADD COLUMN IF NOT EXISTS whatsapp_number text,
    ADD COLUMN IF NOT EXISTS area_id text REFERENCES public.delivery_areas(id),
    ADD COLUMN IF NOT EXISTS latitude double precision,
    ADD COLUMN IF NOT EXISTS longitude double precision;

CREATE TABLE IF NOT EXISTS public.vendor_delivery_fees (
    vendor_id    uuid NOT NULL REFERENCES public.vendors(id) ON DELETE CASCADE,
    area_id      text NOT NULL REFERENCES public.delivery_areas(id),
    fee          numeric(12,2) NOT NULL DEFAULT 0 CHECK (fee >= 0 AND fee <= 10000),
    is_available boolean NOT NULL DEFAULT true,
    updated_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (vendor_id, area_id)
);
ALTER TABLE public.vendor_delivery_fees ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS vendor_delivery_fees_read ON public.vendor_delivery_fees;
CREATE POLICY vendor_delivery_fees_read ON public.vendor_delivery_fees FOR SELECT USING (true);

-- Fee for one shop and one area. Returns:
--   {"status":"fee","fee":25}          shop set a fee (area, else its zone)
--   {"status":"unavailable"}            shop doesn't deliver there
--   {"status":"not_set"}                shop hasn't set fees; agree with the shop
CREATE OR REPLACE FUNCTION public.delivery_fee_for(p_vendor_id uuid, p_area_id text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_row  public.vendor_delivery_fees%ROWTYPE;
    v_zone text;
BEGIN
    IF p_area_id IS NULL THEN RETURN jsonb_build_object('status', 'not_set'); END IF;
    SELECT * INTO v_row FROM public.vendor_delivery_fees WHERE vendor_id = p_vendor_id AND area_id = p_area_id;
    IF NOT FOUND THEN
        SELECT zone_id INTO v_zone FROM public.delivery_areas WHERE id = p_area_id;
        IF v_zone IS NOT NULL THEN
            SELECT * INTO v_row FROM public.vendor_delivery_fees WHERE vendor_id = p_vendor_id AND area_id = v_zone;
        END IF;
    END IF;
    IF v_row.vendor_id IS NULL THEN
        RETURN jsonb_build_object('status', 'not_set');
    END IF;
    IF NOT v_row.is_available THEN
        RETURN jsonb_build_object('status', 'unavailable');
    END IF;
    RETURN jsonb_build_object('status', 'fee', 'fee', v_row.fee);
END;
$$;

-- Quote for the checkout screen: one entry per shop in the cart.
CREATE OR REPLACE FUNCTION public.delivery_quote(p_area_id text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('vendor_id', v.id, 'shop_name', v.shop_name)
                              || public.delivery_fee_for(v.id, p_area_id)), '[]'::jsonb)
      FROM public.vendors v
     WHERE v.id IN (SELECT ci.vendor_id FROM public.cart_items ci JOIN public.carts c ON c.id = ci.cart_id
                     WHERE c.customer_id = auth.uid());
$$;

-- Nearest areas to a map pin, closest first (for "Is this your area?").
CREATE OR REPLACE FUNCTION public.nearest_delivery_areas(p_lat double precision, p_lng double precision, p_limit int DEFAULT 3)
RETURNS jsonb
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
    WITH d AS (
        SELECT a.id, a.name, a.zone_id, a.district, a.radius_km,
               6371 * 2 * asin(sqrt(power(sin(radians(a.latitude - p_lat) / 2), 2)
                   + cos(radians(p_lat)) * cos(radians(a.latitude)) * power(sin(radians(a.longitude - p_lng) / 2), 2))) AS km
          FROM public.delivery_areas a
         WHERE a.zone_id IS NOT NULL
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'zone_id', zone_id, 'district', district,
                                                 'distance_km', round(km::numeric, 2), 'inside', km <= radius_km)
                              ORDER BY km), '[]'::jsonb)
      FROM (SELECT * FROM d ORDER BY km LIMIT greatest(1, least(p_limit, 10))) x;
$$;

-- Shop saves its fees in one go: [{"area_id":"fn-lumley","fee":25,"available":true}, ...]
-- An entry with "remove": true deletes that setting.
CREATE OR REPLACE FUNCTION public.vendor_set_delivery_fees(p_fees jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vendor uuid;
    v_e      jsonb;
    v_n      int := 0;
BEGIN
    SELECT id INTO v_vendor FROM public.vendors WHERE profile_id = auth.uid();
    IF v_vendor IS NULL THEN RAISE EXCEPTION 'Only shops can set delivery fees' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF jsonb_typeof(p_fees) <> 'array' OR jsonb_array_length(p_fees) > 200 THEN
        RAISE EXCEPTION 'Invalid fee list' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    FOR v_e IN SELECT jsonb_array_elements(p_fees) LOOP
        IF NOT EXISTS (SELECT 1 FROM public.delivery_areas WHERE id = v_e->>'area_id') THEN
            RAISE EXCEPTION 'Unknown area %', v_e->>'area_id' USING ERRCODE = 'invalid_parameter_value';
        END IF;
        IF COALESCE((v_e->>'remove')::boolean, false) THEN
            DELETE FROM public.vendor_delivery_fees WHERE vendor_id = v_vendor AND area_id = v_e->>'area_id';
        ELSE
            INSERT INTO public.vendor_delivery_fees (vendor_id, area_id, fee, is_available, updated_at)
            VALUES (v_vendor, v_e->>'area_id', round(COALESCE((v_e->>'fee')::numeric, 0), 2),
                    COALESCE((v_e->>'available')::boolean, true), now())
            ON CONFLICT (vendor_id, area_id) DO UPDATE
               SET fee = EXCLUDED.fee, is_available = EXCLUDED.is_available, updated_at = now();
        END IF;
        v_n := v_n + 1;
    END LOOP;
    RETURN jsonb_build_object('success', true, 'saved', v_n);
END;
$$;

-- Shop profile settings that customers see (WhatsApp, base area, pin).
CREATE OR REPLACE FUNCTION public.vendor_update_contact(
    p_whatsapp text, p_area_id text, p_latitude double precision, p_longitude double precision
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_wa text := NULLIF(regexp_replace(COALESCE(p_whatsapp, ''), '[^0-9+]', '', 'g'), '');
BEGIN
    IF v_wa IS NOT NULL AND v_wa !~ '^(\+?232|0)?[0-9]{8}$' THEN
        RAISE EXCEPTION 'Enter a valid Sierra Leone WhatsApp number' USING ERRCODE = 'check_violation';
    END IF;
    IF p_area_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.delivery_areas WHERE id = p_area_id) THEN
        RAISE EXCEPTION 'Unknown area' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    UPDATE public.vendors SET whatsapp_number = v_wa, area_id = p_area_id,
           latitude = p_latitude, longitude = p_longitude, updated_at = now()
     WHERE profile_id = auth.uid();
    IF NOT FOUND THEN RAISE EXCEPTION 'Shop not found' USING ERRCODE = 'no_data_found'; END IF;
    RETURN jsonb_build_object('success', true);
END;
$$;

-- ------------------------------------------------------------
-- Customer addresses: pinned location and area
-- ------------------------------------------------------------
ALTER TABLE public.addresses
    ADD COLUMN IF NOT EXISTS area_id text REFERENCES public.delivery_areas(id),
    ADD COLUMN IF NOT EXISTS latitude double precision,
    ADD COLUMN IF NOT EXISTS longitude double precision,
    ADD COLUMN IF NOT EXISTS landmark text;

-- ------------------------------------------------------------
-- Checkout: fees from the shop's settings for the delivery address
-- ------------------------------------------------------------
-- Replaces the client-supplied fee in wallet_checkout (migration 024).
CREATE OR REPLACE FUNCTION public._checkout_delivery_fee(p_vendor_id uuid, p_address_id uuid) RETURNS numeric
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_area text;
    v_q    jsonb;
BEGIN
    SELECT area_id INTO v_area FROM public.addresses WHERE id = p_address_id;
    v_q := public.delivery_fee_for(p_vendor_id, v_area);
    IF v_q->>'status' = 'unavailable' THEN
        RAISE EXCEPTION '% does not deliver to your area. Remove its items or choose another address.',
            (SELECT shop_name FROM public.vendors WHERE id = p_vendor_id) USING ERRCODE = 'check_violation';
    END IF;
    RETURN COALESCE((v_q->>'fee')::numeric, 0);   -- not_set: agreed with the shop, shown as 0 here
END;
$$;

DO $$
DECLARE
    v_src text;
BEGIN
    SELECT pg_get_functiondef('public.wallet_checkout(text,uuid,text,text[],jsonb)'::regprocedure) INTO v_src;
    IF position('_checkout_delivery_fee' IN v_src) = 0 THEN
        v_src := replace(v_src,
            'v_fee        := COALESCE((p_delivery -> ''fees'' ->> v_vendor.vendor_id::text)::numeric, 0);',
            'v_fee        := public._checkout_delivery_fee(v_vendor.vendor_id, p_shipping_address_id);');
        IF position('_checkout_delivery_fee' IN v_src) = 0 THEN
            RAISE EXCEPTION 'wallet_checkout fee line not found; migration 024 changed';
        END IF;
        EXECUTE v_src;
    END IF;
END $$;

DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY['public._checkout_delivery_fee(uuid,uuid)'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    END LOOP;
    FOREACH f IN ARRAY ARRAY[
        'public.delivery_quote(text)', 'public.vendor_set_delivery_fees(jsonb)',
        'public.vendor_update_contact(text,text,double precision,double precision)'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    END LOOP;
    -- Public lookups (product pages show fees before sign-in).
    GRANT EXECUTE ON FUNCTION public.delivery_fee_for(uuid, text) TO anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.nearest_delivery_areas(double precision, double precision, int) TO anon, authenticated;
END $$;
