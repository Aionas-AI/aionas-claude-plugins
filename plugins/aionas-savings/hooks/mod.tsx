// aionas-savings mod (Claude Code 2.1.299 function hooks). Owners: AIO-855, AIO-859.
//
// - The aionas mod band above the prompt (terminal and desktop; VS Code draws
//   no mod), drawn by hooks/band.tsx (wave 34, AIO-1150): one line, the
//   brand, one figure and "›", the whole line opening the side panel
//   (hooks/panel.tsx); a method you turned off with "back on", the
//   higher-effort window, What's new once per version (a seen-version atom,
//   the notes from CHANGELOG.md), the update marker and its button (AIO-1146,
//   commands/aionas-update.sh), and at most one alert row (the 5-hour window >
//   a cold chat > a big chat) whose reason is the action's hover. Observe only
//   (no method on, W34-6): tokens used today on this computer (summed from
//   the turns' usage, kept by the band's script), the 5-hour %, the seat; never
//   a saving. /compact runs only when pressed: never automatically.
// - The slash commands /aionas-bypass and /aionas-xhigh, answered here without
//   a model turn; the work is done by commands/*.sh, run by argument vector
//   (no shell), so nothing the person types is ever parsed by a shell.
// - The effort grant of W24-3, which ALLOWS and never sets a level (AIO-868):
//   a session opened in an /aionas-xhigh window (or while effort_default is
//   off for the person) starts at its usual level; when the person picks
//   xhigh or max (with /effort, or the app's picker: at launch, or Extra
//   mid-session), that level goes on each main-loop request
//   through CLAUDE_CODE_EXTRA_BODY, set just before the request and put back
//   right after it, so tools and subagents never inherit it. Every other
//   session is left to the settings cap (maxEffortLevel=high); an older
//   install's pin (CLAUDE_CODE_EFFORT_LEVEL) is moved by /effort for the
//   session it is typed in.
// - subagent_sonnet: sub-agents that pick no model run on Sonnet while the
//   method is on, and on the person's own choice again once it is off.
// - The handoff row (AIO-874): the minutes left until the handoff doc, with
//   "Done with this chat" (also /aionas-done: no doc for this session); after
//   the doc, the minutes left until the session's prompt cache runs out; once
//   cold, "Continue in a new conversation": in the desktop app a new session
//   of its own (the app's claude://code/new link: the starting prompt that
//   names the doc, this folder) while this one stays in the list; in the
//   terminal /clear (a new session id; /resume returns to the old one) and
//   the starting prompt put in the prompt box. The person sends it.
// - The limit guard (AIO-1083, wave 33; lib/limit-guard.sh reads the local
//   5-hour and Fable weekly figures, never the server): at the warn line
//   (80 %) the band warns, sub-agents run on Sonnet (CLAUDE_CODE_SUBAGENT_MODEL
//   set before each start, as subagent_sonnet does, and a start that names a
//   heavier model is rewritten to Sonnet), the effort grant is held at high,
//   and the model gets one line of context per window; at 90 % one toast per
//   window SUGGESTS /model sonnet. The main model is never changed (Tal,
//   19.11.2026). No reading, a stale one, the method off or an older gateway:
//   nothing changes.
//
// Privacy (W24-4): nothing here sends anything; the scripts send only method
// ids, durations, closed-set params and a reason the person typed. The band
// reads its facts through `aionas-bypass.sh --band` (numbers and names) and
// the context size from session.measure; it never calls $.http.fetch or
// $.session.messages, nor reads ~/.claude/projects or the alias credential.
import type { EngineInterface, Register } from 'claude-code'
import {
  NO_GIT_BASH,
  drawBand,
  drawNotice,
  isCounting,
  isGuarding,
  isSuggesting,
  limitContext,
  limitToast,
  parseBand,
  parseLimit,
  routeOf,
} from './band.tsx'
import type { Action, ActionResult, Facts, LimitFact, Notes, UpdateView, WhatsNewView } from './band.tsx'
import { STRINGS, parseNotes } from './band.tsx'
import { registerPanel } from './panel.tsx'
import { PANE_ID, shareBash, sharedState } from './shared.ts'
import { registerUsage, usageAtStart } from './usage.tsx'

type Grant = 'high' | 'xhigh' | 'max' | 'free'
type Level = 'xhigh' | 'max'
type Ran = { code: number; out: string }

export const parseGrant = (out: string): Grant => {
  const g = out.trim()
  return g === 'xhigh' || g === 'max' || g === 'free' ? g : 'high'
}

// The user's own CLAUDE_CODE_EXTRA_BODY with output_config.effort set; the
// user's value untouched (undefined) when it is not a JSON object.
export const withEffort = (base: string | undefined, level: Level): string | undefined => {
  let body: Record<string, unknown> = {}
  if (base !== undefined && base.trim() !== '') {
    try {
      const parsed: unknown = JSON.parse(base)
      if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return undefined
      body = parsed as Record<string, unknown>
    } catch {
      return undefined
    }
  }
  const oc = body.output_config
  const config = oc !== null && typeof oc === 'object' && !Array.isArray(oc) ? (oc as Record<string, unknown>) : {}
  return JSON.stringify({ ...body, output_config: { ...config, effort: level } })
}

export const splitArgs = (args: string): string[] => args.trim().split(/\s+/).filter(a => a !== '')

const levelOf = (v: unknown): Level | undefined => (v === 'xhigh' || v === 'max' ? v : undefined)

