# Aionas plugins for Claude Code

The Claude Code marketplace `aionas`. It has one plugin, `aionas-savings`.

## aionas-savings

This plugin applies your organization's Aionas savings policy on this computer. It is the client half of the savings methods (wave 24):

- the handoff document,
- effort capped at high, with the `/aionas-xhigh` window that allows xhigh or max for sessions opened in the next 10 minutes,
- Sonnet for sub-agents that pick no model (`subagent_sonnet`), set inside the running session only; turned off (the band's chip, `/aionas-bypass`, or the organization), sub-agents are back on the person's own setting (a bypass from the next sub-agent, the organization from the next session), and `settings.json` is never written (0.3.1, AIO‑884),
- "write the minimum": one paragraph added at session start, exactly as the lab tested it (0.3.0, AIO‑889).

It also reports which Claude plan this computer is signed in to (the plan id, and the Claude account id, organization id and organization name; see Privacy below for every field), so a fix to plan detection reaches installed computers through the plugin's auto-update (0.3.0, AIO‑888).

The one install (`aionas-install.sh` / `.ps1`) registers this marketplace with auto-update, enables the plugin, and writes the settings a plugin cannot carry.

The plugin may change a few things on the computer itself, each from a closed list: it may correct Claude Code settings from a fixed list (never routing, keys or the update source), remove leftovers of older Aionas versions by exact file name, report Cursor usage through the plugin instead of the old hook wrapper (removing the wrapper), and update through a click on the update button instead of silently. This follows the policy the computer's own gateway sends; with no policy from the gateway, none of it happens (0.8.0).

What the plugin reads, sends and may change, per version, is described in plain English in [TRANSPARENCY.md](TRANSPARENCY.md).

Without the one install the plugin does nothing: no method acts and the band stays hidden until the computer is enrolled (0.4.1).

**Install by hand** (the same two steps the one install does, in a Claude Code session):

```
/plugin marketplace add Aionas-AI/aionas-claude-plugins
/plugin install aionas-savings@aionas
```

The plugin takes effect from the next session. Releases are git tags (`aionas-savings-vX.Y.Z`); with auto-update on, Claude Code follows the marketplace.

**Privacy.** Apart from one text sent at most every 4 hours described next, only numbers and names leave the computer. The plugin runs Claude Code's own `/usage` command (a local command, no model call) at most once every 4 hours, on a session start on an enrolled computer signed in with a Claude subscription, when the status-line tap has no figure from the last 4 hours (this includes terminal users without the tap), and then sends the full text of its result to the organization's own gateway, by the owner's ruling; the gateway reads the weekly figure out of it, and the plugin does not parse it for the gateway. From 0.7.0 the plugin keeps one thing of that text on the computer: the Fable weekly percentage and its reset time, for the window guard; this is not sent anywhere. That text includes Claude Code's own "What's contributing" section: local folder names, skill, sub-agent, MCP and plugin names, and request counts. It is at most 32 KiB (a larger result is not sent), and it is sent only to the gateway the computer is enrolled with, never anywhere else. Prompts, model replies, tool output and command arguments never leave. The child `claude -p "/usage"` is Claude Code's own call to Anthropic, made with the member's own login: Aionas never reads the login token, and `security/egress-manifest.txt` cannot list that call because the plugin does not make it. The probe starts only when the Claude login file has an account id (a member on an API key or routed through the gateway has none, and nothing is started). The hourly counters send a method, a counter name and a count (including, from 0.6.1, how many times the band's /compact button was pressed that day: a number, not a size). From 0.6.1 the plugin also tells the gateway, at the end of each turn, which savings method acted on that turn (`POST /enroll/v1/savings/requests`): the session id, the turn's prompt id, the method name, a time, the plugin version and, for handoff, a token count. No prompt text, file path, command or tool output, and no cost: the gateway prices the record. Claude Desktop gives the hooks no prompt id, so from 0.7.0 the plugin reads it from the session's own transcript on the computer: that one id field only, never the prompt, the reply or tool output. From 0.7.0 a computer that runs Cursor tells the gateway so: each counter row and each per-turn record then carries one more field, `client` with the value `cursor` (Claude Code rows carry none), and only when the gateway's policy lists the capability for it; counters of the 5-hour and weekly window guard (`window_reset`, `window_reached` under `limit_guard`) are counts, nothing else. The policy sync only downloads. From 0.8.0, and only to the gateway the computer is enrolled with, and only when its policy lists the matching capability, the plugin also sends: a health report once a day and when something changes (`POST /enroll/v1/health`: the plugin version, Claude Code's version, and for each piece it keeps (collector, tap, scanner, helpers, settings, last sends, the four rollout behaviors) a state word, a version, a time and a short code; names, versions and times only, never a path, a name or content); a note to support when the person writes one (`POST /enroll/v1/support/issues`: the note, up to 1000 characters, plus the plugin and Claude Code versions, the surface, the plan route, each method's state, the band state, the chat size, the saving, the policy sync time, the pending update and the time sent; no hardware field, no chat content); one request for the person's recommendations (`GET /enroll/v1/savings/insights`: the language and the time-zone offset); the 5-hour and weekly usage windows read from Claude Code (`POST /cc-quota/v1/samples` with source `mod`: the window kind, the whole percent, the reset time, the account id and organization id, and the organization name); each session start and compact (`POST /enroll/v1/sessions/events`: session id, event, start source or compact trigger, time, plugin version), and from 0.9.0, only to a gateway that lists `session_events_v2`, on the same route: a session ending (its reason word), a session opened from the handoff doc (the earlier session's id) and a sub-agent starting (built-in or custom, whether a model was passed and which; never its name or task); the list of AI tools on the computer when it changes (`POST /enroll/v1/inventory`: tool id, present, billing mode, source, as the one install sends it); Cursor turn counts (`POST /otel/cursor/hooks`: event, session, conversation and generation ids, model, token counts, status, Cursor version; no prompt, reply, e-mail or path); and, on a method override, the bare name of the repository it was turned off in. The history scanner, when it runs from the plugin after the first session, sends what it has always sent to `POST /enroll/v1/savings/retro`. The plugin may also change a few things on the computer, each from a closed list: correct Claude Code settings from a fixed list, remove leftovers of older Aionas versions by exact file name, remove the old Cursor hook wrapper once the plugin reports Cursor itself, and turn the silent auto-update off in favor of the update button. The plain-English description of everything the plugin reads, sends and may change, and of each version, is in [TRANSPARENCY.md](TRANSPARENCY.md).

Two samples go to `POST /cc-quota/v1/samples` on the organization's own gateway (AIO‑1072, field by field):

- **Plan report** (once a day, or at once when the plan or organization changes): `tool` (`claude_code`), `source` (`plan_usage`), `observed_at`, `plan.vendor_plan_id`, and from Claude's login file, when present: `account_uuid`, `organization_uuid` and `organization_name` (the Claude organization's id and name; control and bidi characters dropped, at most 128 characters).
- **Usage probe** (at most every 4 hours): `tool`, `source` (`usage_cmd`), `observed_at`, the same `account_uuid`, `organization_uuid` and `organization_name`, `claude_version` (only when the install folder names it), `windows` (`weekly_all`, 10080 minutes), and `usage_raw`: the **full text** of Claude Code's own `/usage` result, at most 32 KiB. That text includes Claude Code's "What's contributing" section: local folder names, skill, sub-agent, MCP and plugin names, and request counts.

