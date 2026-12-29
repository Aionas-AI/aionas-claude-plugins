# What the Aionas plugin does on your computer

This page describes the `aionas-savings` plugin in this repository, version 0.9.0, in plain English. It is built from two lists that the code is held to: [`security/egress-manifest.txt`](security/egress-manifest.txt) (every file, hook and network call; CI fails when the code and the list disagree) and the gateway's transparency manifest (what the Aionas gateway puts on a computer and stores). If this page and the code ever differ, the code and those lists are the truth, and the page is a bug: please report it (see [SECURITY.md](SECURITY.md)).

Metadata only. The plugin sends names, numbers, versions and times. It never sends your prompts, Claude's replies, tool output, file contents, commands or their arguments, keys or tokens. Two places where names of folders and tools do leave are listed under "What it never sends".

## What is installed

- The plugin itself, from the public marketplace `aionas` (this repository). Claude Code installs it into its own plugin folder. It is a set of small shell scripts, a few files for Claude Code's side panel and status band, and two lists (`security/settings-allowlist.txt`, `security/script-allowlist.txt`).
- Its own working folder, `~/.aionas/agent/savings/`, with state files only (policy copy, counters waiting to be sent, health lines, caches).
- The plugin works only on a computer that the one install ("Connect this computer") enrolled with your organization's Aionas gateway. Without that enrollment it does nothing and sends nothing.
- It talks to one place: the gateway the computer is enrolled with (an `https` address; `http` only for a gateway on the same computer). It follows no redirect and takes no address from any answer.

## What it reads on the computer

- Its own enrollment file and credential in `~/.aionas/agent/` (the credential goes in the header of each call to your gateway).
- Claude Code's settings file (`~/.claude/settings.json`), to see whether a closed list of settings is as Aionas set them, and the plugin's own update entry. Only key names are recorded.
- Claude Code's own plugin records, to know which plugin version is running, installed and newest.
- Claude's login file, for the account id, organization id and organization name (never the login token).
- From Claude Code itself, through the panel: your 5-hour and weekly usage windows (percent and reset time), the size of the current chat, and tokens used today. Every few hours, on a computer signed in with a Claude plan, the result of Claude Code's own `/usage` command.
- In a git folder: the branch, the newest commit and the repository's bare name (never the remote address).
- Which AI tools are installed (names of apps and extensions, as the install detects them).
- Claude Desktop's session transcript, for one thing only: the prompt's id field (never its text).
- Cursor's hook file, only to find and remove the install's own entry (see "What it may change on the computer").

## What it sends, and to where

All of this goes only to your organization's gateway, and each call below is made only when the gateway's policy says it understands it (an older gateway is never sent a call it does not know).