// The --effort the app launched this Claude Code with (its picker before the
// first message), from the process's command line.
export const launchEffort = (args: string): string | undefined =>
  /(?:^|\s)--effort(?:=|\s+)(low|medium|high|xhigh|max)(?=\s|$)/.exec(args)?.[1]

// The /effort arguments that name a level (Claude Code 2.1.299).
const EFFORT_ARGS = ['low', 'medium', 'high', 'xhigh', 'max', 'auto']

// Git Bash on Windows (AIO-905). Claude Code finds Git Bash for its hooks
// without setting CLAUDE_CODE_GIT_BASH_PATH, so inside the desktop app the
// bare word "bash" from PATH is missing, or is System32's WSL launcher, and
// every script the mod runs would fail. Resolved here the way Claude Code
// does, never from PATH: the variable when it names a file, else the standard
// install folders. Windows' own bash.exe (WSL, the Store alias) is never used.
export const isWslLauncher = (path: string): boolean =>
  /[\\/](?:windows[\\/](?:system32|sysnative|syswow64)|windowsapps)[\\/]bash\.exe$/i.test(path)

// A path the mod may start: absolute (a drive or a UNC share, not the \\?\ or
// \\.\ device forms), no "." or ".." part, no part ending in a dot or space,
// and the file is bash.exe. A bare "bash" or a relative path would be found
// from the working folder or PATH, which is what Claude Code itself refuses.
// Separators are collapsed first, so "\\\\" or "/" cannot slip past the WSL check.
export const isUsableBashPath = (path: string): boolean => {
  if (path !== path.trim()) return false
  const unc = /^[\\/]{2}[^\\/]/.test(path)
  const parts = (unc ? path.slice(2) : path).split(/[\\/]+/)
  const drive = !unc && /^[A-Za-z]:$/.test(parts[0] ?? '')
  // A drive and a file under it, or \\server\share\file with a real server name.
  if (!drive && !(unc && parts.length >= 3 && !/^[?.]/.test(parts[0] ?? ''))) return false
  if (parts.length < 2) return false
  const rest = drive ? parts.slice(1) : parts
  if (rest.some(p => p === '' || p === '.' || p === '..' || /[. ]$/.test(p))) return false
  if ((rest[rest.length - 1] ?? '').toLowerCase() !== 'bash.exe') return false
  return !isWslLauncher((unc ? '\\\\' : '') + parts.join('\\'))
}

const trimEnd = (dir: string): string => dir.replace(/[\\/]+$/, '')

// The standard places for Git for Windows' bash.exe, in order. A folder the
// environment names that is not an absolute path gives no candidate.
export const gitBashCandidates = (dirs: { programFiles?: string; programFilesX86?: string; localAppData?: string }): string[] => {
  const out: string[] = []
  const add = (base: string | undefined, rest: string): void => {
    if (base === undefined || base.trim() === '') return
    const c = `${trimEnd(base)}${rest}`
    if (isUsableBashPath(c)) out.push(c)
  }
  add(isSet(dirs.programFiles) ? dirs.programFiles : 'C:\\Program Files', '\\Git\\bin\\bash.exe')
  add(dirs.programFilesX86, '\\Git\\bin\\bash.exe')
  add(dirs.localAppData, '\\Programs\\Git\\bin\\bash.exe')
  return out
}

// The session's state. Module variables: a reload (a new module) starts them
// over, and session.start (which a reload fires again) reads them back from
// the scripts, which keep the grant pinned per session on disk.
const st = {
  sid: '',
  bash: 'bash',
  // No Git Bash on this Windows computer: nothing can run (AIO-905).
  isBashMissing: false,
  resolving: undefined as Promise<void> | undefined,
  grant: Promise.resolve<Grant>('high'),
  chosen: undefined as Level | undefined,
  // The level the band shows: the last main-loop request's, else the level
  // the session starts at (an older install's pin, else effortLevel).
  sent: undefined as string | undefined,
  start: undefined as string | undefined,
  // The app's mid-session picker reaches Claude Code as the flag setting
  // effortLevel (apply_flag_settings); a change since the last request is
  // the person's latest choice. Max is not kept there (Claude Code drops it),
  // so a mid-session Max stays at the cap: /effort max is the way.
  flag: undefined as unknown,
  baseExtra: undefined as string | undefined,
  baseUrl: undefined as string | undefined,
  facts: undefined as Facts | undefined,
  listed: Promise.resolve(),
  refreshing: undefined as Promise<void> | undefined,
  contextTokens: 0,
  contextWindow: 0,
  // Wave 34 (P1a): tokens of the turns that ended since the last read (the
  // band's script adds them to today's figure), the Update press in flight,
  // the What's-new seen version (undefined: not read yet; null: no atoms on
  // this engine) and its card, and the release notes read per version.
  pendingTokens: 0,
  isUpdating: false,
  seenVersion: undefined as string | null | undefined,
  isWhatsNewOpen: false,
  notes: {} as { running?: Notes; latest?: Notes },
  notesAsked: {} as { running?: string; latest?: string },
  // AIO-1022: the /compact the band started and is waiting on (one at a time
  // per session): the context size when it was pressed, and the timer that
  // gives the button back if no new size ever shows.
  compacting: undefined as { before: number; timer: { cancel: () => void } | undefined } | undefined,
  // AIO-1023: what the last action from the band did, drawn as one line; and
  // the size a handoff started from while the new conversation's first
  // reading is still to come (terminal).
  action: undefined as ActionResult | undefined,
  handoffFrom: undefined as number | undefined,
  handoffAsked: undefined as number | undefined,
  tick: undefined as { cancel: () => void } | undefined,
  countdown: undefined as { cancel: () => void } | undefined,
  isDrawn: false,
  // AIO-1083: the limit guard's last reading, and the window (source:reset)
  // this session already showed the 90 % toast for / told the model about.
  limit: undefined as LimitFact | undefined,
  limitToasted: '',
  limitTold: '',
}

