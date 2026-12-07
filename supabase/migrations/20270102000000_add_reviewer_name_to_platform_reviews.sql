-- Add reviewer_name column
ALTER TABLE public.platform_reviews
  ADD COLUMN IF NOT EXISTS reviewer_name text;

-- Backfill existing rows from profiles
UPDATE public.platform_reviews pr
SET reviewer_name = p.display_name
FROM public.profiles p
WHERE pr.reviewer_id = p.id
  AND pr.reviewer_name IS NULL;

-- Deduplicate seeded reviews: keep only the earliest row per (reviewer_id, rating, comment)
DELETE FROM public.platform_reviews
WHERE id NOT IN (
  SELECT DISTINCT ON (reviewer_id, rating, comment) id
  FROM public.platform_reviews
  ORDER BY reviewer_id, rating, comment, created_at ASC
);
