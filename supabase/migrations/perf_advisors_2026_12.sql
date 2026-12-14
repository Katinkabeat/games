-- Performance advisor cleanup (2026-12-14, c391 follow-up).
--
-- 1. auth_rls_initplan: wrap auth.uid()/auth.role() in (select ...) so Postgres
--    evaluates them once per query instead of once per row. ALTER POLICY keeps
--    each policy's command and roles; only the expressions change, same logic.
-- 2. multiple_permissive_policies:
--    * sn_app_settings "write for admins" (FOR ALL) duplicated the separate
--      insert/update/delete-for-admins policies + "read for all". Dropped.
--    * yahdle_games "read open" + "read participant" merged into one SELECT
--      policy with the same OR'd condition.
-- 3. function_search_path_mutable: pin search_path on every public function
--    that lacked one, to `public, extensions, pg_temp` (the path these already
--    resolved with via PostgREST/postgres defaults, plus pg_temp last).
--
-- Prior policies + function list: rae-side-quest/snapshots/perf_advisors_before_2026-12-14.sql
-- (local, gitignored). Safe to re-run except the DROP/CREATE in step 2, which
-- uses IF EXISTS.

BEGIN;

-- ── 1. RLS initplan ─────────────────────────────────────────────────────
ALTER POLICY oublex_daily_runs_insert_own ON public.oublex_daily_runs
  WITH CHECK ((select auth.uid()) = user_id);
ALTER POLICY oublex_daily_runs_select_own ON public.oublex_daily_runs
  USING ((select auth.uid()) = user_id);
ALTER POLICY oublex_daily_runs_update_own ON public.oublex_daily_runs
  USING ((select auth.uid()) = user_id)
  WITH CHECK ((select auth.uid()) = user_id);

ALTER POLICY "sn_daily_feeds delete own" ON public.sn_daily_feeds
  USING ((select auth.uid()) = user_id);
ALTER POLICY "sn_daily_puzzles read all" ON public.sn_daily_puzzles
  USING ((select auth.role()) = 'authenticated');
ALTER POLICY sq_referral_invites_select_own ON public.sq_referral_invites
  USING ((select auth.uid()) = inviter_id);

ALTER POLICY "yahdle_games insert as creator" ON public.yahdle_games
  WITH CHECK ((select auth.uid()) = created_by);
ALTER POLICY "yahdle_matchups read own" ON public.yahdle_matchups
  USING ((select auth.uid()) = player_id);
ALTER POLICY "yahdle_players read participant" ON public.yahdle_players
  USING (public.yahdle_is_participant(game_id, (select auth.uid())));
ALTER POLICY "yahdle_solo_results read own" ON public.yahdle_solo_results
  USING ((select auth.uid()) = user_id);
ALTER POLICY "yahdle_turn_state read own" ON public.yahdle_turn_state
  USING ((select auth.uid()) = user_id);

-- ── 2. Duplicate permissive policies ────────────────────────────────────
DROP POLICY IF EXISTS "sn_app_settings write for admins" ON public.sn_app_settings;

DROP POLICY IF EXISTS "yahdle_games read open" ON public.yahdle_games;
DROP POLICY IF EXISTS "yahdle_games read participant" ON public.yahdle_games;
DROP POLICY IF EXISTS "yahdle_games read" ON public.yahdle_games;
CREATE POLICY "yahdle_games read" ON public.yahdle_games
  FOR SELECT
  USING (
    status = 'waiting'
    OR (select auth.uid()) = created_by
    OR (select auth.uid()) = invited_user_id
    OR (select auth.uid()) = ANY (COALESCE(invited_user_ids, '{}'::uuid[]))
    OR public.yahdle_is_participant(id, (select auth.uid()))
  );

-- ── 3. Pin search_path ──────────────────────────────────────────────────
ALTER FUNCTION finish_game(uuid,jsonb) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION get_leaderboard() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION get_sq_stats() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION notify_bot_move() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION notify_game_finished() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION oublex_played_daily(uuid,date) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION rg_claim_inactive_win(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION rg_expire_stale_games() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION rg_give_up(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION rg_notify_game_finished() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION rg_set_game_expiry() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION rg_submit_rung(uuid,text,integer[]) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION rungles_played_daily(uuid,date) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION sn_notify_match_ended() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION sn_set_match_expiry() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION snibble_played_daily(uuid,date) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION sq_invite_check_array_trigger() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION sq_invite_check_trigger() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION sq_notification_default(text) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION wordy_auto_start_or_cancel_stale() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION wordy_set_game_expiry() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_accept_invite(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_accept_rematch(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_admin_close_game(uuid,text) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_assert_my_turn(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_cancel_invite(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_claim_inactive_win(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_clear_builder(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_create_game(uuid[],integer) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_decline_invite(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_decline_rematch(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_dice_faces() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_die_count() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_expire_stale_invites() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_forfeit_game(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_is_spellable(text,text[]) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_join_game(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_join_open_game(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_letter_value(text) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_list_open_games() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_mark_nudged(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_notify_game_finished() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_notify_game_invited() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_notify_opponent_joined() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_notify_turn_change() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_nudge(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_park_die(uuid,integer) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_played_daily(uuid,date) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_rematch(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_request_rematch(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_roll_dice(uuid) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_roll_one_die(integer) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_rolls_per_turn() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_score_category(uuid,text,text) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_set_game_expiry() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_swap_letters(uuid,integer,integer) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_take_zero(uuid,text) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_total_turns() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_touch_game_activity() SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_unpark_die(uuid,integer) SET search_path = public, extensions, pg_temp;
ALTER FUNCTION yahdle_word_score(text) SET search_path = public, extensions, pg_temp;

COMMIT;
