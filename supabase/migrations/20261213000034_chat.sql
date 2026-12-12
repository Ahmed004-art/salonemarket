-- ============================================================
-- In-app chat
--
-- One conversation per customer and shop (like a WhatsApp chat with that
-- shop), plus one "SaloneMarket Support" conversation per user.
-- Everything after "Pay" shows up in the shop conversation:
--   * order cards and status lines (posted by triggers, not by people),
--   * cancellation requests and SaloneMarket decisions as action cards,
--   * live-tracking starts.
-- People send text, photos, a location pin or a product card.
--
-- Who can read a conversation:
--   customer  -> the conversation's customer
--   shop      -> the owner of the conversation's shop
--   admin     -> only support conversations, and shop conversations where
--                someone asked SaloneMarket for help (help_opened_at)
-- The delivery code is never put in a message (the shop can read them).
-- ============================================================

-- ------------------------------------------------------------
-- 1. Tables
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.conversations (
    id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    kind                  text NOT NULL CHECK (kind IN ('shop', 'support')),
    customer_id           uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    vendor_id             uuid REFERENCES public.vendors(id) ON DELETE CASCADE,
    help_opened_at        timestamptz,
    last_message_at       timestamptz NOT NULL DEFAULT now(),
    last_message_preview  text,
    last_sender_id        uuid,
    created_at            timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT conversations_kind_vendor CHECK ((kind = 'shop') = (vendor_id IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_conversations_shop ON public.conversations (customer_id, vendor_id) WHERE kind = 'shop';
CREATE UNIQUE INDEX IF NOT EXISTS uq_conversations_support ON public.conversations (customer_id) WHERE kind = 'support';
CREATE INDEX IF NOT EXISTS idx_conversations_vendor ON public.conversations (vendor_id, last_message_at DESC);
CREATE INDEX IF NOT EXISTS idx_conversations_customer ON public.conversations (customer_id, last_message_at DESC);
CREATE INDEX IF NOT EXISTS idx_conversations_help ON public.conversations (last_message_at DESC)
    WHERE kind = 'support' OR help_opened_at IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.messages (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    conversation_id  uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    sender_id        uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    sender_role      text NOT NULL CHECK (sender_role IN ('customer', 'shop', 'admin', 'system')),
    kind             text NOT NULL CHECK (kind IN ('text', 'image', 'location', 'product', 'order', 'case', 'system')),
    body             text,
    meta             jsonb NOT NULL DEFAULT '{}'::jsonb,
    attachment_path  text,
    -- Roles for which this message counts as unread / needs attention.
    alert_roles      text[] NOT NULL DEFAULT '{}',
    client_id        text,
    created_at       timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_messages_client ON public.messages (sender_id, client_id) WHERE client_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_messages_conversation ON public.messages (conversation_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_messages_sender_recent ON public.messages (sender_id, created_at DESC) WHERE sender_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.conversation_reads (
    conversation_id  uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
    user_id          uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    last_read_at     timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (conversation_id, user_id)
);

-- ------------------------------------------------------------
-- 2. Access
-- ------------------------------------------------------------
-- The caller's role in a conversation, or NULL if they can't see it.
CREATE OR REPLACE FUNCTION public.chat_role(p_conversation_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
    SELECT CASE
        WHEN c.customer_id = auth.uid() THEN 'customer'
        WHEN c.kind = 'shop' AND EXISTS (SELECT 1 FROM public.vendors v WHERE v.id = c.vendor_id AND v.profile_id = auth.uid()) THEN 'shop'
        WHEN public.is_admin() AND (c.kind = 'support' OR c.help_opened_at IS NOT NULL) THEN 'admin'
    END
    FROM public.conversations c WHERE c.id = p_conversation_id;
$$;

ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversation_reads ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS conversations_select ON public.conversations;
CREATE POLICY conversations_select ON public.conversations FOR SELECT TO authenticated
    USING (public.chat_role(id) IS NOT NULL);
DROP POLICY IF EXISTS messages_select ON public.messages;
CREATE POLICY messages_select ON public.messages FOR SELECT TO authenticated
    USING (public.chat_role(conversation_id) IS NOT NULL);
-- Members see each other's read position (for "read" ticks).
DROP POLICY IF EXISTS conversation_reads_select ON public.conversation_reads;
CREATE POLICY conversation_reads_select ON public.conversation_reads FOR SELECT TO authenticated
    USING (public.chat_role(conversation_id) IS NOT NULL);
-- No insert/update/delete policies: every change goes through the functions below.

-- ------------------------------------------------------------
-- 3. Internal helpers
-- ------------------------------------------------------------
-- The customer-shop conversation, created on first use.
CREATE OR REPLACE FUNCTION public._shop_conversation(p_customer_id uuid, p_vendor_id uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
    SELECT id INTO v_id FROM public.conversations
     WHERE kind = 'shop' AND customer_id = p_customer_id AND vendor_id = p_vendor_id;
    IF v_id IS NULL THEN
        INSERT INTO public.conversations (kind, customer_id, vendor_id)
        VALUES ('shop', p_customer_id, p_vendor_id)
        ON CONFLICT (customer_id, vendor_id) WHERE kind = 'shop' DO NOTHING
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            SELECT id INTO v_id FROM public.conversations
             WHERE kind = 'shop' AND customer_id = p_customer_id AND vendor_id = p_vendor_id;
        END IF;
    END IF;
    RETURN v_id;
END;
$$;

-- Adds a message and updates the conversation's last-message summary.
CREATE OR REPLACE FUNCTION public._post_message(
    p_conversation_id uuid, p_sender_id uuid, p_sender_role text, p_kind text, p_body text,
    p_meta jsonb DEFAULT '{}'::jsonb, p_attachment_path text DEFAULT NULL, p_client_id text DEFAULT NULL,
    p_alert_roles text[] DEFAULT NULL
) RETURNS public.messages
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_msg     public.messages%ROWTYPE;
    v_alert   text[];
    v_preview text;
BEGIN
    v_alert := COALESCE(p_alert_roles, array_remove(ARRAY['customer', 'shop', 'admin'], p_sender_role));
    INSERT INTO public.messages (conversation_id, sender_id, sender_role, kind, body, meta, attachment_path, alert_roles, client_id)
    VALUES (p_conversation_id, p_sender_id, p_sender_role, p_kind, p_body, COALESCE(p_meta, '{}'::jsonb), p_attachment_path, v_alert, p_client_id)
    RETURNING * INTO v_msg;

    v_preview := CASE p_kind
        WHEN 'image'    THEN '📷 Photo' || COALESCE(': ' || left(p_body, 80), '')
        WHEN 'location' THEN '📍 Location'
        WHEN 'product'  THEN '🛍 ' || COALESCE(p_meta ->> 'name', 'Product')
        ELSE left(regexp_replace(COALESCE(p_body, ''), '\s+', ' ', 'g'), 120)
    END;
    UPDATE public.conversations
       SET last_message_at = v_msg.created_at, last_message_preview = v_preview, last_sender_id = p_sender_id
     WHERE id = p_conversation_id;
    RETURN v_msg;
END;
$$;

-- A system line in the customer-shop conversation of a vendor order.
CREATE OR REPLACE FUNCTION public._post_order_event(
    p_vendor_order_id uuid, p_kind text, p_body text, p_meta jsonb, p_alert_roles text[]
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo   public.vendor_orders%ROWTYPE;
    v_conv uuid;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id;
    IF NOT FOUND THEN RETURN NULL; END IF;
    v_conv := public._shop_conversation(v_vo.customer_id, v_vo.vendor_id);
    PERFORM public._post_message(v_conv, NULL, 'system', p_kind, p_body,
        jsonb_build_object('vendor_order_id', v_vo.id, 'customer_order_id', v_vo.customer_order_id) || COALESCE(p_meta, '{}'::jsonb),
        NULL, NULL, p_alert_roles);
    RETURN v_conv;
END;
$$;

-- ------------------------------------------------------------
-- 4. What people can do
-- ------------------------------------------------------------
-- Customer opens (or reopens) the chat with a shop, e.g. "Ask the shop".
CREATE OR REPLACE FUNCTION public.start_shop_conversation(p_vendor_id uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uid uuid := auth.uid();
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF COALESCE((SELECT role FROM public.profiles WHERE id = v_uid), '') <> 'customer' THEN
        RAISE EXCEPTION 'Only customer accounts can message shops.' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.vendors WHERE id = p_vendor_id AND status = 'active') THEN
        RAISE EXCEPTION 'This shop is not available.' USING ERRCODE = 'no_data_found';
    END IF;
    RETURN public._shop_conversation(v_uid, p_vendor_id);
END;
$$;

-- The conversation for one of the caller's orders (customer or shop side).
CREATE OR REPLACE FUNCTION public.order_conversation(p_vendor_order_id uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_vo public.vendor_orders%ROWTYPE;
BEGIN
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id;
    IF NOT FOUND OR NOT (
        v_vo.customer_id = auth.uid()
        OR EXISTS (SELECT 1 FROM public.vendors WHERE id = v_vo.vendor_id AND profile_id = auth.uid())
        OR public.is_admin()
    ) THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;
    RETURN public._shop_conversation(v_vo.customer_id, v_vo.vendor_id);
END;
$$;

-- The caller's "SaloneMarket Support" conversation.
CREATE OR REPLACE FUNCTION public.start_support_conversation() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid uuid := auth.uid();
    v_id  uuid;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    IF public.is_admin() THEN
        RAISE EXCEPTION 'Administrators answer support chats; they don''t open one.' USING ERRCODE = 'check_violation';
    END IF;
    SELECT id INTO v_id FROM public.conversations WHERE kind = 'support' AND customer_id = v_uid;
    IF v_id IS NULL THEN
        INSERT INTO public.conversations (kind, customer_id) VALUES ('support', v_uid)
        ON CONFLICT (customer_id) WHERE kind = 'support' DO NOTHING
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            SELECT id INTO v_id FROM public.conversations WHERE kind = 'support' AND customer_id = v_uid;
        ELSE
            PERFORM public._post_message(v_id, NULL, 'system', 'system',
                'Hi! Tell us what you need help with. The SaloneMarket team replies here, usually within a few hours.',
                '{}'::jsonb, NULL, NULL, '{}'::text[]);
        END IF;
    END IF;
    RETURN v_id;
END;
$$;

-- Sends a text, photo, location or product card. Safe to retry with the
-- same p_client_id (returns the original message).
CREATE OR REPLACE FUNCTION public.send_message(
    p_conversation_id uuid, p_kind text, p_body text DEFAULT NULL, p_meta jsonb DEFAULT '{}'::jsonb,
    p_attachment_path text DEFAULT NULL, p_client_id text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid    uuid := auth.uid();
    v_conv   public.conversations%ROWTYPE;
    v_role   text;
    v_msg    public.messages%ROWTYPE;
    v_body   text := NULLIF(btrim(COALESCE(p_body, '')), '');
    v_meta   jsonb := '{}'::jsonb;
    v_recent int;
    v_lat    numeric;
    v_lng    numeric;
    v_prod   record;
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    SELECT * INTO v_conv FROM public.conversations WHERE id = p_conversation_id;
    v_role := public.chat_role(p_conversation_id);
    IF v_conv.id IS NULL OR v_role IS NULL THEN
        RAISE EXCEPTION 'Conversation not found' USING ERRCODE = 'no_data_found';
    END IF;

    -- A retry after a lost connection returns the message that was saved.
    IF p_client_id IS NOT NULL THEN
        SELECT * INTO v_msg FROM public.messages WHERE sender_id = v_uid AND client_id = p_client_id;
        IF FOUND THEN RETURN to_jsonb(v_msg) || jsonb_build_object('idempotent_replay', true); END IF;
        IF length(p_client_id) > 64 THEN
            RAISE EXCEPTION 'Invalid message id' USING ERRCODE = 'invalid_parameter_value';
        END IF;
    END IF;

    IF NOT COALESCE((SELECT is_active FROM public.profiles WHERE id = v_uid), false) THEN
        RAISE EXCEPTION 'Your account is suspended. Contact support.' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF p_kind NOT IN ('text', 'image', 'location', 'product') THEN
        RAISE EXCEPTION 'Unsupported message type' USING ERRCODE = 'invalid_parameter_value';
    END IF;

    SELECT count(*) INTO v_recent FROM public.messages
     WHERE sender_id = v_uid AND created_at > now() - interval '1 minute';
    IF v_recent >= 20 THEN
        RAISE EXCEPTION 'You are sending messages too fast. Wait a moment and try again.' USING ERRCODE = 'check_violation';
    END IF;

    IF p_kind = 'text' THEN
        IF v_body IS NULL THEN RAISE EXCEPTION 'Message is empty' USING ERRCODE = 'invalid_parameter_value'; END IF;
        IF length(v_body) > 2000 THEN
            RAISE EXCEPTION 'Message is too long (2,000 characters max)' USING ERRCODE = 'invalid_parameter_value';
        END IF;
    ELSIF p_kind = 'image' THEN
        IF p_attachment_path IS NULL
           OR p_attachment_path !~ ('^' || p_conversation_id::text || '/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$')
           OR NOT EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = 'chat-media' AND name = p_attachment_path) THEN
            RAISE EXCEPTION 'Photo upload not found. Try again.' USING ERRCODE = 'invalid_parameter_value';
        END IF;
        IF length(COALESCE(v_body, '')) > 500 THEN
            RAISE EXCEPTION 'Caption is too long (500 characters max)' USING ERRCODE = 'invalid_parameter_value';
        END IF;
        v_meta := jsonb_build_object(
            'width', CASE WHEN jsonb_typeof(p_meta -> 'width') = 'number' THEN p_meta -> 'width' END,
            'height', CASE WHEN jsonb_typeof(p_meta -> 'height') = 'number' THEN p_meta -> 'height' END);
    ELSIF p_kind = 'location' THEN
        BEGIN
            v_lat := (p_meta ->> 'lat')::numeric;
            v_lng := (p_meta ->> 'lng')::numeric;
        EXCEPTION WHEN others THEN
            v_lat := NULL;
        END;
        IF v_lat IS NULL OR v_lng IS NULL OR v_lat NOT BETWEEN -90 AND 90 OR v_lng NOT BETWEEN -180 AND 180 THEN
            RAISE EXCEPTION 'Invalid location' USING ERRCODE = 'invalid_parameter_value';
        END IF;
        v_meta := jsonb_build_object('lat', round(v_lat, 6), 'lng', round(v_lng, 6), 'label', left(p_meta ->> 'label', 120));
        v_body := NULL;
    ELSIF p_kind = 'product' THEN
        IF v_conv.kind <> 'shop' THEN
            RAISE EXCEPTION 'Products can only be shared with a shop' USING ERRCODE = 'invalid_parameter_value';
        END IF;
        SELECT p.id, p.name, p.price,
               (SELECT pi.url FROM public.product_images pi WHERE pi.product_id = p.id
                 ORDER BY pi.is_primary DESC, pi.sort_order, pi.created_at LIMIT 1) AS image_url
          INTO v_prod
          FROM public.products p
         WHERE p.id = NULLIF(p_meta ->> 'product_id', '')::uuid AND p.vendor_id = v_conv.vendor_id;
        IF v_prod.id IS NULL THEN
            RAISE EXCEPTION 'Product not found in this shop' USING ERRCODE = 'invalid_parameter_value';
        END IF;
        v_meta := jsonb_build_object('product_id', v_prod.id, 'name', v_prod.name, 'price', v_prod.price, 'image_url', v_prod.image_url);
        v_body := NULL;
    END IF;

    -- Deals outside the app aren't protected: flag phone numbers and
    -- payment talk so the app can show a warning under the message.
    IF v_body IS NOT NULL AND v_role <> 'admin' AND (
        v_body ~ '(\+?232[[:space:]-]?|(^|[^0-9])0)[0-9]{2}[[:space:]-]?[0-9]{3}[[:space:]-]?[0-9]{3}([^0-9]|$)'
        OR v_body ~* '(orange[[:space:]]*money|afri[[:space:]]*money|africell[[:space:]]*money|\mmomo\M|send[[:space:]]+(me[[:space:]]+)?(the[[:space:]]+)?money|pay[[:space:]]+(me[[:space:]]+)?direct|pay[[:space:]]+outside|whats[[:space:]]*app)'
    ) THEN
        v_meta := v_meta || jsonb_build_object('warn', true);
    END IF;

    BEGIN
        v_msg := public._post_message(p_conversation_id, v_uid, v_role, p_kind, v_body, v_meta,
                                      CASE WHEN p_kind = 'image' THEN p_attachment_path END, p_client_id);
    EXCEPTION WHEN unique_violation THEN
        -- Two retries arrived at the same time.
        SELECT * INTO v_msg FROM public.messages WHERE sender_id = v_uid AND client_id = p_client_id;
        RETURN to_jsonb(v_msg) || jsonb_build_object('idempotent_replay', true);
    END;

    INSERT INTO public.conversation_reads (conversation_id, user_id, last_read_at)
    VALUES (p_conversation_id, v_uid, v_msg.created_at)
    ON CONFLICT (conversation_id, user_id) DO UPDATE SET last_read_at = greatest(public.conversation_reads.last_read_at, EXCLUDED.last_read_at);
    RETURN to_jsonb(v_msg) || jsonb_build_object('idempotent_replay', false);
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_conversation_read(p_conversation_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF public.chat_role(p_conversation_id) IS NULL THEN
        RAISE EXCEPTION 'Conversation not found' USING ERRCODE = 'no_data_found';
    END IF;
    INSERT INTO public.conversation_reads (conversation_id, user_id, last_read_at)
    VALUES (p_conversation_id, auth.uid(), clock_timestamp())
    ON CONFLICT (conversation_id, user_id) DO UPDATE SET last_read_at = greatest(public.conversation_reads.last_read_at, EXCLUDED.last_read_at);
END;
$$;

-- The caller's chats, newest first, with everything the inbox shows.
CREATE OR REPLACE FUNCTION public.my_conversations() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_uid   uuid := auth.uid();
    v_admin boolean := public.is_admin();
BEGIN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = 'insufficient_privilege'; END IF;
    RETURN COALESCE((
        SELECT jsonb_agg(row_to_json(x) ORDER BY x.last_message_at DESC)
        FROM (
            SELECT c.id, c.kind, r.my_role, c.vendor_id, c.customer_id,
                   c.last_message_at, c.last_message_preview, c.last_sender_id,
                   c.help_opened_at IS NOT NULL AS help_opened,
                   CASE
                       WHEN c.kind = 'support' AND r.my_role = 'customer' THEN 'SaloneMarket Support'
                       WHEN c.kind = 'support' THEN COALESCE(NULLIF(cp.full_name, ''), 'Customer') || ' · Support'
                       WHEN r.my_role = 'customer' THEN v.shop_name
                       WHEN r.my_role = 'shop' THEN COALESCE(NULLIF(cp.full_name, ''), 'Customer')
                       ELSE v.shop_name || ' · ' || COALESCE(NULLIF(cp.full_name, ''), 'Customer')
                   END AS title,
                   CASE
                       WHEN c.kind = 'support' AND r.my_role = 'customer' THEN NULL
                       WHEN r.my_role = 'customer' THEN v.logo_url
                       ELSE cp.avatar_url
                   END AS avatar_url,
                   -- Phone for the Call button: the shop's public number; a
                   -- customer's number only once they have ordered from the shop.
                   CASE
                       WHEN c.kind <> 'shop' THEN NULL
                       WHEN r.my_role = 'customer' THEN v.phone
                       WHEN EXISTS (SELECT 1 FROM public.vendor_orders vo WHERE vo.customer_id = c.customer_id
                                       AND vo.vendor_id = c.vendor_id AND vo.escrow_status IN ('held', 'legacy', 'released', 'refunded'))
                           THEN cp.phone
                   END AS call_phone,
                   (SELECT count(*) FROM public.messages m
                     WHERE m.conversation_id = c.id
                       AND m.created_at > COALESCE(cr.last_read_at, '-infinity'::timestamptz)
                       AND m.sender_id IS DISTINCT FROM v_uid
                       AND r.my_role = ANY (m.alert_roles)) AS unread,
                   (SELECT count(*) FROM public.vendor_orders vo
                     WHERE c.kind = 'shop' AND vo.customer_id = c.customer_id AND vo.vendor_id = c.vendor_id
                       AND vo.escrow_status IN ('held', 'legacy') AND vo.status NOT IN ('delivered', 'cancelled')) AS active_orders,
                   EXISTS (SELECT 1 FROM public.refund_requests rr JOIN public.vendor_orders vo ON vo.id = rr.vendor_order_id
                            WHERE c.kind = 'shop' AND vo.customer_id = c.customer_id AND vo.vendor_id = c.vendor_id
                              AND rr.status IN ('pending', 'escalated')) AS open_case
              FROM public.conversations c
              CROSS JOIN LATERAL (SELECT CASE
                    WHEN c.customer_id = v_uid THEN 'customer'
                    WHEN c.kind = 'shop' AND EXISTS (SELECT 1 FROM public.vendors vv WHERE vv.id = c.vendor_id AND vv.profile_id = v_uid) THEN 'shop'
                    WHEN v_admin AND (c.kind = 'support' OR c.help_opened_at IS NOT NULL) THEN 'admin'
                 END AS my_role) r
              LEFT JOIN public.vendors v ON v.id = c.vendor_id
              LEFT JOIN public.profiles cp ON cp.id = c.customer_id
              LEFT JOIN public.conversation_reads cr ON cr.conversation_id = c.id AND cr.user_id = v_uid
             WHERE r.my_role IS NOT NULL
               -- Inquiry chats with no message yet don't clutter the inbox.
               AND c.last_message_preview IS NOT NULL
             ORDER BY c.last_message_at DESC
             LIMIT 300
        ) x
    ), '[]'::jsonb);
END;
$$;

-- One conversation's header info (same fields as the inbox).
CREATE OR REPLACE FUNCTION public.conversation_info(p_conversation_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_role text := public.chat_role(p_conversation_id);
    v_c    public.conversations%ROWTYPE;
    v_v    public.vendors%ROWTYPE;
    v_p    public.profiles%ROWTYPE;
BEGIN
    IF v_role IS NULL THEN RAISE EXCEPTION 'Conversation not found' USING ERRCODE = 'no_data_found'; END IF;
    SELECT * INTO v_c FROM public.conversations WHERE id = p_conversation_id;
    SELECT * INTO v_v FROM public.vendors WHERE id = v_c.vendor_id;
    SELECT * INTO v_p FROM public.profiles WHERE id = v_c.customer_id;
    RETURN jsonb_build_object(
        'id', v_c.id, 'kind', v_c.kind, 'my_role', v_role, 'vendor_id', v_c.vendor_id, 'customer_id', v_c.customer_id,
        'help_opened', v_c.help_opened_at IS NOT NULL,
        'title', CASE
            WHEN v_c.kind = 'support' AND v_role = 'customer' THEN 'SaloneMarket Support'
            WHEN v_c.kind = 'support' THEN COALESCE(NULLIF(v_p.full_name, ''), 'Customer') || ' · Support'
            WHEN v_role = 'customer' THEN v_v.shop_name
            WHEN v_role = 'shop' THEN COALESCE(NULLIF(v_p.full_name, ''), 'Customer')
            ELSE v_v.shop_name || ' · ' || COALESCE(NULLIF(v_p.full_name, ''), 'Customer') END,
        'avatar_url', CASE WHEN v_c.kind = 'support' AND v_role = 'customer' THEN NULL
                           WHEN v_role = 'customer' THEN v_v.logo_url ELSE v_p.avatar_url END,
        'shop_rating', v_v.rating_avg, 'shop_rating_count', v_v.rating_count,
        'call_phone', CASE
            WHEN v_c.kind <> 'shop' THEN NULL
            WHEN v_role = 'customer' THEN v_v.phone
            WHEN EXISTS (SELECT 1 FROM public.vendor_orders vo WHERE vo.customer_id = v_c.customer_id
                            AND vo.vendor_id = v_c.vendor_id AND vo.escrow_status IN ('held', 'legacy', 'released', 'refunded'))
                THEN v_p.phone END,
        -- Orders between these two that are still open, newest first.
        'active_orders', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('vendor_order_id', vo.id, 'customer_order_id', vo.customer_order_id,
                       'status', vo.status, 'amount', vo.subtotal + COALESCE(vo.delivery_fee, 0), 'created_at', vo.created_at,
                       'open_case', EXISTS (SELECT 1 FROM public.refund_requests rr WHERE rr.vendor_order_id = vo.id AND rr.status IN ('pending', 'escalated')))
                     ORDER BY vo.created_at DESC)
              FROM public.vendor_orders vo
             WHERE v_c.kind = 'shop' AND vo.customer_id = v_c.customer_id AND vo.vendor_id = v_c.vendor_id
               AND vo.escrow_status IN ('held', 'legacy') AND vo.status NOT IN ('delivered', 'cancelled')), '[]'::jsonb),
        -- When each other member last read (for "read" ticks).
        'others_read_at', (SELECT max(cr.last_read_at) FROM public.conversation_reads cr
                            WHERE cr.conversation_id = v_c.id AND cr.user_id <> auth.uid())
    );
END;
$$;

-- Customer asks SaloneMarket to step in on an order (didn't arrive, wrong
-- item, shop not answering...). SaloneMarket joins the shop chat to decide.
CREATE OR REPLACE FUNCTION public.customer_request_help(p_vendor_order_id uuid, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo public.vendor_orders%ROWTYPE;
    v_id uuid;
    v_owner uuid;
BEGIN
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Tell us what went wrong' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = p_vendor_order_id FOR UPDATE;
    IF NOT FOUND OR v_vo.customer_id <> auth.uid() THEN
        RAISE EXCEPTION 'Order not found' USING ERRCODE = 'no_data_found';
    END IF;
    IF v_vo.escrow_status <> 'held' OR v_vo.status IN ('delivered', 'cancelled') THEN
        RAISE EXCEPTION 'This order is closed. Contact SaloneMarket Support for help.' USING ERRCODE = 'check_violation';
    END IF;
    INSERT INTO public.refund_requests (vendor_order_id, customer_id, kind, opened_by, reason, status)
    VALUES (v_vo.id, v_vo.customer_id, 'dispute', 'customer', left(p_reason, 500), 'escalated') RETURNING id INTO v_id;
    SELECT profile_id INTO v_owner FROM public.vendors WHERE id = v_vo.vendor_id;
    PERFORM public._notify(v_owner, 'refund', 'Customer asked SaloneMarket for help #' || public._short(v_vo.id),
        left(p_reason, 200), jsonb_build_object('vendor_order_id', v_vo.id));
    PERFORM public._notify(p.id, 'refund', 'Help requested #' || public._short(v_vo.id), left(p_reason, 200),
        jsonb_build_object('refund_request_id', v_id)) FROM public.profiles p WHERE p.role = 'admin';
    RETURN jsonb_build_object('success', true, 'refund_request_id', v_id);
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'There is already an open case for this order. SaloneMarket will reply in the chat.' USING ERRCODE = 'unique_violation';
END;
$$;

-- Report a conversation (harassment, scam attempt...). SaloneMarket can
-- then read it.
CREATE OR REPLACE FUNCTION public.report_conversation(p_conversation_id uuid, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_role text := public.chat_role(p_conversation_id);
BEGIN
    IF v_role IS NULL OR v_role = 'admin' THEN RAISE EXCEPTION 'Conversation not found' USING ERRCODE = 'no_data_found'; END IF;
    IF COALESCE(trim(p_reason), '') = '' THEN
        RAISE EXCEPTION 'Tell us what happened' USING ERRCODE = 'invalid_parameter_value';
    END IF;
    UPDATE public.conversations SET help_opened_at = COALESCE(help_opened_at, now()) WHERE id = p_conversation_id;
    PERFORM public._post_message(p_conversation_id, NULL, 'system', 'system',
        'This chat was reported to SaloneMarket. Our team can now read it and will step in if needed.',
        jsonb_build_object('event', 'reported'), NULL, NULL, ARRAY['admin']);
    PERFORM public._notify(p.id, 'system', 'Chat reported', left(p_reason, 200),
        jsonb_build_object('conversation_id', p_conversation_id)) FROM public.profiles p WHERE p.role = 'admin';
    INSERT INTO public.admin_audit_log (admin_id, action, target_type, target_id, details)
    VALUES (auth.uid(), 'report_conversation', 'conversation', p_conversation_id, jsonb_build_object('reason', left(p_reason, 500), 'by', v_role));
    RETURN jsonb_build_object('success', true);
END;
$$;

-- ------------------------------------------------------------
-- 5. Order and case events become chat lines
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._chat_vendor_order_event() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_no     text := '#' || public._short(NEW.id);
    v_amount numeric := NEW.subtotal + COALESCE(NEW.delivery_fee, 0);
BEGIN
    -- Paid: the money is now held until delivery.
    IF NEW.escrow_status = 'held' AND (TG_OP = 'INSERT' OR OLD.escrow_status IS DISTINCT FROM 'held') THEN
        PERFORM public._post_order_event(NEW.id, 'order',
            'Order ' || v_no || ' paid · ' || public._money(v_amount) || ' held safely until delivery',
            jsonb_build_object('event', 'paid', 'amount', v_amount, 'status', NEW.status), ARRAY['shop']);
        RETURN NEW;
    END IF;
    IF TG_OP <> 'UPDATE' OR NEW.status IS NOT DISTINCT FROM OLD.status
       OR NEW.escrow_status NOT IN ('held', 'legacy', 'released', 'refunded') THEN
        RETURN NEW;
    END IF;

    IF NEW.status = 'processing' THEN
        PERFORM public._post_order_event(NEW.id, 'system', 'The shop is preparing order ' || v_no,
            jsonb_build_object('event', 'processing'), ARRAY['customer']);
    ELSIF NEW.status = 'ready_for_pickup' THEN
        PERFORM public._post_order_event(NEW.id, 'system', 'Order ' || v_no || ' is packed and ready',
            jsonb_build_object('event', 'ready'), ARRAY['customer']);
    ELSIF NEW.status = 'shipped' THEN
        PERFORM public._post_order_event(NEW.id, 'system', 'Order ' || v_no || ' is on its way',
            jsonb_build_object('event', 'shipped'), ARRAY['customer']);
    ELSIF NEW.status = 'delivered' THEN
        PERFORM public._post_order_event(NEW.id, 'system',
            'Order ' || v_no || ' delivered' || CASE WHEN NEW.escrow_status = 'released' THEN ' · payment released to the shop' ELSE '' END,
            jsonb_build_object('event', 'delivered'), ARRAY['customer']);
    ELSIF NEW.status = 'cancelled' THEN
        PERFORM public._post_order_event(NEW.id, 'system',
            'Order ' || v_no || ' cancelled'
            || CASE WHEN NEW.escrow_status = 'refunded' THEN ' · ' || public._money(v_amount) || ' refunded to the customer''s wallet' ELSE '' END
            || CASE WHEN COALESCE(NEW.cancellation_reason, '') <> '' THEN '. Reason: ' || left(NEW.cancellation_reason, 200) ELSE '' END,
            jsonb_build_object('event', 'cancelled', 'by', NEW.cancelled_by),
            CASE NEW.cancelled_by WHEN 'customer' THEN ARRAY['shop'] WHEN 'vendor' THEN ARRAY['customer'] ELSE ARRAY['customer', 'shop'] END);
    END IF;
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    -- A chat problem must never block an order or a payment.
    RAISE WARNING 'chat order event failed: %', SQLERRM;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_chat_vendor_order_event ON public.vendor_orders;
CREATE TRIGGER trg_chat_vendor_order_event AFTER INSERT OR UPDATE OF status, escrow_status ON public.vendor_orders
    FOR EACH ROW EXECUTE FUNCTION public._chat_vendor_order_event();

CREATE OR REPLACE FUNCTION public._chat_case_event() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
    v_vo    public.vendor_orders%ROWTYPE;
    v_conv  uuid;
    v_no    text;
    v_body  text;
    v_alert text[];
    v_help  boolean := false;
BEGIN
    IF TG_OP = 'UPDATE' AND NEW.status IS NOT DISTINCT FROM OLD.status THEN RETURN NEW; END IF;
    SELECT * INTO v_vo FROM public.vendor_orders WHERE id = NEW.vendor_order_id;
    v_no := '#' || public._short(v_vo.id);

    IF TG_OP = 'INSERT' THEN
        IF NEW.kind = 'cancellation' THEN
            v_body := 'Cancellation requested for order ' || v_no || ': "' || left(NEW.reason, 300) || '"';
            v_alert := ARRAY['shop'];
        ELSIF NEW.opened_by = 'vendor' THEN
            v_body := 'The shop reported a delivery problem on order ' || v_no || ': "' || left(NEW.reason, 300)
                      || '". SaloneMarket will review it in this chat.';
            v_alert := ARRAY['customer', 'admin'];
            v_help := true;
        ELSE
            v_body := 'The customer asked SaloneMarket for help with order ' || v_no || ': "' || left(NEW.reason, 300)
                      || '". SaloneMarket will reply in this chat.';
            v_alert := ARRAY['shop', 'admin'];
            v_help := true;
        END IF;
    ELSIF NEW.status = 'escalated' THEN
        v_body := 'The shop declined the cancellation' || COALESCE(': "' || left(NEW.vendor_response, 300) || '"', '')
                  || '. SaloneMarket will decide in this chat within 48 hours. The money stays protected.';
        v_alert := ARRAY['customer', 'admin'];
        v_help := true;
    ELSIF NEW.status = 'refunded' THEN
        v_body := CASE WHEN NEW.admin_notes IS NOT NULL
                       THEN 'SaloneMarket decided: the customer is refunded. "' || left(NEW.admin_notes, 300) || '"'
                       WHEN TG_OP = 'UPDATE' AND OLD.status = 'pending' AND NEW.kind = 'cancellation'
                           THEN 'The shop accepted the cancellation of order ' || v_no || '.'
                       ELSE 'Case for order ' || v_no || ' closed: the order is cancelled and refunded.' END;
        v_alert := CASE WHEN NEW.admin_notes IS NOT NULL THEN ARRAY['customer', 'shop'] ELSE ARRAY['customer'] END;
    ELSIF NEW.status = 'released' THEN
        v_body := 'SaloneMarket decided: the payment is released to the shop. "' || left(COALESCE(NEW.admin_notes, ''), 300) || '"';
        v_alert := ARRAY['customer', 'shop'];
    ELSIF NEW.status = 'rejected' THEN
        v_body := 'SaloneMarket reviewed the case: order ' || v_no || ' continues. "' || left(COALESCE(NEW.admin_notes, ''), 300) || '"';
        v_alert := ARRAY['customer', 'shop'];
    ELSE
        v_body := 'Request for order ' || v_no || ' closed.';
        v_alert := ARRAY['customer', 'shop'];
    END IF;

    v_conv := public._shop_conversation(v_vo.customer_id, v_vo.vendor_id);
    IF v_help THEN
        UPDATE public.conversations SET help_opened_at = COALESCE(help_opened_at, now()) WHERE id = v_conv;
    END IF;
    PERFORM public._post_message(v_conv, NULL, 'system', 'case', v_body,
        jsonb_build_object('refund_request_id', NEW.id, 'vendor_order_id', v_vo.id, 'customer_order_id', v_vo.customer_order_id,
                           'case_kind', NEW.kind, 'opened_by', NEW.opened_by, 'status', NEW.status),
        NULL, NULL, v_alert);
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'chat case event failed: %', SQLERRM;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_chat_case_event ON public.refund_requests;
CREATE TRIGGER trg_chat_case_event AFTER INSERT OR UPDATE OF status ON public.refund_requests
    FOR EACH ROW EXECUTE FUNCTION public._chat_case_event();

CREATE OR REPLACE FUNCTION public._chat_tracking_event() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
    IF NEW.is_active AND (TG_OP = 'INSERT' OR NOT COALESCE(OLD.is_active, false)) THEN
        PERFORM public._post_order_event(NEW.vendor_order_id, 'system',
            'The shop is sharing its live location for order #' || public._short(NEW.vendor_order_id),
            jsonb_build_object('event', 'tracking'), ARRAY['customer']);
    END IF;
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'chat tracking event failed: %', SQLERRM;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_chat_tracking_event ON public.delivery_tracking;
CREATE TRIGGER trg_chat_tracking_event AFTER INSERT OR UPDATE OF is_active ON public.delivery_tracking
    FOR EACH ROW EXECUTE FUNCTION public._chat_tracking_event();

-- ------------------------------------------------------------
-- 6. Push alerts for messages people send
--    (order/case lines already send their own notifications)
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public._push_chat_message() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions, pg_temp AS $$
DECLARE
    v_url    text;
    v_secret text;
BEGIN
    SELECT decrypted_secret INTO v_url FROM vault.decrypted_secrets WHERE name = 'push_function_url';
    SELECT decrypted_secret INTO v_secret FROM vault.decrypted_secrets WHERE name = 'push_webhook_secret';
    IF v_url IS NULL OR v_secret IS NULL THEN RETURN NEW; END IF;
    PERFORM net.http_post(
        url := v_url,
        body := jsonb_build_object('message_id', NEW.id),
        headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret),
        timeout_milliseconds := 10000
    );
    RETURN NEW;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'chat push enqueue failed: %', SQLERRM;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_push_chat_message ON public.messages;
CREATE TRIGGER trg_push_chat_message AFTER INSERT ON public.messages
    FOR EACH ROW WHEN (NEW.sender_id IS NOT NULL) EXECUTE FUNCTION public._push_chat_message();

-- ------------------------------------------------------------
-- 7. Photo storage (private; members only)
-- ------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('chat-media', 'chat-media', false, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE SET public = false, file_size_limit = 5242880,
    allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp'];

CREATE OR REPLACE FUNCTION public.chat_media_allowed(p_name text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_folder text := split_part(p_name, '/', 1);
BEGIN
    IF v_folder !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RETURN false; END IF;
    RETURN public.chat_role(v_folder::uuid) IS NOT NULL;
END;
$$;

DROP POLICY IF EXISTS chat_media_read ON storage.objects;
CREATE POLICY chat_media_read ON storage.objects FOR SELECT TO authenticated
    USING (bucket_id = 'chat-media' AND public.chat_media_allowed(name));
DROP POLICY IF EXISTS chat_media_insert ON storage.objects;
CREATE POLICY chat_media_insert ON storage.objects FOR INSERT TO authenticated
    WITH CHECK (bucket_id = 'chat-media' AND public.chat_media_allowed(name));

-- ------------------------------------------------------------
-- 8. Live updates and permissions
-- ------------------------------------------------------------
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
        IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'messages') THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'conversation_reads') THEN
            ALTER PUBLICATION supabase_realtime ADD TABLE public.conversation_reads;
        END IF;
    END IF;
END $$;

REVOKE ALL ON public.conversations, public.messages, public.conversation_reads FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.conversations, public.messages, public.conversation_reads FROM authenticated;
GRANT SELECT ON public.conversations, public.messages, public.conversation_reads TO authenticated;

DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY[
        'public._shop_conversation(uuid,uuid)',
        'public._post_message(uuid,uuid,text,text,text,jsonb,text,text,text[])',
        'public._post_order_event(uuid,text,text,jsonb,text[])',
        'public._chat_vendor_order_event()', 'public._chat_case_event()', 'public._chat_tracking_event()',
        'public._push_chat_message()'
    ] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    END LOOP;
    FOREACH f IN ARRAY ARRAY[
        'public.chat_role(uuid)', 'public.chat_media_allowed(text)',
        'public.start_shop_conversation(uuid)', 'public.order_conversation(uuid)', 'public.start_support_conversation()',
        'public.send_message(uuid,text,text,jsonb,text,text)', 'public.mark_conversation_read(uuid)',
        'public.my_conversations()', 'public.conversation_info(uuid)',
        'public.customer_request_help(uuid,text)', 'public.report_conversation(uuid,text)'
    ] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    END LOOP;
END $$;
