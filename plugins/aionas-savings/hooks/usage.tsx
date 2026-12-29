// aionas-savings: the Claude Code rate-limit windows from the mod (AIO-1134,
// wave 34, lane P1c).
//
// The engine already measures the plan's two windows (five hours, seven days)
// for the person's own session: session.start can ask for them
// ($.session.usage) and session.measure carries them on every change. This
// module reads those two figures (whole percent and reset time, nothing else)
// and hands them to commands/aionas-usage-post.sh, which posts them to the
// organization's own gateway when the gateway lists the capability
// plugin_rollout (W34-14). The status-line tap and the child /usage probe stay
// as they were; the probe stands down while this module's figures are fresh
// (lib/usage-probe.sh, savings/usage/mod.last).
//
// Rules of the module:
// - Nothing is asked of the engine beyond $.session.usage, $.clock.now,
//   $.clock.after and the scripts; a missing call, an engine older than
//   2.1.330 or a refusal means "no figure", never an error.
// - session.measure fires on ANY change (context size too), so the throttle
//   lives here (weekly: whole percent changed and 10 minutes since the last
//   try; five-hour: crossing 50/80/90/100, a new reset, or 10 minutes since
//   the last post) and again in the script, which several sessions share.
// - An API-key session has no rate limits: nothing is read, nothing is sent.
// - The figures are shared with the band through shared.ts (sharedState), as
//   data; this file never imports another lane's code.
import type { EngineInterface, On } from 'claude-code'
import { runScript, scriptPath, sharedState } from './shared.ts'

type StartLike = { surface?: string | null; isInteractive?: boolean }

export type Kind = 'seven_day' | 'five_hour'
export type Win = { pct: number; resetsAt: number }
export type Limits = { seven?: Win; five?: Win }
export type Tried = { pct: number; resetsAt: number; at: number }
export type Decision = { go: 'now' } | { go: 'skip' } | { go: 'later'; waitMs: number }

const EVERY_MS = 600_000
const RESET_JITTER_S = 60
const BACKOFF_MS = 300_000
const MUTE_MS = 1_800_000

// The five-hour band: 0 below 50, 1 from 50, 2 from 80, 3 from 90, 4 at 100.
export function band(pct: number): number {
  if (pct >= 100) return 4
  if (pct >= 90) return 3
  if (pct >= 80) return 2
  if (pct >= 50) return 1
  return 0
}