function script(root: string, path: string): string {
  return `${root.replace(/\\/g, '/')}/${path}`
}

// This session's id. A reload starts the module's state over, and its
// session.start may come late or not at all: read the id where it is missing.
async function sessionId($: EngineInterface): Promise<string> {
  if (st.sid === '') st.sid = await $.session.id().catch(() => '')
  return st.sid
}

const isSet = (v: string | undefined): v is string => v !== undefined && v.trim() !== ''

// Whether this bash starts: the file is there and runs `-c true`. The mod
// reads no file itself (privacy gate), so this is how it checks a path.
async function works($: EngineInterface, bash: string): Promise<boolean> {
  try {
    return (await $.process.run([bash, '-c', 'true'], { timeoutMs: 5000 })).exitCode === 0
  } catch {
    return false
  }
}

// Kept for support: the Git Bash path of this session, nothing else, in
// ~/.aionas/agent/state/git-bash-path (written by the bash it names, the path
// passed as an argument, never parsed by the shell).
const RECORD_BASH =
  'd=${AIONAS_AGENT_DIR:-${HOME:-$USERPROFILE}/.aionas/agent}/state; (umask 077; mkdir -p "$d" && printf "%s\\n" "$1" >"$d/git-bash-path")'

// Finds the bash the scripts run with, once per session (and once for a
// module that reloaded before its session.start). macOS and Linux keep the
// variable or the bare word as before.
async function resolveBash($: EngineInterface): Promise<void> {
  const set = await $.env.get('CLAUDE_CODE_GIT_BASH_PATH')
  st.isBashMissing = false
  if ((await $.env.get('OS')) !== 'Windows_NT') {
    st.bash = isSet(set) ? set : 'bash'
    return
  }
  let found: string | undefined
  if (isSet(set) && isUsableBashPath(set) && (await works($, set))) found = set
  if (found === undefined) {
    const dirs = {
      programFiles: await $.env.get('ProgramFiles'),
      programFilesX86: await $.env.get('ProgramFiles(x86)'),
      localAppData: await $.env.get('LOCALAPPDATA'),
    }
    for (const c of gitBashCandidates(dirs)) {
      if (await works($, c)) {
        found = c
        break
      }
    }
  }
  st.bash = found ?? ''
  st.isBashMissing = found === undefined
  if (found !== undefined) await $.process.run([found, '-c', RECORD_BASH, '_', found], { timeoutMs: 5000 }).catch(() => undefined)
}

async function run($: EngineInterface, argv: string[], env: Record<string, string> = {}, timeoutMs = 15000): Promise<Ran> {
  await sessionId($)
  if (st.resolving === undefined) st.resolving = resolveBash($).catch(() => undefined)
  await st.resolving
  shareBash(st.bash, st.isBashMissing)
  if (st.isBashMissing) return { code: 127, out: '' }
  try {
    const r = await $.process.run([st.bash, ...argv], { timeoutMs, env: { ...env, AIONAS_SESSION_ID: st.sid } })
    return { code: r.exitCode, out: r.stdout.trim() }
  } catch {
    return { code: 127, out: '' }
  }
}

// AIONAS_SESSION_CWD (wave 34, for P3a): the session's folder, so a method
// turned off can name its repository (only the bare name is ever sent).
async function bypass($: EngineInterface, args: string[]): Promise<Ran> {
  const cwd = await $.session.cwd().catch(() => '')
  return run($, [script($.plugin.root, 'commands/aionas-bypass.sh'), ...args], cwd === '' ? {} : { AIONAS_SESSION_CWD: cwd })
}

// subagent_sonnet: Sonnet for sub-agents that pick no model, set in this
// process just before each sub-agent starts (Claude Code reads the variable
// then), and taken off again once the method is off, released or bypassed.
// The person's settings.json is never written. The value the process started
// with is kept in AIONAS_SUBAGENT_MODEL_BASE ("-" for none), so a reload of
// this module does not take Aionas's own Sonnet for the person's. It is saved
// at session start, or at the first sub-agent if session start never ran.
async function subagentBase($: EngineInterface): Promise<string> {
  let base = await $.env.get('AIONAS_SUBAGENT_MODEL_BASE')
  if (base === undefined) {
    base = (await $.env.get('CLAUDE_CODE_SUBAGENT_MODEL')) ?? '-'
    await $.env.set('AIONAS_SUBAGENT_MODEL_BASE', base)
  }
  return base
}

// Sets the sub-agent model for this start; true when the policy put Sonnet
// there in place of the person's own value (or none).
async function subagentModel($: EngineInterface): Promise<boolean> {
  const base = await subagentBase($)
  const r = await bypass($, ['--subagent-model', base === '-' ? '' : base])
  if (r.code !== 0 || r.out === '') return false
  const want = r.out === '-' ? undefined : r.out
  if ((await $.env.get('CLAUDE_CODE_SUBAGENT_MODEL')) !== want) await $.env.set('CLAUDE_CODE_SUBAGENT_MODEL', want)
  return want !== undefined && want !== base && isSonnet(want)
}

const isSonnet = (model: string | undefined): boolean => model !== undefined && /sonnet/i.test(model)
// Sonnet or lighter: what the limit guard leaves as it is.
export const isLight = (model: string | undefined): boolean => model !== undefined && /sonnet|haiku/i.test(model)

