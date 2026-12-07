-- ============================================================
-- Fix: drop the old single-param get_best_sellers overload
-- PostgREST (PGRST203) cannot resolve the call when two
-- overloads exist with the same name. The 2-param version
-- (p_limit, p_days) is the canonical one; keep it and drop
-- the old 1-param alias.
-- ============================================================
drop function if exists public.get_best_sellers(integer);
