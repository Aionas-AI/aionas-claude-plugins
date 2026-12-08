// The aionas mod band above the prompt (wave 34, lane P1a: AIO-1150 band
// half, AIO-1146 update marker; before it the wave-24 mod spec §3, §4, §6).
// Imported statically by hooks/mod.tsx; this file only parses the band's
// facts and draws them.
//
// Minimal and justified (Tal, 2026-12-06): ONE line, the brand, one figure
// and "›"; the whole line opens the side panel. Anything else shows only with
// its reason: a method you turned off ("back on"), the higher-effort window,
// What's new once per version, the update marker, and AT MOST ONE alert row
// (the 5-hour window > a cold chat > a big chat), whose reason sits in the
// hover of its action. Every element has a hover text; the hover settings
// live in one place (HOVER). The band stays English (W34-10).
//
// Observe only (W34-3, W34-6): where every method is off for the person or
// the organization, the line shows what Aionas observes (tokens used today on
// this computer, the 5-hour window %, the detected seat), never a saving or a
// potential saving. A figure that is not known is left out, never drawn as 0
// (F10).
//
// Facts come from `aionas-bypass.sh --band` (numbers and names only) and the
// live context from `session.measure`. Nothing here reads a prompt, a reply,
// tool output or the alias credential, and nothing here sends anything.
import type { EngineInterface, RenderChildren, RenderInput } from 'claude-code'

// Every hover setting, in one place (W34-7). delayMs: the wanted wait before
// a card shows. Engine 2.1.330 has no hover delay and no pointer-enter event,
// so today a card shows at once; the value is kept for the day it can.
export const HOVER = { delayMs: 300, maxWidth: 52 } as const

export type Me = { name: string; org: string; role: string; lead: string; computer: string }
export type Savings = {
  kind: 'usd' | 'api_value'
  // AIO-867: since-on is cumulative from the first full day after install;
  // amounts may be negative (regressions net) and are null with no data.
  todayUsd: number | null
  sinceUsd: number | null
  todayTokens: number | null
  sinceTokens: number | null
  sinceDate: string
  couldUsd: number | null
  couldTokens: number | null
  countedDays: number | null
  asOf: number
}
export type MethodFact = {
  id: string
  state: 'on' | 'off'
  isActive: boolean
  isSelfOverride: boolean
  isReleased: boolean
  bypassUntil: number
  isRequestPending: boolean
  firedToday: number
}
// The session's handoff (hooks/stop-handoff.sh writes it, --band reads it):
// armed counts down to `due`; delivered counts down to `coldAt`, when the
// prompt cache this session paid for runs out; ended = the person said done.
export type HandoffFact = {
  status: 'armed' | 'delivered' | 'ended' | undefined
  due: number
  coldAt: number
  hasDoc: boolean
}
export type UpdateFactState = 'none' | 'available' | 'installed' | 'failed'
export type Facts = {
  now: number
  tzOffset: number
  me?: Me
  savings?: Savings
  methods: MethodFact[]
  window: { level: 'xhigh' | 'max' | undefined; until: number; grant: string }
  compactAt: number
  idleMinutes: number
  gatewayHost: string | undefined
  handoff: HandoffFact
  // Wave 34 (P1a): tokens used today on this computer (null: none counted),
  // the seat the plan report found, the 5-hour window from the tap, the
  // running and previous plugin versions, and the update marker's facts.
  todayTokens: number | null
  seat: string | undefined
  usage5h: { pct: number; reset: number } | undefined
  release: { version: string | undefined; prev: string | undefined; seen: string | undefined }
  update: { latest: string | undefined; state: UpdateFactState; hasButton: boolean }
}

// The limit guard's reading (AIO-1083), from `lib/limit-guard.sh state`:
// `limit <level> <source> <pct> <reset>`, names and numbers only. off and
// unmeasured draw nothing (F10: no reading is never a warning).
export type LimitLevel = 'off' | 'unmeasured' | 'ok' | 'warn' | 'suggest' | 'full'
export type LimitFact = { level: LimitLevel; source: 'five_hour' | 'fable_week' | undefined; pct: number; reset: number }
const LIMIT_LEVELS: readonly string[] = ['off', 'unmeasured', 'ok', 'warn', 'suggest', 'full']

export const parseLimit = (out: string): LimitFact | undefined => {
  const p = out.trim().split('\n')[0]?.split('\t') ?? []
  if (p.length !== 5 || p[0] !== 'limit' || !LIMIT_LEVELS.includes(p[1] ?? '')) return undefined
  const source = p[2] === 'five_hour' || p[2] === 'fable_week' ? p[2] : undefined
  const level = p[1] as LimitLevel
  const isMeasured = level === 'ok' || level === 'warn' || level === 'suggest' || level === 'full'
  if (isMeasured && (source === undefined || !/^[0-9]+$/.test(p[3] ?? '') || !/^[0-9]+$/.test(p[4] ?? ''))) return undefined
  return isMeasured ? { level, source, pct: Number(p[3]), reset: Number(p[4]) } : { level, source: undefined, pct: 0, reset: 0 }
}

// At or past the warn line: the band warns, sub-agents run on Sonnet, the
// effort grant is held at high and the model is told once. 90 % and up also
// SUGGESTS /model sonnet; the main model is never changed by the plugin.
export const isGuarding = (l: LimitFact | undefined): l is LimitFact & { source: 'five_hour' | 'fable_week' } =>
  l !== undefined && l.source !== undefined && (l.level === 'warn' || l.level === 'suggest' || l.level === 'full')