// The limit guard's reading (AIO-1083): one run of lib/limit-guard.sh, which
// also counts how each watched window ended. Nothing read: undefined.
async function readLimit($: EngineInterface): Promise<LimitFact | undefined> {
  const r = await run($, [script($.plugin.root, 'lib/limit-guard.sh'), 'state', st.sid])
  st.limit = r.code === 0 ? parseLimit(r.out) : undefined
  if (isSuggesting(st.limit)) suggestOnce($, st.limit as LimitFact)
  return st.limit
}

const limitKey = (l: LimitFact): string => `${l.source ?? '-'}:${l.reset}`

// At 90 % and up: one toast per window in this session, a suggestion only.
function suggestOnce($: EngineInterface, l: LimitFact): void {
  if (st.limitToasted === limitKey(l)) return
  st.limitToasted = limitKey(l)
  $.ui.toast(limitToast(l, st.facts?.now ?? l.reset, st.facts?.tzOffset))
}

// While the guard acts: Sonnet for this sub-agent start, unless the start is
// already on Sonnet or lighter. Taken off again at the next start once the
// guard stops (subagentModel puts the method's value back). True when it set
// Sonnet in place of a heavier value.
async function guardSubagentModel($: EngineInterface): Promise<boolean> {
  const now = await $.env.get('CLAUDE_CODE_SUBAGENT_MODEL')
  if (isLight(now)) return false
  await $.env.set('CLAUDE_CODE_SUBAGENT_MODEL', 'sonnet')
  return true
}

// What a sub-agent start says about subagent_sonnet (W25P-P4, AIO-1073):
// undefined when the method could not act on it (the agent named its model,
// is a fork, or its parent already runs on Sonnet: no count, no record);
// "moved" when the policy's Sonnet is what it started on (instead of the
// parent's model); "kept" otherwise.
export const subagentOutcome = (
  input: { model?: string; fork: boolean; parentModel: string },
  result: { model?: string; agentId?: string; deny?: string },
  policySet: boolean,
): 'moved' | 'kept' | undefined => {
  if (input.model !== undefined || input.fork || isSonnet(input.parentModel)) return undefined
  if (result.deny !== undefined || result.agentId === undefined) return undefined
  return policySet && isSonnet(result.model) ? 'moved' : 'kept'
}

// One count per such start, after it started: the script counts fired (and
// records the prompt) or skipped by the method's state; a failure here never
// reaches the sub-agent.
async function subagentCount($: EngineInterface, outcome: 'moved' | 'kept' | undefined): Promise<void> {
  if (outcome !== undefined) await bypass($, ['--subagent-start', outcome])
}

// The band's facts, read again (§6): at session start, every 30 s, after a
// press and after each main-loop turn. One read at a time. While a countdown
// runs (the xhigh window, the handoff doc, the cold time) a 15 s timer keeps
// it moving; it stops with it.
function refresh($: EngineInterface): Promise<void> {
  if (st.refreshing !== undefined) return st.refreshing
  const p = (async () => {
    // The turns' tokens since the last read go to today's figure (given back
    // when the read fails, so none is lost or counted twice).
    const add = st.pendingTokens
    st.pendingTokens = 0
    const r = await bypass($, add > 0 ? ['--band', '--add-tokens', String(add)] : ['--band'])
    // AIO-1083: the limit guard's reading, after the facts (its toast tells
    // the time in this computer's clock).
    if (r.code !== 0 || r.out === '') {
      st.pendingTokens += add
      await readLimit($)
      return
    }
    st.facts = parseBand(r.out)
    await syncRelease($, st.facts)
    await readLimit($)
    const isOpen = isCounting(st.facts)
    if (isOpen && st.countdown === undefined) st.countdown = $.clock.every(15_000, () => void drawnRefresh($))
    if (!isOpen && st.countdown !== undefined) {
      st.countdown.cancel()
      st.countdown = undefined
    }
    $.ui.invalidate('ui.render')
  })().finally(() => {
    st.refreshing = undefined
  })
  st.refreshing = p
  return p
}

// The 30 s read, while the band is drawn: once a surface asked for it (the
// desktop app's sessions are not interactive, and its roster may not list
// it), or while a surface is attached.
async function drawnRefresh($: EngineInterface): Promise<void> {
  if (st.isDrawn) return refresh($)
  const surfaces = await $.session.surfaces().catch(() => [] as readonly string[])
  if (surfaces.length > 0) await refresh($)
}

async function readFlag($: EngineInterface): Promise<unknown> {
  try {
    return (await $.settings.read({ source: 'flag' })).effortLevel
  } catch {
    return undefined
  }
}

async function readGrant($: EngineInterface): Promise<Grant> {
  const r = await run($, [script($.plugin.root, 'hooks/effort-window.sh'), 'grant', st.sid])
  st.chosen = undefined
  const g = parseGrant(r.out)
  if (g === 'high') return g
  // A granted session honours the level the app started it at, then the
  // picker's flag setting when it is set.
  const ps = await run($, ['-c', 'ps -o args= -p $PPID 2>/dev/null'])
  st.chosen = levelOf(launchEffort(ps.out))
  st.flag = await readFlag($)
  if (st.flag !== undefined) st.chosen = levelOf(st.flag)
  return g
}

async function readStart($: EngineInterface): Promise<void> {
  const pin = await $.env.get('CLAUDE_CODE_EFFORT_LEVEL')
  let level = pin
  if (level === undefined) {
    try {
      const v = (await $.settings.read()).effortLevel
      level = typeof v === 'string' ? v : undefined
    } catch {
      level = undefined
    }
  }
  st.start = level
  $.ui.invalidate('ui.render')
}

