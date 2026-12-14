-- SECDEF lockdown, round 2 (2026-12-14, c390 follow-up).
--
-- The Supabase security advisor flagged SECURITY DEFINER functions that anyone
-- holding the public anon key could call, with no check on the caller.
-- secdef_hardening.sql (2026-05-06) had covered the originals, but:
--   * forfeit_game was later recreated with a 3rd arg (p_reason), and a new
--     signature gets Supabase's default grants back (PUBLIC/anon/authenticated);
--   * Yahdle's functions were written after that pass.
-- Lesson: every new or re-signatured SECDEF function needs its own REVOKE.
--
-- Prior definitions + ACLs: rae-side-quest/snapshots/secdef_lockdown_before_2026-12-14.sql
-- (local only, gitignored). Safe to re-run.

BEGIN;

-- ────────────────────────────────────────────────────────────────────────
-- 1. Internal-only helpers. Only ever called from other SECURITY DEFINER
--    functions (which run as the owner), so clients never need EXECUTE.
--      yahdle_finalize_game   <- yahdle_advance_turn / _claim_inactive_win / _forfeit_game
--      yahdle_advance_turn    <- yahdle_score_category / _take_zero / _claim_inactive_win / _forfeit_game
--      record_bot_game_result <- finish_game
--    sq_daily_reminder_candidates is called only by the sq-daily-reminder
--    edge function with the service role.
-- ────────────────────────────────────────────────────────────────────────
REVOKE EXECUTE ON FUNCTION public.yahdle_finalize_game(uuid, uuid[])  FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.yahdle_advance_turn(uuid)           FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.record_bot_game_result(uuid)        FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.sq_daily_reminder_candidates()      FROM PUBLIC, anon, authenticated;

ALTER FUNCTION public.yahdle_finalize_game(uuid, uuid[]) SET search_path = public, pg_temp;
ALTER FUNCTION public.yahdle_advance_turn(uuid)          SET search_path = public, pg_temp;

-- ────────────────────────────────────────────────────────────────────────
-- 2. Yahdle admin lists: master admins only (empty for everyone else),
--    signed-in only. Same shape and columns as before.
-- ────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.yahdle_admin_list_open_games()
RETURNS TABLE(id uuid, status text, created_at timestamp with time zone, player_names text[])
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  select
    g.id,
    g.status,
    g.created_at,
    coalesce(
      array_agg(p.username order by gp.player_index)
        filter (where p.username is not null),
      array[]::text[]
    ) as player_names
  from public.yahdle_games g
  left join public.yahdle_players gp on gp.game_id = g.id
  left join public.profiles        p  on p.id = gp.user_id
  where public.is_master_admin()
    and g.status in ('waiting', 'active')
  group by g.id
  order by g.created_at desc
$function$;

CREATE OR REPLACE FUNCTION public.yahdle_admin_list_closed_games(p_limit integer DEFAULT 50)
RETURNS TABLE(id uuid, finished_at timestamp with time zone, close_reason text, closed_by_name text, player_names text[])
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  select
    g.id,
    g.finished_at,
    g.close_reason,
    cb.username as closed_by_name,
    coalesce(
      array_agg(p.username order by gp.player_index)
        filter (where p.username is not null),
      array[]::text[]
    ) as player_names
  from public.yahdle_games g
  left join public.yahdle_players gp on gp.game_id = g.id
  left join public.profiles        p  on p.id = gp.user_id
  left join public.profiles        cb on cb.id = g.closed_by
  where public.is_master_admin()
    and g.closed_by_admin = true
  group by g.id, g.finished_at, g.close_reason, cb.username
  order by g.finished_at desc
  limit p_limit
$function$;

REVOKE EXECUTE ON FUNCTION public.yahdle_admin_list_open_games()          FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.yahdle_admin_list_closed_games(integer) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.yahdle_admin_list_open_games()          TO authenticated;
GRANT  EXECUTE ON FUNCTION public.yahdle_admin_list_closed_games(integer) TO authenticated;

-- ────────────────────────────────────────────────────────────────────────
-- 3. Wordy forfeit. The client used to call forfeit_game(game, user) with
--    any user id. wordy_forfeit_game forfeits the CALLER's own seat in an
--    active game they're playing in; forfeit_game itself becomes internal
--    (claim_inactive_win, which runs as owner, still calls it).
-- ────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.wordy_forfeit_game(p_game_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not signed in' USING ERRCODE = '42501';
  END IF;

  PERFORM 1
    FROM public.games g
    JOIN public.game_players gp ON gp.game_id = g.id
   WHERE g.id = p_game_id
     AND gp.user_id = auth.uid()
     AND g.status = 'active'
     FOR UPDATE OF g;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Not an active game you are playing in' USING ERRCODE = '42501';
  END IF;

  PERFORM public.forfeit_game(p_game_id, auth.uid(), 'forfeit');
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.wordy_forfeit_game(uuid) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.wordy_forfeit_game(uuid) TO authenticated;

ALTER FUNCTION public.forfeit_game(uuid, uuid, text) SET search_path = public, pg_temp;

-- Applied AFTER the Wordy client switched to wordy_forfeit_game was live
-- (a cached old bundle would otherwise fail to forfeit).
REVOKE EXECUTE ON FUNCTION public.forfeit_game(uuid, uuid, text) FROM PUBLIC, anon, authenticated;

COMMIT;