export const isSuggesting = (l: LimitFact | undefined): boolean => l !== undefined && (l.level === 'suggest' || l.level === 'full')

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

// The local wall-clock time of an epoch, as this computer shows it.
export const hhmm = (epoch: number, tzOffset: number): string => {
  const d = new Date((epoch + tzOffset) * 1000)
  return `${String(d.getUTCHours()).padStart(2, '0')}:${String(d.getUTCMinutes()).padStart(2, '0')}`
}

// "15:00" today, "Oct 23 15:00" another day, in this computer's time (UTC
// when the offset is not known).
export const resetLabel = (reset: number, now: number, tzOffset: number | undefined): string => {
  const off = tzOffset ?? 0
  const day = (t: number) => Math.floor((t + off) / 86400)
  const d = new Date((reset + off) * 1000)
  const when = day(reset) === day(now) ? hhmm(reset, off) : `${MONTHS[d.getUTCMonth()] ?? ''} ${d.getUTCDate()} ${hhmm(reset, off)}`
  return tzOffset === undefined ? `${when} UTC` : when
}
const limitName = (l: LimitFact): string => (l.source === 'fable_week' ? "Fable's weekly limit" : '5-hour window')

// The one toast at 90 %: a suggestion, never a switch.
export const limitToast = (l: LimitFact, now: number, tzOffset: number | undefined): string =>
  `Your ${limitName(l)} is at ${l.pct}% (resets ${resetLabel(l.reset, now, tzOffset)}). To keep working, you can switch with /model sonnet. Aionas does not change your main model.`

// The one line of context the model gets once per window.
export const limitContext = (l: LimitFact, now: number, tzOffset: number | undefined): string =>
  `Aionas: the person's Claude ${limitName(l)} is at ${l.pct}% and resets at ${resetLabel(l.reset, now, tzOffset)}. Until then sub-agents run on Sonnet and effort stays at high; keep the work focused and avoid long exploratory runs.`

export type Action = { kind: 'bypass' | 'end' | 'xhigh'; method: string }

// The methods' names as the band says them (cache_alert, seat_fit and the
// required cache_guard are never drawn).
export const METHOD_NAMES: Record<string, string> = {
  effort_default: 'medium effort',
  subagent_sonnet: 'sonnet sub-agents',
  handoff: 'handoff',
  unused_services: 'unused tools off',
  write_minimum: 'write minimum',
}

// The seat as the band says it (hooks/plan-report.sh's plan ids).
export const SEAT_LABELS: Record<string, string> = {
  pro: 'Pro',
  max: 'Max',
  max_5x: 'Max 5x',
  max_20x: 'Max 20x',
  team_standard: 'Team standard',
  team_premium: 'Team premium',
  enterprise: 'Enterprise',
}

// The same, for the narrow band (one id per plan id, kept in step by
// tests/unit/plan-report.test.sh against lib/claude-account.sh's _pr_plan).
export const SEAT_SHORT: Record<string, string> = {
  pro: 'Pro',
  max: 'Max',
  max_5x: 'Max 5x',
  max_20x: 'Max 20x',
  team_standard: 'Team',
  team_premium: 'Team+',
  enterprise: 'Ent.',
}

// Below these the band never offers Compact, the panel never offers the
// handoff doc (AIO-1150).
export const COMPACT_MIN = 150_000
export const HANDOFF_DOC_MIN = 100_000

const int = (s: string | undefined): number => (s !== undefined && /^[0-9]+$/.test(s) ? Number(s) : 0)
const name = (s: string | undefined): string => (s === undefined || s === '-' ? '' : s)
const sint = (s: string | undefined): number | null => (s !== undefined && /^-?[0-9]+$/.test(s) ? Number(s) : null)
const amount = (s: string | undefined): number | null => {
  if (s === undefined || s === '-' || s.trim() === '') return null
  const n = Number(s)
  return Number.isFinite(n) ? n : null
}
const VERSION = /^[0-9]+\.[0-9]+\.[0-9]+([-+][A-Za-z0-9.-]{1,24})?$/
const version = (s: string | undefined): string | undefined => (s !== undefined && VERSION.test(s) ? s : undefined)