const shownLevel = (): string | undefined => st.chosen ?? st.sent ?? st.start

async function press($: EngineInterface, a: Action): Promise<void> {
  const r =
    a.kind === 'xhigh'
      ? await run($, [script($.plugin.root, 'commands/aionas-xhigh.sh')])
      : await bypass($, a.kind === 'end' ? ['--end', a.method] : [a.method, '1h'])
  $.ui.toast(r.out || 'aionas could not run (bash was not found).')
  await refresh($)
}

// After a /clear the process goes on under a new session id, a moment later:
// take it up (and forget the old session's context size) once it shows.
async function adoptNewSession($: EngineInterface, old: string): Promise<void> {
  for (let i = 0; i < 30; i++) {
    const id = await $.session.id()
    if (id !== old) {
      st.sid = id
      st.contextTokens = 0
      // The old session's compaction and action line belong to it.
      endCompact($)
      st.action = undefined
      // A handoff pressed in this session: the new conversation's first
      // reading draws its line.
      st.handoffFrom = st.handoffAsked
      st.handoffAsked = undefined
      await refresh($)
      return
    }
    await $.clock.sleep(100)
  }
}

function handoff($: EngineInterface, args: string[]): Promise<Ran> {
  return run($, [script($.plugin.root, 'hooks/handoff-wake.sh'), ...args])
}

// "Done with this chat": no handoff doc for this session.
async function done($: EngineInterface): Promise<Ran> {
  const r = await handoff($, ['end', await sessionId($)])
  await refresh($)
  return r
}

// "Continue in a new conversation". Where neither way works, the starting
// prompt is copied for the person to paste. Exported (with compactNow) under
// a stable name for the side panel's "This chat" actions (LANES §6 P1b).
export async function newChat($: EngineInterface, surface: string | undefined): Promise<void> {
  const old = await sessionId($)
  const r = await handoff($, ['prompt', old])
  if (r.code !== 0 || r.out === '') {
    $.ui.toast('The handoff doc of this chat was not found.')
    return
  }
  if (surface !== 'terminal') {
    const cwd = await $.session.cwd()
    const url = `claude://code/new?q=${encodeURIComponent(r.out)}&folder=${encodeURIComponent(cwd)}`
    const o = await handoff($, ['open-app', url])
    if (o.code === 0) {
      // The new session is one of its own: this band cannot read its size.
      st.action = { kind: 'handoff', before: st.contextTokens, after: undefined }
      $.ui.invalidate('ui.render')
      $.ui.toast('A new session opened with the handoff doc. This one stays in your list, so you can come back to it.')
      return
    }
    await $.ui.copy({ text: r.out, ...(surface === undefined ? {} : { surface: surface as never }) }).catch(() => undefined)
    $.ui.toast('The starting prompt is copied: paste it into a new session.')
    return
  }
  let isCleared = true
  const before = st.contextTokens
  try {
    await $.command.run({ command: 'clear' })
  } catch {
    isCleared = false
  }
  // The new conversation's own facts (no handoff row); its first context
  // size draws the handoff's line.
  if (isCleared) {
    st.handoffAsked = before > 0 ? before : undefined
    void adoptNewSession($, old).catch(() => undefined)
  }
  const filled = isCleared ? await $.prompt.fill({ text: r.out }).catch(() => undefined) : undefined
  if (filled?.isFilled === true) {
    $.ui.toast(`New conversation: press Enter to start it. The old one is kept: /resume ${old} goes back to it.`)
    return
  }
  await $.ui.copy({ text: r.out, ...(surface === undefined ? {} : { surface: surface as never }) }).catch(() => undefined)
  $.ui.toast('The starting prompt is copied: paste it into a new conversation.')
}

// Gives the /compact button back after this long without a new context size
// (the host never answered or the compaction did nothing).
const COMPACT_GIVE_BACK_MS = 120_000
// After command.run answered: how long a new context size is still awaited.
const COMPACT_SETTLE_MS = 10_000

function endCompact($: EngineInterface): void {
  st.compacting?.timer?.cancel()
  st.compacting = undefined
  $.ui.invalidate('ui.render')
}

// AIO-1022: the band's /compact. At most one in flight per session (presses
// meanwhile are ignored: each used to add another /compact to the host's
// queue, and the transcript showed it three times). The button is a dim
// "Compacting…" label until the context size moves down, command.run fails,
// or the give-back timer runs out. A /compact the person types never comes
// through here: only a press counts (AIO-1023, one count event per press).
export async function compactNow($: EngineInterface): Promise<void> {
  if (st.compacting !== undefined) return
  const state = { before: st.contextTokens, timer: undefined as { cancel: () => void } | undefined }
  st.compacting = state
  state.timer = $.clock.after(COMPACT_GIVE_BACK_MS, () => {
    if (st.compacting === state) endCompact($)
  })
  $.ui.invalidate('ui.render')
  try {
    await $.command.run({ command: 'compact' })
  } catch {
    if (st.compacting === state) endCompact($)
    $.ui.toast('/compact did not run. Press it again, or type /compact.')
    return
  }
  // The press ran: one count (a number: no text, no path, no size).
  void bypass($, ['--count', 'handoff', 'compact_pressed']).catch(() => undefined)
  if (st.compacting !== state) return
  // The new size usually shows by now; if it does not, wait a little for it.
  if (!settleCompact($)) {
    state.timer?.cancel()
    state.timer = $.clock.after(COMPACT_SETTLE_MS, () => {
      if (st.compacting === state) endCompact($)
    })
  }
}

