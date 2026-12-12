-- ============================================================
-- Live in-app notifications
-- The app subscribes to its own rows (user_id = auth.uid(), enforced by
-- the existing RLS select policy) so the bell badge updates the moment a
-- notification is created or read on another device.
-- ============================================================

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
       AND NOT EXISTS (
           SELECT 1 FROM pg_publication_tables
           WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'notifications'
       ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
    END IF;
END $$;

-- Fast unread lookups for the badge.
CREATE INDEX IF NOT EXISTS idx_notifications_user_unread
    ON public.notifications (user_id, created_at DESC)
    WHERE is_read = false AND dismissed_at IS NULL;