// The lines of `aionas-bypass.sh --band` -> Facts. Unknown or malformed lines
// are skipped; a missing line leaves its half out (an older script).
export const parseBand = (out: string): Facts => {
  const f: Facts = {
    now: 0,
    tzOffset: 0,
    methods: [],
    window: { level: undefined, until: 0, grant: '-' },
    compactAt: 200000,
    idleMinutes: 55,
    gatewayHost: undefined,
    handoff: { status: undefined, due: 0, coldAt: 0, hasDoc: false },
    todayTokens: null,
    seat: undefined,
    usage5h: undefined,
    release: { version: undefined, prev: undefined, seen: undefined },
    update: { latest: undefined, state: 'none', hasButton: false },
  }
  let armedAt = 0
  for (const line of out.split('\n')) {
    const p = line.split('\t')
    switch (p[0]) {
      case 'clock':
        f.now = int(p[1])
        f.tzOffset = /^-?[0-9]+$/.test(p[2] ?? '') ? Number(p[2]) : 0
        break
      case 'me':
        if (p.length === 6 && name(p[1]) !== '')
          f.me = { name: name(p[1]), org: name(p[2]), role: name(p[3]), lead: name(p[4]), computer: name(p[5]) }
        break
      case 'savings':
        if (p.length === 11 && (p[1] === 'usd' || p[1] === 'api_value'))
          f.savings = {
            kind: p[1],
            todayUsd: amount(p[2]),
            sinceUsd: amount(p[3]),
            todayTokens: sint(p[4]),
            sinceTokens: sint(p[5]),
            sinceDate: /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(p[6] ?? '') ? (p[6] as string) : '',
            couldUsd: amount(p[7]),
            couldTokens: sint(p[8]),
            countedDays: sint(p[9]),
            asOf: int(p[10]),
          }
        break
      case 'method':
        if (p.length === 9 && (p[1] ?? '') in METHOD_NAMES && (p[2] === 'on' || p[2] === 'off'))
          f.methods.push({
            id: p[1] as string,
            state: p[2],
            isActive: p[3] === '1',
            isSelfOverride: p[4] === '1',
            isReleased: p[5] === '1',
            bypassUntil: int(p[6]),
            isRequestPending: p[7] === '1',
            firedToday: int(p[8]),
          })
        break
      case 'window':
        f.window = {
          level: p[1] === 'xhigh' || p[1] === 'max' ? p[1] : undefined,
          until: int(p[2]),
          grant: p[3] ?? '-',
        }
        break
      case 'compact_at':
        if (int(p[1]) > 0) f.compactAt = int(p[1])
        if (int(p[2]) > 0) f.idleMinutes = int(p[2])
        break
      case 'handoff':
        f.handoff = {
          status: p[1] === 'armed' || p[1] === 'delivered' || p[1] === 'ended' ? p[1] : undefined,
          due: int(p[2]),
          coldAt: int(p[3]),
          hasDoc: p[4] === '1',
        }
        armedAt = int(p[5])
        break
      case 'gateway_host':
        f.gatewayHost = p[1] !== undefined && p[1] !== '-' && p[1] !== '' ? p[1].toLowerCase() : undefined
        break
      case 'observe':
        f.todayTokens = /^[0-9]{1,13}$/.test(p[1] ?? '') && Number(p[1]) > 0 ? Number(p[1]) : null
        break
      case 'seat':
        f.seat = (p[1] ?? '') in SEAT_LABELS ? p[1] : undefined
        break
      case 'usage5h':
        f.usage5h = /^[0-9]{1,3}$/.test(p[1] ?? '') && int(p[2]) > 0 ? { pct: Number(p[1]), reset: int(p[2]) } : undefined
        break
      case 'whatsnew':
        f.release = { version: version(p[1]), prev: version(p[2]), seen: version(p[3]) }
        break
      case 'update':
        f.update = {
          latest: version(p[1]),
          state: p[2] === 'available' || p[2] === 'installed' || p[2] === 'failed' ? p[2] : 'none',
          hasButton: p[3] === '1',
        }
        if (f.update.latest === undefined) f.update.state = 'none'
        break
    }
  }
  // A timer of an older version writes no deadline: it is the arm time plus
  // the idle minutes (at most 58, the Stop hook's own bound).
  if (f.handoff.status === 'armed' && f.handoff.due === 0 && armedAt > 0)
    f.handoff.due = armedAt + Math.min(f.idleMinutes * 60, 3480)
  return f
}

// 950 -> "950", 61000 -> "61K", 1400000 -> "1.4M", 1894400000 -> "1.9B".
export const fmtTokens = (n: number): string => {
  if (n < 1000) return String(Math.max(0, Math.round(n)))
  if (n < 999_500) return `${Math.round(n / 1000)}K`
  const m = Math.round(n / 100_000) / 10
  if (m < 1000) return `${String(m)}M`
  return `${String(Math.round(n / 100_000_000) / 10)}B`
}

// Never a negative amount: no saving is drawn as a dash, never "-$".
export const fmtUsd = (v: number | null, approx: '~' | '≈ ' = '~'): string =>
  v === null || v <= 0 ? '—' : `${approx}$${v.toFixed(2)}`