function windowName(raw: unknown): Kind | undefined {
  const n = String(raw ?? '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '_')
    .replace(/^_+|_+$/g, '')
  if (n === 'seven_day' || n === '7_day' || n === 'sevenday' || n === 'weekly' || n === 'week') return 'seven_day'
  if (n === 'five_hour' || n === '5_hour' || n === 'fivehour' || n === '5h') return 'five_hour'
  return undefined
}

function readReset(raw: unknown): number | undefined {
  let n: number
  if (typeof raw === 'number') n = raw
  else if (typeof raw === 'string' && raw !== '') n = /^[0-9]+(\.[0-9]+)?$/.test(raw) ? Number(raw) : Date.parse(raw) / 1000
  else return undefined
  if (!Number.isFinite(n) || n <= 0) return undefined
  if (n > 1e12) n = n / 1000
  return Math.floor(n)
}

function readOne(o: unknown): { kind: Kind; win: Win } | undefined {
  if (o === null || typeof o !== 'object') return undefined
  const r = o as Record<string, unknown>
  const kind = windowName(r.kind ?? r.window ?? r.name ?? r.type ?? r.id)
  if (kind === undefined) return undefined
  const p = [r.percentUsed, r.usedPercent, r.percent].find(x => typeof x === 'number' && Number.isFinite(x)) as number | undefined
  const resetsAt = readReset(r.resetsAt ?? r.resets_at)
  if (p === undefined || resetsAt === undefined) return undefined
  return { kind, win: { pct: Math.max(0, Math.min(100, Math.round(p))), resetsAt } }
}

// The two windows out of whatever the engine hands over (a list of entries, or
// an object keyed by window name); anything else, including an empty list (an
// API-key session), is "no figure".
export function readLimits(raw: unknown): Limits {
  const out: Limits = {}
  let items: unknown[] = []
  if (Array.isArray(raw)) items = raw
  else if (raw !== null && typeof raw === 'object') {
    items = Object.entries(raw as Record<string, unknown>).map(([k, v]) =>
      v !== null && typeof v === 'object' ? { kind: k, ...(v as Record<string, unknown>) } : undefined,
    )
  }
  for (const it of items) {
    const one = readOne(it)
    if (one === undefined) continue
    if (one.kind === 'seven_day') out.seven = one.win
    else out.five = one.win
  }
  return out
}

function moved(a: number, b: number): boolean {
  return Math.abs(a - b) > RESET_JITTER_S
}

// Whether a window's figure should be handed to the script now.
export function decide(kind: Kind, w: Win, tried: Tried | undefined, nowMs: number): Decision {
  if (tried === undefined) return { go: 'now' }
  const same =
    kind === 'seven_day'
      ? w.pct === tried.pct && !moved(w.resetsAt, tried.resetsAt)
      : band(w.pct) === band(tried.pct) && !moved(w.resetsAt, tried.resetsAt)
  const wait = EVERY_MS - (nowMs - tried.at)
  const isDue = !(wait > 0 && wait <= EVERY_MS)
  // five-hour (AIO-1259): a crossing or a reset goes at once, the same figure again after 10 minutes
  if (kind === 'five_hour') return !same || isDue ? { go: 'now' } : { go: 'skip' }
  if (same) return { go: 'skip' }
  return isDue ? { go: 'now' } : { go: 'later', waitMs: wait }
}

type State = {
  seven?: Win
  five?: Win
  triedSeven?: Tried
  triedFive?: Tried
  // no spawn before this (ms): a failed try, or a gateway that cannot take it
  holdUntil: number
  running: boolean
  dirty: boolean
  timer: boolean
}

const u: State = { holdUntil: 0, running: false, dirty: false, timer: false }

async function clockMs($: EngineInterface): Promise<number> {
  try {
    const t = Number(await $.clock.now())
    if (Number.isFinite(t) && t > 0) return t < 1e11 ? t * 1000 : t
  } catch {}
  return Date.now()
}

// Hands the figures to the band and asks for a redraw when one moved, so the
// 5-hour figure appears the moment it is read (not at the band's next draw).
function share($: EngineInterface, nowMs: number): void {
  const at = Math.floor(nowMs / 1000)
  const s = sharedState()
  let isMoved = false
  if (u.five !== undefined) {
    const o = s.usage.fiveHour
    isMoved = isMoved || o === undefined || o.pct !== u.five.pct || o.resetsAt !== u.five.resetsAt
    s.usage.fiveHour = { pct: u.five.pct, resetsAt: u.five.resetsAt, at }
  }
  if (u.seven !== undefined) {
    const o = s.usage.sevenDay
    isMoved = isMoved || o === undefined || o.pct !== u.seven.pct || o.resetsAt !== u.seven.resetsAt
    s.usage.sevenDay = { pct: u.seven.pct, resetsAt: u.seven.resetsAt, at }
  }
  if (!isMoved) return
  try {
    $.ui.invalidate('ui.render')
  } catch {}
}

// A failure counted on this computer only (savings/local-counts.tsv, never
// sent). With no bash there is no script to count with: the count waits here
// and goes down with the next run that has one.
const waiting: Record<string, number> = {}

async function count($: EngineInterface, name: string): Promise<void> {
  waiting[name] = (waiting[name] ?? 0) + 1
  await flushCounts($)
}

async function flushCounts($: EngineInterface): Promise<void> {
  for (const name of Object.keys(waiting)) {
    const n = waiting[name] ?? 0
    if (n < 1) continue
    if (name === 'usage_post_no_bash') {
      // Only a later run that has bash can write it.
      if (sharedState().bash === undefined || sharedState().bash === '' || sharedState().isBashMissing) continue
    }
    const r = await runScript($, [scriptPath($.plugin.root, 'commands/aionas-local-count.sh'), name, String(n)])
    if (r.code === 0) waiting[name] = 0
  }
}

async function send($: EngineInterface, kind: Kind, w: Win): Promise<string> {
  const r = await runScript($, [scriptPath($.plugin.root, 'commands/aionas-usage-post.sh'), kind, String(w.pct), String(w.resetsAt)])
  if (r.code === 127) {
    // no bash yet (or none), or the script could not run
    await count($, 'usage_post_no_bash')
    return 'failed'
  }
  if (r.code !== 0) {
    await count($, 'usage_post_failed')
    return 'failed'
  }
  void flushCounts($).catch(() => undefined)
  return r.out.split(/\s+/)[0] ?? ''
}

function later($: EngineInterface, waitMs: number): void {
  if (u.timer) return
  u.timer = true
  try {
    $.clock.after(Math.max(1000, waitMs + 1000), () => {
      u.timer = false
      void pump($)
    })
  } catch {
    u.timer = false
  }
}

// One window: decide, send, remember. Every outcome is a state change (tried,
// holdUntil, a timer).
async function one($: EngineInterface, kind: Kind, w: Win, nowMs: number): Promise<void> {
  const tried = kind === 'seven_day' ? u.triedSeven : u.triedFive
  const d = decide(kind, w, tried, nowMs)
  if (d.go === 'skip') return
  if (d.go === 'later') return later($, d.waitMs)
  const word = await send($, kind, w)
  let next: Tried | undefined
  if (word === 'posted') next = { pct: w.pct, resetsAt: w.resetsAt, at: nowMs }
  // five-hour 'unchanged': a post under 10 minutes old stands (any session's), so look again 10 minutes from now
  else if (word === 'unchanged') next = { pct: w.pct, resetsAt: w.resetsAt, at: kind === 'five_hour' ? nowMs : (tried?.at ?? 0) }
  else if (word === 'throttled') {
    // another session posted just now: look again when the 10 minutes are over
    next = { pct: tried?.pct ?? -1, resetsAt: tried?.resetsAt ?? 0, at: nowMs }
    if (kind === 'seven_day') later($, EVERY_MS)
  } else if (word === 'skipped_busy') u.holdUntil = nowMs + 60_000
  else if (word.startsWith('skipped_')) u.holdUntil = nowMs + MUTE_MS
  else u.holdUntil = nowMs + BACKOFF_MS
  if (next === undefined) return
  if (kind === 'seven_day') u.triedSeven = next
  else u.triedFive = next
}

async function pump($: EngineInterface): Promise<void> {
  if (u.running) {
    u.dirty = true
    return
  }
  u.running = true
  try {
    do {
      u.dirty = false
      const nowMs = await clockMs($)
      if (nowMs < u.holdUntil) continue
      const five = u.five
      const seven = u.seven
      if (seven !== undefined) await one($, 'seven_day', seven, nowMs)
      // a gateway that said no, or a failed try, stops the second window too
      if (nowMs < u.holdUntil) continue
      if (five !== undefined) await one($, 'five_hour', five, nowMs)
    } while (u.dirty)
  } catch {
  } finally {
    u.running = false
  }
}

async function take($: EngineInterface, raw: unknown): Promise<void> {
  const got = readLimits(raw)
  if (got.seven === undefined && got.five === undefined) return
  if (got.seven !== undefined) u.seven = got.seven
  if (got.five !== undefined) u.five = got.five
  share($, await clockMs($))
  await pump($)
}

async function atStart($: EngineInterface): Promise<void> {
  try {
    const r = await $.session.usage()
    await take($, (r as { rateLimits?: unknown } | undefined)?.rateLimits)
  } catch {}
}

// Called by mod.tsx's own session.start hook (the engine allows a plugin one
// unmatched hook per event, and that one is mod.tsx's), after bash is
// resolved. The start-time read used to sit behind { isInteractive: true },
// which no Claude Desktop session satisfies, so Desktop only ever got a figure
// at the first session.measure. Now every start reads it; a headless child
// (no surface and nobody at the prompt) is skipped unless a surface attaches
// within 5 seconds (Desktop attaches just after the start).
export function usageAtStart($: EngineInterface, e: StartLike): void {
  try {
    if (e.surface !== null && e.surface !== undefined) return void atStart($)
    if (e.isInteractive === true) return void atStart($)
    $.clock.after(5000, () => {
      void $.session
        .surfaces()
        .then(list => (list.length > 0 ? atStart($) : undefined))
        .catch(() => undefined)
    })
  } catch {}
}

export function registerUsage(on: On): void {
  // mod.tsx holds the one unmatched session.start hook the engine allows a
  // plugin, so the start-time read is usageAtStart above, called from it. The
  // measurement hook carries a matcher: the rate-limit windows moved.
  on('session.measure', { changed: ['rateLimits'] }, async ($, e, next) => {
    void take($, (e as { rateLimits?: unknown }).rateLimits).catch(() => undefined)
    return next(e)
  })
}
