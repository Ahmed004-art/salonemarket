-- ============================================================
-- Migration 020: Public profile cards (name + picture) & avatar listing fix
-- ============================================================
-- 1. public_profiles view
--    Every signed-in user can see any user's NAME and PROFILE PICTURE
--    (reviews, seller orders, support, admin lists). Phone, email, role and
--    addresses stay private in public.profiles — exposing phones to everyone
--    would invite spam and fraud on a payments app.
--
--    The view runs with the owner's rights (security_invoker = false) so it
--    can read past profiles' own-row RLS while exposing only these columns.
--
-- 2. avatars bucket
--    The bucket is public: pictures load by their public URL without any
--    policy. The old "avatars_public_read" SELECT policy additionally let
--    anyone LIST every user's folder (i.e. enumerate user IDs). Replace it so
--    users can only list/read their own folder through the API (needed for
--    upsert uploads); admins keep full access. Public URLs keep working.
-- ============================================================

CREATE OR REPLACE VIEW public.public_profiles
WITH (security_invoker = false)
AS
SELECT
    p.id,
    p.full_name,
    p.avatar_url
FROM public.profiles p;

REVOKE ALL ON public.public_profiles FROM PUBLIC, anon;
GRANT SELECT ON public.public_profiles TO authenticated;

COMMENT ON VIEW public.public_profiles IS
    'Public profile card: name and picture only. Phone/email/role remain private.';

-- ── Avatars: stop bucket-wide listing ─────────────────────────────────────
DROP POLICY IF EXISTS "avatars_public_read" ON storage.objects;
DROP POLICY IF EXISTS "avatars_owner_read" ON storage.objects;

CREATE POLICY "avatars_owner_read"
ON storage.objects FOR SELECT
TO authenticated
USING (
    bucket_id = 'avatars'
    AND (
        (storage.foldername(name))[1] = auth.uid()::text
        OR public.is_admin()
    )
);