export const mss = (seconds: number): string => {
  const s = Math.max(0, Math.floor(seconds))
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`
}

export const isWindowOpen = (f: Facts): boolean => f.window.level !== undefined && f.window.until > f.now

// Whole minutes left, at least 1 while any time is left.
export const minutesLeft = (until: number, now: number): number => Math.max(1, Math.ceil((until - now) / 60))

// What the handoff row shows (AIO-874): counting down to the doc, counting
// down to cold, or cold with the doc ready; nothing otherwise.
export type HandoffView = 'due' | 'warm' | 'cold' | undefined
export const handoffView = (f: Facts): HandoffView => {
  const h = f.handoff
  if (h.status === 'armed' && h.due > f.now) return 'due'
  if (h.status !== 'delivered' || !h.hasDoc) return undefined
  return h.coldAt > f.now ? 'warm' : 'cold'
}
// The band reads its facts again every 15 s while a countdown runs.
export const isCounting = (f: Facts): boolean => isWindowOpen(f) || handoffView(f) === 'due' || handoffView(f) === 'warm'

// gateway when ANTHROPIC_BASE_URL's host is the enrolled gateway's (§4.3).
export const routeOf = (baseUrl: string | undefined, gatewayHost: string | undefined): 'gateway' | 'subscription' => {
  if (baseUrl === undefined || baseUrl.trim() === '' || gatewayHost === undefined) return 'subscription'
  const plain = (h: string): string => h.toLowerCase().replace(/:(443|80)$/, '')
  try {
    return plain(new URL(baseUrl.trim()).host) === plain(gatewayHost) ? 'gateway' : 'subscription'
  } catch {
    return 'subscription'
  }
}

// Observe only (W34-3, W34-6): no method is on for this person (every one off
// by the organization, or released). A method the person turned off for a
// while is still on: the band says "off by you" for it.
export const isObserveOnly = (f: Facts): boolean => f.methods.every(m => m.state === 'off')

export const dayLabel = (iso: string): string => {
  const m = /^[0-9]{4}-([0-9]{2})-([0-9]{2})$/.exec(iso)
  return m === null ? '' : `${Number(m[2])} ${MONTHS[Number(m[1]) - 1] ?? ''}`
}
// A saving is measured when it is above zero: tokens for a subscription (API
// value), dollars otherwise. Zero, a regression or no data is "no saving
// yet", never "saved 0" and never a negative number.
export const isSaved = (s: Savings): boolean =>
  s.kind === 'api_value' ? s.sinceTokens !== null && s.sinceTokens > 0 : s.sinceUsd !== null && s.sinceUsd > 0

export type Tier = 'wide' | 'mid' | 'narrow'
// The band fits the column it is drawn in (bodyColumns, in cells).
export const tierOf = (columns: number): Tier => (columns >= 72 ? 'wide' : columns >= 46 ? 'mid' : 'narrow')

// The release notes of one version (lib/changelog.sh through
// commands/aionas-update.sh --notes): English items, Hebrew items when the
// CHANGELOG has them (the band shows English).
export type Notes = { version: string; items: string[]; he: string[] }
export const parseNotes = (out: string): Notes | undefined => {
  let v: string | undefined
  const items: string[] = []
  const he: string[] = []
  for (const line of out.split('\n')) {
    const p = line.split('\t')
    if (p[0] === 'version') v = version(p[1])
    else if (p[0] === 'item' && (p[1] ?? '') !== '') items.push(p[1] as string)
    else if (p[0] === 'he' && (p[1] ?? '') !== '') he.push(p[1] as string)
  }
  return v === undefined ? undefined : { version: v, items, he }
}

export type UpdateView = {
  latest: string
  state: 'available' | 'updating' | 'installed' | 'failed'
  hasButton: boolean
  notes: Notes | undefined
}
export type WhatsNewView = { version: string; isOpen: boolean; notes: Notes | undefined }

// Every text the band shows and every hover text, in one place. The exact
// first-day copy is Tal's (KICKOFF open item); drafts here.
export const STRINGS = {
  noSaving: 'no saving yet',
  offByOrg: { wide: 'savings off by your organization', mid: 'savings off by your organization', narrow: 'observing' },
  brandTip: (who: string) => `Aionas on this computer (${who}). Press anywhere on this line to open the panel.`,
  openTip: 'Open the panel: your numbers, this chat, recommendations and the methods.',
  noSavingTip: 'Nothing saved yet: the first figure shows after the first full day with the savings methods on.',
  offByOrgTip: 'Your organization has the savings methods off: Aionas only observes, and nothing on this computer is changed.',
  todayTip:
    'Tokens Claude Code used today on this computer, counted from your sessions here. Aionas only observes here: nothing on this computer is changed.',
  fiveHourTip: (pct: number, reset: string) => `How much of your Claude plan's 5-hour window is used: ${pct}%. It resets at ${reset}.`,
  seatTip: 'Your Claude seat, read from the Claude sign-in on this computer. It sets the size of your 5-hour and weekly windows.',
  whatsNew: (v: string, t: Tier) => (t === 'narrow' ? ' new' : t === 'mid' ? ` ${v}: what's new` : ` new look in ${v} · see what changed`),
  whatsNewTip: (v: string) => `Version ${v} arrived on this computer. Press to see what changed. It shows once.`,
  whatsNewHead: (v: string) => `What's new in ${v}`,
  whatsNewNone: (v: string) => `Version ${v} is installed. Its notes are in the plugin's CHANGELOG.`,
  gotIt: 'Got it',
  offByYou: (n: string, until: string, t: Tier) => (t === 'narrow' ? `${n} off` : until === '' ? `${n} off by you` : `${n} off by you until ${until}`),
  offByYouTip: (n: string, until: string) =>
    until === '' ? `You turned ${n} off. It stays off until you turn it back on.` : `You turned ${n} off. It turns back on by itself at ${until}.`,
  backOn: 'back on',
  backOnTip: (n: string) => `Turns ${n} back on now.`,
  pending: (n: string, t: Tier) => (t === 'narrow' ? `${n} asked` : `${n} off · request pending`),
  pendingTip: (n: string) => `You asked for ${n} to be off. Your org admin or lead decides; it applies from your next session once approved.`,
  window: (left: string, t: Tier) => (t === 'narrow' ? `xhigh ${left}` : `higher effort allowed · ${left} left`),
  windowTip: 'Sessions you open before the timer ends may go up to xhigh or max with /effort.',
  updateAvailable: (v: string, t: Tier) => (t === 'narrow' ? v : `Update available · ${v}`),
  updateButton: 'Update ›',
  updateTip: (v: string) => `Version ${v} is ready. Press Update to install it; the current version keeps working.`,
  updating: 'Updating…',
  updatingTip: (v: string) => `Installing ${v} with Claude Code. The current version keeps working meanwhile.`,
  installed: (v: string, t: Tier) => (t === 'wide' ? `${v} installed · restart Claude to use it` : 'restart to apply'),
  installedTip: (v: string) => `${v} is installed. It starts working the next time you open Claude.`,
  failed: (t: Tier) => (t === 'narrow' ? 'update failed' : 'update failed · this version keeps working'),
  failedTip: 'The update did not finish. This version keeps working; press Update to try again.',
  compactTip: (n: number) =>
    `Every turn re-reads all ${fmtTokens(n)} tokens of this chat. Compacting brings it to about 40K, so each next turn is about ${fmtTokens(Math.max(0, n - 40_000))} lighter.`,
  bigChatTip: (n: number) => `This chat is ${fmtTokens(n)} tokens long, and every turn sends all of it again. Shown from 150K.`,
  newChatTip: (n: string) =>
    `Opens a new conversation from the handoff doc already written for this chat: it starts from about 3K tokens. Going on here re-reads all ${n}. This chat is kept, so you can come back to it.`,
  coldTip: (m: number, n: string) => `This chat has been idle for ${m} minutes, so its cache expired. The next message pays to read all ${n} again.`,
  sonnetTip: (l: LimitFact, reset: string) =>
    l.source === 'fable_week'
      ? `Fable's weekly limit is at ${l.pct}% and resets ${reset}. Sonnet does not count against it, so you can keep working until then. Aionas never changes your model by itself.`
      : `Your 5-hour window is at ${l.pct}% and resets at ${reset}. Sonnet uses less of it, so you can keep working until then. Aionas never changes your model by itself.`,
  limitTip: (l: LimitFact, reset: string) =>
    `Your Claude ${limitName(l)} is ${l.pct}% used. It resets ${l.source === 'fable_week' ? '' : 'at '}${reset}. Sub-agents run on Sonnet until then. Aionas shows this from 80%.`,
  sonnetToast: 'To switch, type /model sonnet. Aionas never changes your model by itself.',
  handoffDue: (m: number, t: Tier) => (t === 'narrow' ? `◷ doc in ${m} min` : `◷ handoff doc in ${m} min if idle`),
  handoffDueTip: 'A long chat left idle gets a handoff doc, so you can go on in a new chat. "Done" writes none for this chat; a new message here takes it back.',
  handoffDone: 'Done with this chat',
  handoffDoneTip: 'Writes no handoff doc for this session. A new message here takes it back.',
  handoffWarm: (m: number, t: Tier) => (t === 'narrow' ? `◷ cold in ${m} min` : `◷ handoff doc written · cold in ${m} min`),
  handoffWarmTip: 'The handoff doc for this chat is written. When the chat goes cold, the band offers a new chat that starts from it.',
} as const