### Layout

```
.claude-plugin/marketplace.json          the marketplace (name: aionas)
plugins/aionas-savings/
  .claude-plugin/plugin.json             name, version
  hooks/hooks.json                       every hook entry; each runs one script below
  hooks/*.sh                             one script per entry (owner issue in its header)
  lib/                                   shared helpers (source lib/aionas.sh)
tests/                                   make test
```

### Hook entries

| Event | Script | Runs | Owner |
|---|---|---|---|
| SessionStart | `policy-sync.sh` | async | AIO‑855 |
| SessionStart | `daily-scan.sh` | async | AIO‑854 |
| SessionStart | `plan-report.sh` | async | AIO‑888 |
| SessionStart | `script-refresh.sh` | async | AIO‑904 |
| SessionStart | `usage-probe.sh` | async, 45 s | AIO‑892 |
| SessionStart | `effort-window.sh` | async | AIO‑859 |
| SessionStart | `unused-services.sh` | async | AIO‑861 |
| SessionStart | `unused-services-notice.sh` | 5 s, not async | AIO‑861 |
| SessionStart | `write-minimum.sh` | 5 s, not async | AIO‑889 |
| UserPromptSubmit | `handoff-cancel.sh` | 5 s | AIO‑858 |
| UserPromptSubmit | `request-prompt.sh` | 5 s | AIO‑1073 (the prompt id per-request records are tied to) |
| SessionStart, PreCompact | `session-event.sh` | async | AIO‑1147 (session events) |
| SessionEnd, UserPromptSubmit, PreToolUse (`Agent\|Task`) | `session-event.sh` | async | wave 34.2 (W342-21): only to a gateway that lists `session_events_v2` |
| Stop | `handoff-arm.sh` | asyncRewake | AIO‑858 |
| Stop | `counters-flush.sh` | async | AIO‑855 |

