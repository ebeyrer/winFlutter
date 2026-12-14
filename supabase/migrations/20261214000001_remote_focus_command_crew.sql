-- Migration: crew for a focus session that the Mac starts on the iPhone.
--
-- The Mac sends the crew in the start command. The iPhone starts the crew
-- session with it, as if the user picked the crew on the iPhone.
--
-- crew is null: the iPhone uses its last crew (older Mac builds).
-- crew is {"member_ids": []}: a solo session.
-- Otherwise:
--   {
--     "member_ids": ["<uuid>", ...],
--     "hide_task_name": false,
--     "stake": {"amount_cents": 1000, "charity": "...", "referee_id": "<uuid>"}
--   }
-- The server checks the crew again in start_crew_session (friends only,
-- stake limits), so this column needs only a shape check.

alter table public.remote_focus_commands
  add column if not exists crew jsonb;

alter table public.remote_focus_commands
  drop constraint if exists remote_focus_commands_crew_shape;
alter table public.remote_focus_commands
  add constraint remote_focus_commands_crew_shape
  check (
    crew is null
    or (
      jsonb_typeof(crew) = 'object'
      and jsonb_typeof(crew -> 'member_ids') = 'array'
      and jsonb_array_length(crew -> 'member_ids') <= 20
      and (command = 'start')
    )
  );