const cells = (s: string): number => [...s].length

// The words of `text` in lines of at most `width` cells.
export const wrapLines = (text: string, width: number): string[] => {
  const out: string[] = []
  let cur = ''
  for (const word of text.split(' ')) {
    if (cur !== '' && cells(cur) + 1 + cells(word) > width) {
      out.push(cur)
      cur = word
    } else cur = cur === '' ? word : `${cur} ${word}`
  }
  if (cur !== '') out.push(cur)
  return out
}

// What /compact or the handoff did, from the band's own context readings
// before and after it (never from Claude Code's transcript text). `after` is
// undefined when this session cannot see the new conversation's size (the
// desktop app opens it as a session of its own).
export type ActionResult = { kind: 'compact' | 'handoff'; before: number; after: number | undefined }

// One plain line per action, drawn once; it is not part of "saved since
// install" and carries no dollar figure.
export const actionLine = (a: ActionResult): string | undefined => {
  if (a.after === undefined) {
    return a.kind === 'handoff' && a.before > 0
      ? `Continued in a new conversation: it starts without this chat's ${fmtTokens(a.before)} tokens.`
      : undefined
  }
  if (a.before <= a.after) return undefined
  const head = a.kind === 'compact' ? 'Compacted' : 'New conversation'
  return `${head}: ${fmtTokens(a.before)} → ${fmtTokens(a.after)} tokens, about ${fmtTokens(a.before - a.after)} fewer tokens on each next turn`
}

export type View = {
  facts: Facts
  route: 'gateway' | 'subscription'
  isWorking: boolean
  columns: number
  sessionLevel: string | undefined
  isGranted: boolean
  contextTokens: number
  contextWindow: number
  // AIO-1022: a /compact the band started is pending (a dim "Compacting…").
  isCompacting: boolean
  // AIO-1023: what the last action taken from the band did (undefined: none).
  action: ActionResult | undefined
  // AIO-1083: the limit guard's reading (undefined: none read).
  limit?: LimitFact | undefined
  // The 5-hour window to show in observe only (the mod's own reading, else
  // the tap's); undefined when not known.
  fiveHour?: { pct: number; reset: number } | undefined
  whatsNew?: WhatsNewView | undefined
  update?: UpdateView | undefined
}

export type Handlers = {
  open: () => void
  end: (method: string) => void
  compact: () => void
  done: () => void
  newChat: () => void
  sonnet: () => void
  update: () => void
  whatsNew: () => void
  gotIt: () => void
}

// The one alert row (AIO-1150): limit > cold > big chat; then, quieter, the
// handoff countdowns. At most one is ever drawn.
export type AlertKind = 'limit' | 'cold' | 'big' | 'due' | 'warm'
export const pickAlert = (v: View): AlertKind | undefined => {
  const f = v.facts
  const handoff = f.methods.find(m => m.id === 'handoff')
  const hv = handoff?.isActive === true ? handoffView(f) : undefined
  if (isGuarding(v.limit)) return 'limit'
  if (hv === 'cold') return 'cold'
  if (v.contextTokens >= COMPACT_MIN) return 'big'
  if (hv === 'due') return 'due'
  if (hv === 'warm') return 'warm'
  return undefined
}

