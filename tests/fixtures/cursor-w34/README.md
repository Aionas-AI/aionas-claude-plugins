# Cursor fixtures for the plugin's own Cursor reporting (AIO-1144, wave 34)

Built from the wave-33 recordings in `../cursor/` (Cursor 3.23.23, 2026-11-19);
no new Cursor capture was possible when this lane was built (no live Cursor,
W34-14). Ids are fixed placeholders, the e-mail is `member@example.test`, paths
and texts are invented, nothing here is a real person's.

- `stop.json`: the recorded stop payload (with `generation_id`).
- `stop-no-generation.json`: the same without `generation_id` (an older Cursor).
- `stop-with-content.json`: a stop payload carrying every field that must never
  leave the computer (prompt, reply, e-mail, folder and transcript paths, a tool
  name and command, an unknown future field); `model_params` as an object.
- `stop-hostile.json`: values that are not plain tokens or numbers; they are left out.
- `stop-no-model.json`: no model, so nothing is reported.
- `hooks-*.json`: `~/.cursor/hooks.json` as the one install writes it
  (`scripts/aionas-install.sh`, `cursor-hooks` op: `version`, `hooks.stop[]`
  with `{"command": "/bin/sh '<agent dir>/cursor-hook.sh'"}`), alone, among the
  member's own hooks, compact with no final newline, for Windows, and in shapes
  that must be left alone. `__AGENT__` stands for the agent folder; the tests
  replace it.

Live check still to do (AIO-1144): a real Cursor turn, hooks fire for the stop
event of every turn kind, `generation_id` is present, one row while the old
wrapper still exists.