Every command has the form `bash "${CLAUDE_PLUGIN_ROOT}/hooks/<name>.sh"`. Claude Code runs it with bash on macOS and Linux, and with Git Bash on Windows. A script must exit 0 and print nothing unless it has something to tell Claude Code. SessionStart scripts never block the session: every one is async, except `unused-services-notice.sh`. It only reads a local file (no network), and prints the one-line "Aionas turned off services with no calls in N days: …" notice once, the session after the daily run turned something off. Without it the notice would never show, because an async hook's output is not shown.

Shell scripts must keep LF line endings, or bash fails on a Windows clone with `core.autocrlf`. `.gitattributes` forces LF on `*.sh`, `*.awk`, `*.lib` and the other files a hook reads (only `*.cmd` is CRLF).

### The shared library (`lib/`)

Source it from a hook with `. "$(dirname "$0")/../lib/aionas.sh"`. It is POSIX sh: bash 3.2 on macOS, dash, and Git Bash. It needs only awk, grep, tr, date, mkdir, mv, rm and curl. There is no jq and no Python.

| File | What it gives |
|---|---|
| `platform.sh` | `aionas_os`, `aionas_now`, `aionas_day_utc`, `aionas_savings_dir`, `aionas_write_atomic`, `aionas_lock_try` / `aionas_lock_release` |
| `json.sh`, `json.awk` | `aionas_json_flatten` (JSON → `path<TAB>type<TAB>value` lines), `aionas_json_get`, `aionas_json_escape`, `aionas_json_unescape` |
| `catalog.sh` | the closed lists: method ids, required methods (`cache_guard`), and counters (`fired`, `skipped`, `bypass`) |
| `enroll.sh` | the enrollment alias and gateway from `~/.aionas/agent`. The alias goes only into a private header file, never onto a command line. |
| `http.sh` | `aionas_http`: one try, with a 3 s connect timeout and 5 s in total |
| `policy.sh` | `aionas_policy_sync`, `aionas_policy_pin <session>`, `aionas_policy_state` / `_active` / `_bypassed` / `_param` / `_self_override_allowed` / `_self_release_allowed`, `aionas_override_local_add` |
| `claude-account.sh` | `_pr_uuid`, `_pr_clean_name`: the account id and cleaned organization name from Claude's login file (plan report and usage probe) |
| `usage-probe.sh` | the usage probe: find the `claude` binary, run `/usage` at most once every 4 hours, send the whole result text as one `usage_cmd` sample (`usage_raw`); the gateway parses it (sourced by `hooks/usage-probe.sh` only) |
| `counters.sh` | `aionas_counter_inc <method> <counter> [n]`, `aionas_counters_flush [--force]` (at most hourly) |

**State.** The plugin keeps its state in `~/.aionas/agent/savings/`:

- `policy.cache`: the last good policy.
- `sessions/<id>.cache`: each session's pin. A policy change applies from the next session.
- `local-overrides.tsv`: overrides made on this computer.
- `counters/`: the counters queue.

**Rules the library holds:**

- With no cache, every method is on, and self-override and self-release are allowed.
- A failed sync keeps the last good cache.
- A required method is always on and can never be bypassed.

### Tests

```
make test       # unit tests; temporary HOME only, no network (a fake curl)
make validate   # Claude Code 2.1.299's own checks in a temporary config dir:
                # plugin validate (marketplace and plugin) and plugin test (the mod)
```

A lane adds its tests as `tests/**/<name>.test.sh`, using `tests/lib/harness.sh`. Each test runs in a fresh temporary HOME. Temporary folders are made with `mktemp` and are never deleted recursively.

### Versions

The version is in `plugin.json` and the marketplace entry (the tests check that they agree). Releases are git tags named `aionas-savings-vX.Y.Z`. Every release has an entry in [plugins/aionas-savings/CHANGELOG.md](plugins/aionas-savings/CHANGELOG.md), written in the same change as the version bump.