// The compaction shows in the band's own context size: lower than at the
// press. Draws the one line (once per action) and gives the button back.
function settleCompact($: EngineInterface): boolean {
  const c = st.compacting
  if (c === undefined || c.before <= 0 || st.contextTokens <= 0 || st.contextTokens >= c.before) return false
  st.action = { kind: 'compact', before: c.before, after: st.contextTokens }
  endCompact($)
  return true
}

// --- Wave 34 (lane P1a): the side panel, What's new, the update marker,
// tokens used today.

// The side panel (hooks/panel.tsx). An engine older than 2.1.330 has no
// $.ui.open: the call throws there and the press does nothing (the engine's
// checker allows no typeof on a $ noun, so every newer call is a try).
async function openPanel($: EngineInterface): Promise<void> {
  try {
    await $.ui.open({ id: PANE_ID, title: 'Aionas' })
  } catch {}
}

// The What's-new seen version (an atom, $.state). undefined on an engine
// without atoms: What's new is then never shown.
async function readSeen($: EngineInterface): Promise<string | undefined> {
  try {
    const r = await $.state.get({ plugin: 'aionas-savings', key: 'whatsNewSeenVersion' } as const)
    return typeof r.value === 'string' ? r.value : ''
  } catch {
    return undefined
  }
}

// Kept in a small file by the panel script (the engine's state lasts one
// session only, so every new session would show the card again) and in the
// state for this session. True when either took it.
async function writeSeen($: EngineInterface, version: string): Promise<boolean> {
  let ok = false
  try {
    await $.state.set({ plugin: 'aionas-savings', key: 'whatsNewSeenVersion' } as const, version)
    ok = true
  } catch {}
  try {
    const r = await run($, [script($.plugin.root, 'commands/aionas-panel.sh'), 'seen', version])
    if (r.code === 0) ok = true
  } catch {}
  return ok
}

// After each read of the facts (never while drawing: a write is refused
// there). A first install records its version silently and shows nothing; a
// computer that ran an older version (its copy still in Claude Code's cache)
// records that older one, so What's new shows until "Got it". The notes of
// a version are read once, when something will show them.
async function syncRelease($: EngineInterface, f: Facts): Promise<void> {
  const v = f.release.version
  if (v !== undefined && st.seenVersion !== null) {
    // the file wins (the panel's "Got it" writes it too)
    if (f.release.seen !== undefined) st.seenVersion = f.release.seen
    else if (st.seenVersion === undefined) {
      const seen = await readSeen($)
      st.seenVersion = seen === undefined ? null : seen
    }
    if (st.seenVersion === '') {
      const first = f.release.prev ?? v
      if (await writeSeen($, first)) st.seenVersion = first
      else st.seenVersion = null
    }
  }
  if (whatsNewVersion() !== undefined) await loadNotes($, 'running', v as string)
  const latest = f.update.latest
  if (latest !== undefined && f.update.state !== 'none') await loadNotes($, 'latest', latest)
}

async function loadNotes($: EngineInterface, which: 'running' | 'latest', version: string): Promise<void> {
  if (st.notesAsked[which] === version) return
  st.notesAsked[which] = version
  const r = await run($, [script($.plugin.root, 'commands/aionas-update.sh'), '--notes', which])
  const notes = r.code === 0 ? parseNotes(r.out) : undefined
  if (notes !== undefined) st.notes[which] = notes
}

// The version What's new is due for, or undefined.
function whatsNewVersion(): string | undefined {
  const v = st.facts?.release.version
  if (v === undefined || typeof st.seenVersion !== 'string' || st.seenVersion === '' || st.seenVersion === v) return undefined
  return v
}

async function gotIt($: EngineInterface): Promise<void> {
  const v = st.facts?.release.version
  if (v === undefined) return
  st.isWhatsNewOpen = false
  if (await writeSeen($, v)) st.seenVersion = v
  $.ui.invalidate('ui.render')
}

// The Update button: commands/aionas-update.sh through run() (no new mod
// API), at most 120 s plus a margin; "Updating…" meanwhile. Its one line is
// the toast; the next read of the facts shows installed or failed.
async function pressUpdate($: EngineInterface): Promise<void> {
  if (st.isUpdating) return
  st.isUpdating = true
  $.ui.invalidate('ui.render')
  let r: Ran = { code: 127, out: '' }
  try {
    r = await run($, [script($.plugin.root, 'commands/aionas-update.sh')], {}, 130_000)
  } finally {
    st.isUpdating = false
  }
  $.ui.toast(r.out || 'The update did not finish. This version keeps working.')
  await refresh($)
}

// What a turn used (its requests' input, output and cache tokens), added to
// today's figure at the next read. Only numbers; an engine that gives no
// usage adds nothing.
export const turnTokens = (u: unknown): number => {
  if (u === null || typeof u !== 'object') return 0
  const o = u as Record<string, unknown>
  let n = 0
  for (const k of ['input_tokens', 'output_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens']) {
    const x = o[k]
    if (typeof x === 'number' && Number.isFinite(x) && x > 0) n += Math.floor(x)
  }
  return n
}

// The 5-hour window the observe-only band shows: the mod's own reading
// (hooks/usage.tsx, through shared.ts) while fresh, else the tap's.
function fiveHourOf(f: Facts): { pct: number; reset: number } | undefined {
  const w = sharedState().usage.fiveHour
  if (w !== undefined && w.resetsAt > f.now && f.now - w.at < 4 * 3600 && Number.isFinite(w.pct))
    return { pct: Math.max(0, Math.round(w.pct)), reset: w.resetsAt }
  return f.usage5h
}