| What | When | What is in it |
|---|---|---|
| Health report | at most once a day, and when something changes | The plugin and Claude Code versions; for each piece the plugin keeps (collector, tap, scanner, helper scripts, settings, last sends, the four behaviors below, the update button) a state word, a version, a time and a short code; the names of settings keys or items it would change. Names, versions, states and times only. |
| A note to support | only when you press "Send a note to support" in the panel | The note you typed (up to 1000 characters), the plugin and Claude Code versions, the surface (terminal, desktop, ...), which methods are on, the chat size, the saving, the last sync time. No hardware, no computer name, no chat content. Your gateway files it as a support issue, together with who you are in Aionas (name, user id, role), your organization and the computer id. |
| Recommendations request | when you open the panel, at most once an hour | Your language and your time-zone offset, and the ids of recommendations you hid. The answer is up to three fixed-text recommendations built from numbers already reported. No model writes them. |
| Usage windows | when a figure changes; the 5-hour one when it crosses 50, 80, 90 or 100 %, when the window resets, and (from 0.9.0) again 10 minutes after it was last sent | The 5-hour or weekly window: its kind, percent used, reset time, and your Claude account and organization ids. This lets the Seats screen show a weekly figure even when you only use Claude Desktop. |
| Session events | at each session start and before each compact | The session id, the event, how the session started (new, resume, clear, ...) or the compact trigger (manual, auto), the time, the plugin version. Never the instructions you may type with a compact. |
| Session end, handoff and sub-agent events (0.9.0) | when a session ends; at the first message of a session opened from the handoff doc; each time Claude starts a sub-agent | The session id, the event, the time, the plugin version, and: for an end, Claude Code's reason word (clear, resume, logout, ...); for a handoff, the earlier session's id; for a sub-agent, built-in or custom, whether a model was passed and which. Never your prompt, the sub-agent's task or a custom sub-agent's name. Sent only to a gateway that lists `session_events_v2`. |
| Tool list | when the list of AI tools on this computer changes (at most once a day) | For each tool: its id, whether it is present, how it is paid for, where that was learned. |
| Overrides | when a method is turned off for a while | The method, how long, the reason you gave, and (new in 0.8.0) the bare name of the repository it was turned off in. |
| Counters, per-turn method records, git events, Cursor turn counts | as in earlier versions | Counts, method names, session and prompt ids, branch names, commit shorts, PR numbers, repository bare names, model names, token counts. See the version list below. |
| History scan | once after your first session, then at most once a day | Totals of tokens and cost per day, with names of models, tools, skills, sub-agents, MCP servers, the repository and its folder path, and the first word of a command. |
| Usage check | at most every 4 hours, only on a Claude plan | The full text of Claude Code's own `/usage` result (up to 32 KiB), described below. |

## What it never sends

Your prompts, Claude's replies, tool output, file contents, commands and their arguments, the chat's text, keys, tokens, e-mail addresses, your hardware, your computer's name. Two honest exceptions where names leave:

- The `/usage` text includes Claude Code's own "What's contributing" section: local folder names, skill, sub-agent, MCP and plugin names, and request counts.
- The history scan's totals carry the repository's name and folder path and the first word of a command.

Two things happen outside the plugin, and are named here so the list is complete:

- Checking for and applying updates runs the Claude Code program itself, which fetches this public repository from github.com. GitHub sees your computer's address. The plugin sends no credential in that fetch.
- "Ask about your usage" in the panel sends one question to a model through your own Claude connection (it counts in your own usage). What goes is the numbers and names the panel shows plus your question, never your chat, a file or a path. Aionas does not receive it from the plugin.

## What it may change on the computer

Almost everything above only reads. The plugin may change four things on your computer. They change what the plugin does, not how Claude behaves:

| Behavior | What it does |
|---|---|
| Settings fix | May correct a closed list of Claude Code settings to the values Aionas set: usage telemetry on and pointed at your own gateway, the header helper, the status-line tap, tool search while your organization's tool-search method is on, and the effort default where you set none. The list is the file `security/settings-allowlist.txt` in this repository; the gateway cannot send a key, an address or a command, only choose among the values a rule allows. |
| Leftover cleanup | May remove, by exact file name, what an earlier Aionas install left behind, from a closed list: the old quota poller's launch agents and files, the skills-folder copy placed when GitHub was unreachable, the effort and sub-agent values an old install pinned (your earlier value is put back), and old `.prev` script copies. One named file or one empty folder at a time; never a recursive delete. |
| Cursor reporting | The plugin reports Cursor's turns itself. Once it does, it may remove the install's own hook entry from Cursor's hook file and the install's two old wrapper scripts. Your other hooks stay. |
| Update by click | The plugin may set its silent auto-update to off, so you update with the plugin's Update button. This is done only after the button's own self-check passed on this computer. |

What holds for all four:

- **They follow the policy your own gateway sends.** If the computer has no recent policy answer from its gateway (none, or the last good one is more than 48 hours old), the plugin changes nothing.
- **Never routing, keys or the update source.** The plugin never touches `ANTHROPIC_BASE_URL`, `apiKeyHelper`, API keys or tokens, marketplaces' source or reference, other plugins, permissions, hooks or models. This is refused in code, whatever a policy says. The only update-related value it may set is the marketplace's `autoUpdate`.
- **Safe writes.** Every edit goes through one guarded editor: written only if the file is unchanged since it was read, a copy of the file kept first in `~/.aionas/agent/savings/backup/` (three newest per file), every other byte kept, and a log of key names only.
- **Nothing is undone automatically.** The backup copy is the way back.
- Changes apply from your next Claude Code session.

Separately, an older, savings-method behavior: the "unused services" method turns off, in your own Claude Code settings, MCP servers, connectors and skills with no calls in 30 days; `/mcp` turns one back on.

## How to check

- Read `security/egress-manifest.txt`: every file, hook and call. CI (`make test`) fails when the code does something that is not listed.
- Read `security/settings-allowlist.txt`: the only settings the plugin may write.
- Read `security/script-allowlist.txt`: the fingerprints (sha256) of the helper scripts and scanner the plugin may refresh. A script is installed only when its fingerprint is on this list, shipped inside the plugin.
- Fingerprint a script your gateway serves: `curl -fsSL <your Aionas address>/api/aionas/onboarding/scripts/<name> | shasum -a 256`. Scripts that carry a release name in one line have a fingerprint that depends on the release; the gateway's `scripts/aionas/transparency-hashes.sh` prints the expected value for a named release.
- Release tags (`aionas-savings-vX.Y.Z`) cannot be moved or deleted, and changes reach `main` only through a reviewed pull request.
- In the panel, "Send a note to support" shows the system data that goes with your note, next to it.

## How to remove it

- In Claude Code: `/plugin uninstall aionas-savings@aionas`, then `/plugin marketplace remove aionas`. Taking the plugin out of the catalog also removes it from every computer that has it.
- To disconnect the computer completely, open `~/.aionas/Disconnect Aionas.command` (macOS), run `~/.aionas/disconnect-aionas.sh` (Linux) or open `~/.aionas/Disconnect-Aionas.cmd` (Windows). It puts back what the install changed.
- The plugin's own working folder, `~/.aionas/agent/savings/`, can be deleted by hand; it holds state only.

## What each version reads and does

Newest first. "Not recorded" means the release notes do not say and this page will not guess. Dates are release dates from the changelog.

### 0.9.0 (2026-12-29)

- **Reads:** of a prompt, only whether it is the handoff doc's own starting prompt and the earlier session's id in it; when a sub-agent starts, only its type and the model passed.
- **Sends** (the last three only to a gateway that lists `session_events_v2`): the 5-hour usage window more often, the same record as before; session end, handoff and sub-agent start events.
- **May change:** nothing new. The operating system's collection schedule on existing computers is not changed. The refresh list gains the gateway's new plan collector and status-line taps.

### 0.8.0 (2026-12-07)