// The first method the person turned off for a while (or asked to), shown
// with its way back.
const deviationOf = (f: Facts): MethodFact | undefined =>
  f.methods.find(m => m.state === 'on' && !m.isReleased && !m.isActive) ??
  f.methods.find(m => m.state === 'on' && m.isActive && m.isRequestPending)

// The band's tree for the terminal and the desktop (one tree; the desktop
// draws it with its own buttons and type sizes). No preview, no sample data:
// every state comes from the facts.
export function drawBand($: EngineInterface, e: RenderInput<'AbovePrompt', 'terminal' | 'desktop'>, v: View, on: Handlers) {
  const { Box, Text, Button } = $.ui.resolve(e)
  const f = v.facts
  const tier = tierOf(v.columns)
  const isTerminal = e.surface === 'terminal'
  const gap = tier === 'narrow' ? 1 : 2
  const cardWidth = Math.max(20, Math.min(HOVER.maxWidth, v.columns - 2))

  // Hover info on every element: a card above it on the desktop (absolute,
  // moves nothing), a row under the band on the terminal (revealed through
  // the element's hover scope; the terminal clips the band to its own rows).
  const termTips: RenderChildren[] = []
  const tipCard = (key: string, lines: string[]) => (
    <Box
      position="absolute"
      top={-(lines.length + 2)}
      left={0}
      width={cardWidth}
      display="none"
      hover={{ display: 'flex' }}
      flexDirection="column"
      borderStyle="round"
      borderDimColor
      backgroundColor="surface-1"
      paddingX={1}
    >
      {lines.map((l, i) => (
        <Text key={`${key}-tl-${i}`}>{l}</Text>
      ))}
    </Box>
  )
  const hoverPart = (key: string, child: RenderChildren, tip: string | string[], onPress?: () => void) => {
    const scope = `aionas-tip-${key}`
    const lines = typeof tip === 'string' ? wrapLines(tip, cardWidth - 4) : tip.flatMap(t => wrapLines(t, cardWidth - 4))
    if (isTerminal) {
      termTips.push(
        <Box key={scope} flexDirection="column" display="none" hover={{ scope, display: 'flex' }}>
          {(typeof tip === 'string' ? [tip] : tip).map((t, i) => (
            <Text key={`${scope}-${i}`} dimColor>
              {t}
            </Text>
          ))}
        </Box>,
      )
    }
    return (
      <Box key={`${key}-hover`} hover={isTerminal ? { scope } : undefined}>
        {onPress !== undefined ? (
          <Button key={key} plain onPress={onPress}>
            {child}
          </Button>
        ) : (
          child
        )}
        {!isTerminal && tipCard(key, lines)}
      </Box>
    )
  }

  // The line: every part opens the panel and has its own hover.
  const open = on.open
  const who = [f.me?.name, f.me?.org, `via ${v.route}`].filter((x): x is string => x !== undefined && x !== '').join(' · ')
  const parts: RenderChildren[] = [
    hoverPart(
      'aionas-brand',
      <Text color="claude" weight="bold">
        aionas
      </Text>,
      STRINGS.brandTip(who),
      open,
    ),
  ]
  if (isObserveOnly(f)) {
    const known: RenderChildren[] = []
    if (f.todayTokens !== null)
      known.push(
        hoverPart(
          'aionas-today',
          <Text>
            <Text weight="semibold">{fmtTokens(f.todayTokens)}</Text>
            <Text dimColor>{tier === 'narrow' ? ' today' : ' tokens today'}</Text>
          </Text>,
          STRINGS.todayTip,
          open,
        ),
      )
    if (v.fiveHour !== undefined)
      known.push(
        hoverPart(
          'aionas-5h',
          <Text>{tier === 'wide' ? `5-hour ${v.fiveHour.pct}%` : `5h ${v.fiveHour.pct}%`}</Text>,
          STRINGS.fiveHourTip(v.fiveHour.pct, resetLabel(v.fiveHour.reset, f.now, f.tzOffset)),
          open,
        ),
      )
    // The seat shows in every tier (Claude Desktop is narrow); the narrow one
    // says it short ("Team std", "Team prem") so the line stays tidy.
    if (f.seat !== undefined)
      known.push(hoverPart('aionas-seat', <Text dimColor>{(tier === 'narrow' ? SEAT_SHORT[f.seat] : SEAT_LABELS[f.seat]) ?? ''}</Text>, STRINGS.seatTip, open))
    if (known.length === 0) known.push(hoverPart('aionas-off-org', <Text dimColor>{STRINGS.offByOrg[tier]}</Text>, STRINGS.offByOrgTip, open))
    parts.push(...known)
  } else if (f.savings !== undefined) {
    const s = f.savings
    if (!isSaved(s)) {
      parts.push(hoverPart('aionas-first', <Text dimColor>{STRINGS.noSaving}</Text>, STRINGS.noSavingTip, open))
    } else {
      const fig = s.kind === 'api_value' ? (s.sinceTokens === null ? '—' : `${fmtTokens(s.sinceTokens)}${tier === 'narrow' ? '' : ' tokens'}`) : fmtUsd(s.sinceUsd)
      const since = dayLabel(s.sinceDate)
      const updated = s.asOf > 0 ? `, updated ${hhmm(s.asOf, f.tzOffset)}` : ''
      const tip =
        s.kind === 'api_value'
          ? `Tokens the savings methods saved${since === '' ? '' : ` since ${since}`}, on all your computers${s.sinceUsd !== null && s.sinceUsd > 0 ? `: about $${s.sinceUsd.toFixed(2)} at API prices` : ''}. An estimate, net of anything that got worse${updated}. On a subscription it is not money you were charged.`
          : `What the savings methods saved${since === '' ? '' : ` since ${since}`}, on all your computers. An estimate, net of anything that got worse${updated}.`
      parts.push(
        hoverPart(
          'aionas-saved',
          tier === 'narrow' ? (
            <Text>
              <Text color="success" weight="semibold">
                {fig}
              </Text>
              <Text dimColor> saved</Text>
            </Text>
          ) : (
            <Text>
              <Text dimColor>saved </Text>
              <Text color="success" weight="semibold">
                {fig}
              </Text>
              {tier === 'wide' && since !== '' && <Text dimColor> since {since}</Text>}
            </Text>
          ),
          tip,
          open,
        ),
      )
    }
  }
  if (v.whatsNew !== undefined)
    parts.push(
      hoverPart(
        'aionas-whatsnew',
        <Text>
          <Text color="claude">✦</Text>
          <Text dimColor>{STRINGS.whatsNew(v.whatsNew.version, tier)}</Text>
        </Text>,
        STRINGS.whatsNewTip(v.whatsNew.version),
        on.whatsNew,
      ),
    )
  parts.push(hoverPart('aionas-open', <Text dimColor>›</Text>, STRINGS.openTip, open))

  // A method you turned off: named, with why it is off and the way back.
  const extras: RenderChildren[] = []
  const dev = deviationOf(f)
  if (dev !== undefined) {
    const n = METHOD_NAMES[dev.id] ?? dev.id
    if (!dev.isActive) {
      const until = dev.bypassUntil > 0 ? hhmm(dev.bypassUntil, f.tzOffset) : ''
      extras.push(
        hoverPart(
          'aionas-off',
          <Text>
            <Text color="warning">○ </Text>
            <Text dimColor>{STRINGS.offByYou(n, until, tier)}</Text>
          </Text>,
          STRINGS.offByYouTip(n, until),
        ),
      )
      // Effort is never ended from the band: the window is its way up.
      if (dev.id !== 'effort_default') extras.push(hoverPart('aionas-back-on', <Text dimColor>{STRINGS.backOn}</Text>, STRINGS.backOnTip(n), () => on.end(dev.id)))
    } else {
      extras.push(hoverPart('aionas-pending', <Text color="warning">◌ {STRINGS.pending(n, tier)}</Text>, STRINGS.pendingTip(n)))
    }
  }
  if (isWindowOpen(f))
    extras.push(
      hoverPart(
        'aionas-window',
        <Text color="merged" weight="semibold">
          ◆ {STRINGS.window(mss(f.window.until - f.now), tier)}
        </Text>,
        STRINGS.windowTip,
      ),
    )

  // The update (AIO-1146): what it brings is the reason to press; the
  // release notes are the hover of the marker. The button shows only where
  // the self-check passed on this computer.
  const u = v.update
  let upd: RenderChildren
  if (u !== undefined) {
    const notes = u.notes !== undefined && u.notes.version === u.latest && u.notes.items.length > 0
      ? [STRINGS.whatsNewHead(u.latest), ...u.notes.items.slice(0, 4).map(i => `• ${i}`)]
      : [STRINGS.updateTip(u.latest)]
    if (u.state === 'available' || u.state === 'failed') {
      upd = (
        <Box key="aionas-update-row" flexDirection="row" columnGap={1}>
          {u.state === 'failed'
            ? hoverPart('aionas-update-failed', <Text color="warning">{STRINGS.failed(tier)}</Text>, STRINGS.failedTip)
            : hoverPart('aionas-update-what', <Text dimColor>{STRINGS.updateAvailable(u.latest, tier)}</Text>, notes)}
          {u.hasButton && hoverPart('aionas-update', <Text>{STRINGS.updateButton}</Text>, notes, on.update)}
        </Box>
      )
    } else if (u.state === 'updating') {
      upd = hoverPart('aionas-updating', <Text dimColor>{STRINGS.updating}</Text>, STRINGS.updatingTip(u.latest))
    } else {
      upd = hoverPart(
        'aionas-update-done',
        <Text>
          <Text color="success">✓ </Text>
          <Text dimColor>{STRINGS.installed(u.latest, tier)}</Text>
        </Text>,
        STRINGS.installedTip(u.latest),
      )
    }
  }

  const rows: RenderChildren[] = [
    <Box key="aionas-header" flexDirection="row" justifyContent="space-between" columnGap={gap} flexWrap="wrap">
      <Box key="aionas-left" flexDirection="row" columnGap={gap} flexWrap="wrap">
        <Box key="aionas-line" flexDirection="row" columnGap={gap === 2 ? 2 : 1} flexWrap="wrap">
          {parts}
        </Box>
        {extras}
      </Box>
      {upd}
    </Box>,
  ]

  // What's new, once per version (AIO-1150): the notes of the running
  // version from its CHANGELOG; "Got it" hides it until the next version.
  const wn = v.whatsNew
  if (wn !== undefined && wn.isOpen) {
    const items = wn.notes !== undefined && wn.notes.version === wn.version ? wn.notes.items : []
    rows.push(
      <Box key="aionas-whatsnew-card" flexDirection="column" borderStyle="round" borderDimColor paddingX={1}>
        <Text key="aionas-whatsnew-head" weight="semibold">
          {STRINGS.whatsNewHead(wn.version)}
        </Text>
        {items.length === 0 ? (
          <Text key="aionas-whatsnew-none" dimColor>
            {STRINGS.whatsNewNone(wn.version)}
          </Text>
        ) : (
          items.map((it, i) => (
            <Text key={`aionas-whatsnew-item-${i}`} dimColor>
              • {it}
            </Text>
          ))
        )}
        <Button key="aionas-got-it" plain onPress={on.gotIt}>
          {STRINGS.gotIt}
        </Button>
      </Box>,
    )
  }

  // One alert at most, on one short line: what (amber) and the action (a
  // plain text button with ›); the reason is the action's hover.
  const pick = (wide: string, mid: string, narrow: string): string => (tier === 'wide' ? wide : tier === 'mid' ? mid : narrow)
  const alertRow = (head: string, headTip: string, tone: 'warning' | 'dim', action?: { key: string; label: string; tip: string; press: () => void }) => (
    <Box key="aionas-alert" flexDirection="row" columnGap={gap} flexWrap="wrap">
      {hoverPart('aionas-alert-head', tone === 'warning' ? <Text color="warning">{head}</Text> : <Text dimColor>{head}</Text>, headTip)}
      {action !== undefined && hoverPart(action.key, <Text>{`${action.label} ›`}</Text>, action.tip, action.press)}
    </Box>
  )
  const n = v.contextTokens
  const nText = n > 0 ? fmtTokens(n) : 'of it'
  const alert = pickAlert(v)
  if (alert === 'limit' && isGuarding(v.limit)) {
    const l = v.limit
    const reset = resetLabel(l.reset, f.now, f.tzOffset)
    const head =
      l.source === 'fable_week'
        ? pick(`▲ Fable weekly ${l.pct}% · resets ${reset}`, `▲ Fable weekly ${l.pct}%`, `▲ ${l.pct}%`)
        : pick(`▲ 5-hour window ${l.pct}% · resets ${reset}`, `▲ 5h window ${l.pct}%`, `▲ ${l.pct}%`)
    rows.push(alertRow(head, STRINGS.limitTip(l, reset), 'warning', { key: 'aionas-sonnet', label: tier === 'wide' ? 'Switch to Sonnet' : 'Sonnet', tip: STRINGS.sonnetTip(l, reset), press: on.sonnet }))
  } else if (alert === 'cold') {
    const m = Math.max(1, Math.floor((f.now - f.handoff.coldAt) / 60))
    rows.push(alertRow(pick(`◷ cold for ${m} min`, `◷ cold ${m} min`, '◷ cold'), STRINGS.coldTip(m, nText), 'warning', { key: 'aionas-new-chat', label: 'New chat', tip: STRINGS.newChatTip(nText), press: on.newChat }))
  } else if (alert === 'big') {
    const head = pick(`▲ ${fmtTokens(n)} in this chat`, `▲ ${fmtTokens(n)} chat`, `▲ ${fmtTokens(n)}`)
    if (v.isCompacting) {
      rows.push(
        <Box key="aionas-alert" flexDirection="row" columnGap={gap}>
          {hoverPart('aionas-alert-head', <Text color="warning">{head}</Text>, STRINGS.bigChatTip(n))}
          <Text key="aionas-compacting" dimColor>
            Compacting…
          </Text>
        </Box>,
      )
    } else {
      rows.push(alertRow(head, STRINGS.bigChatTip(n), 'warning', v.isWorking ? undefined : { key: 'aionas-compact', label: 'Compact', tip: STRINGS.compactTip(n), press: on.compact }))
    }
  } else if (alert === 'due') {
    rows.push(alertRow(STRINGS.handoffDue(minutesLeft(f.handoff.due, f.now), tier), STRINGS.handoffDueTip, 'dim', { key: 'aionas-handoff-done', label: STRINGS.handoffDone, tip: STRINGS.handoffDoneTip, press: on.done }))
  } else if (alert === 'warm') {
    rows.push(alertRow(STRINGS.handoffWarm(minutesLeft(f.handoff.coldAt, f.now), tier), STRINGS.handoffWarmTip, 'dim'))
  }

  const doneLine = v.action === undefined ? undefined : actionLine(v.action)
  if (doneLine !== undefined) {
    rows.push(
      <Box key="aionas-action" flexDirection="row" flexWrap="wrap" columnGap={1}>
        <Text color="success">✓</Text>
        <Text key="aionas-action-text">{doneLine}</Text>
      </Box>,
    )
  }
  if (termTips.length > 0)
    rows.push(
      <Box key="aionas-tips" flexDirection="column">
        {termTips}
      </Box>,
    )

  return (
    <Box key="aionas-band" flexDirection="column">
      {rows}
    </Box>
  )
}

// What the band says where Git Bash was not found (AIO-905): the scripts that
// feed the band cannot run, so it draws this one plain line instead of nothing.
export const NO_GIT_BASH = 'Aionas: Git Bash not found on this computer; savings methods are off'

export function drawNotice($: EngineInterface, e: RenderInput<'AbovePrompt', 'terminal' | 'desktop'>, text: string) {
  const { Box, Text } = $.ui.resolve(e)
  return (
    <Box key="aionas-band" flexDirection="column">
      <Box key="aionas-line" flexDirection="row">
        <Text dimColor>{text}</Text>
      </Box>
    </Box>
  )
}