function updateView(f: Facts): UpdateView | undefined {
  const latest = f.update.latest
  if (latest === undefined) return undefined
  const notes = st.notes.latest
  if (st.isUpdating) return { latest, state: 'updating', hasButton: false, notes }
  if (f.update.state === 'none') return undefined
  return { latest, state: f.update.state, hasButton: f.update.hasButton, notes }
}

function whatsNewView(): WhatsNewView | undefined {
  const v = whatsNewVersion()
  return v === undefined ? undefined : { version: v, isOpen: st.isWhatsNewOpen, notes: st.notes.running }
}

export const register: Register = on => {
  // Wave 34: the side panel and the usage windows; an older engine that
  // refuses them keeps everything below (the 0.7.0 band, effort, handoff).
  try {
    registerPanel(on)
    registerUsage(on)
  } catch {}
  on('session.start', async ($, e, next) => {
    await $.command.register({
      name: 'aionas-bypass',
      description: 'Aionas: turn a savings method off for yourself for a while (sent for approval when your org blocks it)',
      argumentHint: '<method> [duration] [reason]',
    })
    await $.command.register({
      name: 'aionas-done',
      description: 'Aionas: done with this chat, so no handoff doc is written for it',
    })
    await $.command.register({
      name: 'aionas-xhigh',
      description: 'Aionas: for 10 minutes, sessions you open may go up to xhigh or max with /effort',
      argumentHint: '[max] [reason]',
    })
    st.sid = await $.session.id()
    // Windows: Git Bash found the way Claude Code finds it, never whatever
    // "bash" PATH finds (WSL). Where there is none, say so once (AIO-905).
    st.resolving = resolveBash($).catch(() => undefined)
    await st.resolving
    shareBash(st.bash, st.isBashMissing)
    if (st.isBashMissing) $.ui.toast(`${NO_GIT_BASH}.`)
    // The plan's rate-limit windows, read at start (Desktop included).
    try {
      usageAtStart($, e)
    } catch {}
    st.baseExtra = await $.env.get('CLAUDE_CODE_EXTRA_BODY')
    st.baseUrl = await $.env.get('ANTHROPIC_BASE_URL')
    await subagentBase($)
    // Not awaited: the session never waits on a process; a request waits only
    // in the rare case it is sent before the grant is read.
    st.sent = undefined
    st.grant = readGrant($)
    void readStart($)
    st.listed = refresh($)
    st.tick?.cancel()
    st.tick = undefined
    // The 30 s refresh, read only while a surface draws the band: the
    // desktop app's sessions are not interactive, and it attaches when it
    // likes (a reload fires session.start again without its attach).
    st.tick = $.clock.every(30_000, () => void drawnRefresh($))
    return next(e)
  })

  // The granted level for each main-loop request; back to the user's own value
  // as soon as the request is sent and answered.
  on('turn.step', async function* ($, e, next) {
    if (e.agentId !== undefined || e.effort === undefined) return yield* next(e)
    if (typeof e.effort === 'string' && e.effort !== st.sent) {
      st.sent = e.effort
      $.ui.invalidate('ui.render')
    }
    if ((await st.grant) !== 'high') {
      const flag = await readFlag($)
      if (flag !== st.flag) {
        st.flag = flag
        st.chosen = levelOf(flag)
        $.ui.invalidate('ui.render')
      }
    }
    // AIO-1083: near the end of the 5-hour window (or Fable's week) the grant
    // is held: the request goes at the settings cap (high).
    if (st.chosen === undefined || isGuarding(st.limit)) return yield* next(e)
    const body = withEffort(st.baseExtra, st.chosen)
    if (body === undefined) return yield* next(e)
    await $.env.set('CLAUDE_CODE_EXTRA_BODY', body)
    try {
      return yield* next(e)
    } finally {
      await $.env.set('CLAUDE_CODE_EXTRA_BODY', st.baseExtra)
    }
  })

  // /effort inside a granted session: xhigh and max are this session's to
  // pick; the settings cap answers everywhere else.
  //
  // The install pins CLAUDE_CODE_EFFORT_LEVEL=high (settings env) so every
  // session starts at high whatever the model (Claude Code 2.1.299 keeps
  // effortLevel only as a legacy default under a per-model /effort entry).
  // Claude Code would refuse any /effort under that pin ("overrides this
  // session"), so a level the person picks becomes this session's pin first
  // (auto lifts it): /effort keeps working, maxEffortLevel still clamps it,
  // and the next session starts at high again.
  on('command.run', { command: 'effort' }, async ($, e, next) => {
    const g = await st.grant
    const level = (splitArgs(e.args)[0] ?? '').toLowerCase()
    if (g !== 'high' && (level === 'xhigh' || level === 'max')) {
      st.chosen = level
      $.ui.invalidate('ui.render')
      return { text: `Set effort level to ${level} (this session only; opened in an Aionas window).` }
    }
    if (g !== 'high' && ['low', 'medium', 'high', 'auto'].includes(level)) {
      st.chosen = undefined
      $.ui.invalidate('ui.render')
    }
    if (EFFORT_ARGS.includes(level) && (await $.env.get('CLAUDE_CODE_EFFORT_LEVEL')) !== undefined) {
      await $.env.set('CLAUDE_CODE_EFFORT_LEVEL', level === 'auto' ? undefined : level)
    }
    return next(e)
  }).catch(($, e, next) => next(e))

  on('agent.spawn', async ($, e, next) => {
    const policySet = await subagentModel($)
    // AIO-1083: past the warn line every sub-agent runs on Sonnet, also one
    // that asked for a heavier model (Fable, Opus, inherit). Its Sonnet is
    // not subagent_sonnet's, so it never counts as that method's.
    const isGuarded = isGuarding(await readLimit($).catch(() => undefined))
    if (isGuarded) await guardSubagentModel($)
    const ask = isGuarded && e.model !== undefined && !isLight(e.model) ? { ...e, model: 'sonnet' } : e
    const r = await next(ask)
    await subagentCount($, subagentOutcome(e, r, policySet)).catch(() => undefined)
    return r
  }).catch(($, e, next) => next(e))

  // AIO-1083: one line of context per window while the guard acts, so the
  // model knows the window is near its end (numbers and a time only).
  on('prompt.submit', async ($, e, next) => {
    const l = st.limit
    if (!isGuarding(l) || st.limitTold === limitKey(l)) return next(e)
    st.limitTold = limitKey(l)
    return next({ ...e, context: [...(e.context ?? []), limitContext(l, st.facts?.now ?? l.reset, st.facts?.tzOffset)] })
  }).catch(($, e, next) => next(e))

  on('command.run', { command: 'aionas-bypass' }, async ($, e) => {
    const r = await bypass($, splitArgs(e.args))
    await refresh($)
    return { text: r.out || 'aionas-bypass could not run (bash was not found).', exitCode: r.code === 0 ? 0 : 1 }
  })

  on('command.run', { command: 'aionas-done' }, async $ => {
    const r = await done($)
    return { text: r.out || 'aionas-done could not run (bash was not found).', exitCode: r.code === 0 ? 0 : 1 }
  })

  // A /clear goes on under a new session id with no session.start: the band
  // reads the new session's facts.
  on('session.end', async ($, e, next) => {
    const r = await next(e)
    if (e.reason === 'clear') void adoptNewSession($, e.sessionId).catch(() => undefined)
    return r
  })

  on('command.run', { command: 'aionas-xhigh' }, async ($, e) => {
    const r = await run($, [script($.plugin.root, 'commands/aionas-xhigh.sh'), ...splitArgs(e.args)])
    return { text: r.out || 'aionas-xhigh could not run (bash was not found).', exitCode: r.code === 0 ? 0 : 1 }
  })

  // After a main-loop turn, and again once the handoff timer has had time to
  // arm (its Stop hook waits up to 15 s for the turn's answer): the countdown
  // shows within seconds, not at the next 30 s read.
  on('turn.complete', async ($, e, next) => {
    const done = await next(e)
    // Tokens used today (W34-14): every turn's own requests, the main loop's
    // and each sub-agent's, counted on this computer only.
    st.pendingTokens += turnTokens((e as { usage?: unknown }).usage)
    if (e.agentId === undefined) {
      void refresh($)
      $.clock.after(20_000, () => void refresh($))
    }
    return done
  })

  // The live context, pushed by the engine (§4.3): the warning row and the
  // handoff chip's size. Redraw only when what the band shows moves.
  on('session.measure', async ($, e, next) => {
    if (e.changed.includes('context')) {
      const t = e.context.tokens ?? 0
      const shown = (n: number) => Math.round(n / 1000)
      const isChanged = shown(t) !== shown(st.contextTokens) || e.context.window !== st.contextWindow
      st.contextTokens = t
      st.contextWindow = e.context.window
      if (st.handoffFrom !== undefined && t > 0) {
        // The new conversation's first reading after a handoff (terminal).
        st.action = { kind: 'handoff', before: st.handoffFrom, after: t }
        st.handoffFrom = undefined
        $.ui.invalidate('ui.render')
      }
      settleCompact($)
      if (isChanged) $.ui.invalidate('ui.render')
    }
    return next(e)
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.props.hasSurvey) return next(e)
    if (e.surface !== 'terminal' && e.surface !== 'desktop') return next(e)
    st.isDrawn = true
    if (st.facts === undefined) await st.listed
    const facts = st.facts
    if (facts === undefined && st.isBashMissing) return drawNotice($, e, NO_GIT_BASH)
    // Not enrolled: no facts, no band (as before). Every enrolled computer
    // draws it, observe only included (W34-6).
    if (facts === undefined) return next(e)
    return drawBand(
      $,
      e,
      {
        facts,
        route: routeOf(st.baseUrl, facts.gatewayHost),
        isWorking: e.props.isWorking,
        columns: e.props.bodyColumns,
        sessionLevel: shownLevel(),
        isGranted: (await st.grant) !== 'high',
        contextTokens: st.contextTokens,
        contextWindow: st.contextWindow,
        isCompacting: st.compacting !== undefined,
        action: st.action,
        limit: st.limit,
        fiveHour: fiveHourOf(facts),
        whatsNew: whatsNewView(),
        update: updateView(facts),
      },
      {
        open: () => void openPanel($),
        end: method => void press($, { kind: 'end', method }),
        compact: () => void compactNow($),
        done: () =>
          void done($)
            .then(r => $.ui.toast(r.out || 'aionas could not run (bash was not found).'))
            .catch(() => undefined),
        newChat: () => void newChat($, e.surface).catch(() => undefined),
        sonnet: () => $.ui.toast(STRINGS.sonnetToast),
        update: () => void pressUpdate($).catch(() => undefined),
        whatsNew: () => {
          st.isWhatsNewOpen = !st.isWhatsNewOpen
          $.ui.invalidate('ui.render')
        },
        gotIt: () => void gotIt($).catch(() => undefined),
      },
    )
  })
}