- **Reads:** Claude Code's usage windows through the panel; the size of the chat and tokens used today; Claude Code's plugin records and the marketplace copy (for versions); Claude Code's settings file (for the closed list and the update entry); `scan-deferred` (the install's marker that the first scan was left to the plugin); the Cursor hook file (to find the install's own entry); the list of AI tools on the computer, again whenever it changes.
- **Sends** (each only when the gateway's policy lists it): the health report; a support note when you send one; the recommendations request (language and time-zone offset); the usage windows (source `mod`) with account and organization ids; session start and compact events; the tool list when it changes; Cursor turn counts from the plugin's own hooks; the repository's bare name on an override.
- **May change on the computer:** the four behaviors above. Keeps the helper scripts, the Cursor reporter and the history scanner up to date from the plugin's closed list of fingerprints. Runs the first history scan after your first session when the install left it for later.
- **New for you:** a calmer one-line band, a side panel with your numbers, recommendations, savings methods, "Ask about your usage" and "Send a note to support" (English, Hebrew switch); an update button and a "What's new" card. The panel and "Ask" need Claude Code 2.1.330 or newer.
- **Needs** a gateway that lists the matching capabilities; on an older gateway it behaves as 0.7.0.

### 0.7.0 (2026-11-20)

- **Reads:** the prompt id from the session's own transcript on the computer (one id field only, never the prompt or the reply), so per-request savings work in Claude Desktop; the status-line tap's 5-hour figure and Fable's weekly figure (local files) for the limit guard; the git branch and commit after a git command (never the command).
- **Sends:** the same records as 0.6.1, plus a `client` field (`cursor`) on counter rows and per-turn records from Cursor, new counter names for the limit guard, the branch report (session id, branch, commit short, repository bare name, time) and git events (commit, pull request or push: event kind, branch, commit short, PR number, repository bare name, app, time; never the command, message or diff).
- **May change:** it refreshes the Cursor reporter script too (listed fingerprints only). The limit guard may move sub-agents to Sonnet and show a warning when a window is nearly used; it never changes your main model.
- Needs gateway v0.33.0.

### 0.6.1 (2026-11-19)

- **Reads:** the prompt id the hooks carry; no new file.
- **Sends:** a per-prompt record for each savings method that acted (session id, prompt id, method, time, plugin version, and a token count where measured); counters now sent as the computer's day total. No prompt text, path, command, output or cost.
- **May change:** the output trimming method was removed. Security fixes: every call ignores a developer's curl settings, allows only the gateway's address and follows no redirect; the state folder must be your own and not shared. Script refresh installs a script only when its fingerprint is on the plugin's list. This release was the first to carry the content first tagged 0.6.0.

### 0.6.0

- Not released with its own content: the tag was created by mistake on the 0.5.0 code. Same as 0.5.0.

### 0.5.0 (2026-11-01)

- **Reads:** Claude's login file for the plan tier, organization id and name; Windows: Git Bash's location; the `/usage` command's result.
- **Sends:** the plan report with account and organization ids and a cleaned organization name; the full text of Claude Code's `/usage` result (up to 32 KiB, at most every 4 hours, only on a Claude plan); counts of when "Sonnet for sub-agents" acted and when it did not.
- **May change:** once a day, the installed plan collector and status-line tap refresh themselves from the gateway's public route, only after the sha256 matches (the old copy is kept one day as `.prev`).

### 0.4.1 (2026-11-01)

- On a computer the one install never enrolled, every method is off and nothing is sent. No new read or send.

### 0.4.0 (2026-10-29)

- **Reads:** the history scanner only from where the installer puts it.
- **Sends:** nothing new. The gateway address must be `https` (or loopback `http`).
- **May change:** nothing new. Added `security/egress-manifest.txt` and the CI check that holds the code to it; the marketplace is set so taking the plugin out of the catalog removes it everywhere.

### 0.3.1 (2026-10-28)

- Sub-agent model: set inside the running session, never written to `settings.json`; turning the method off brings your own setting back. An older install's pin is recognized and taken off. No new send.

### 0.3.0 (2026-10-28)

- **Sends:** which Claude plan the computer is signed in to (plan and account id), once a day and when it changes; a count per session start of whether "write the minimum" ran.
- **May change:** nothing new.

### 0.2.0 (2026-10-27)

- The noisy-command guard and the long-output store became one method, off unless the organization turns it on. Reads and sends: not recorded.

### 0.1.4 to 0.1.1 (2026-10-21 to 2026-10-23)

- Handoff fixes, desktop-app cards and countdown, the saving-since-install figure, effort-window behavior, full output sizes in store markers. Reads and sends: not recorded.

### 0.1.0 (2026-10-21)

- First release. **Reads:** the policy from the gateway, the session's context size, long tool outputs (to store them), and your MCP, connector and skill usage counts (for the unused-services method). **Sends:** the release notes do not list its sends field by field (not recorded); the history shows a policy sync, daily counters and a trigger for the daily history scan. **May change:** wrote a handoff document; turned off MCP servers, connectors and skills unused for 30 days in your Claude Code settings; capped effort at high; stored long outputs on the computer.
