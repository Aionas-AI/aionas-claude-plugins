// aionas-savings: the side panel (AIO-1150 panel half, AIO-1147 plugin half;
// wave 34, lane P1b). Pressing the band opens it (the band is hooks/band.tsx,
// lane P1a: `$.ui.open({ id: PANE_ID })`).
//
// What it shows, top to bottom (the approved design preview, real facts only):
//   English | עברית switch (English default; the panel only, RTL in Hebrew;
//     the band stays English, W34-10)
//   What's new in <version> (once per version, "Got it"; the band's marker
//     and the seen version are lane P1a's)
//   the saving figure, or "Observing only" when no method is on (W34-6)
//   This chat: Compact at 150K tokens or more, Write handoff doc at 100K or
//     more, Continue in a new chat when cold; each with its reason first
//   For you: the gateway's recommendations as the server wrote them (W34-5:
//     fixed templates, no model text), up to 3, or "No recommendations yet";
//     gain in tokens/week (subscription) or USD/week (API key), W34-12
//   the methods, with the toggles the person may use (none when the
//     organization turned a method off); effort: "allow xhigh 10 min"
//   Ask about your usage (hooks/ask.ts)
//   Optimize (AIO-1169, AIO-1160 folded in, wave 34.1): the "Context at the
//     start of every chat" card and one Optimize action per section the
//     gateway serves a prompt for (ids and versions in the policy answer,
//     never the text); nothing without savings_prompts or without a gateway.
//     Pressing one asks the gateway for the text (commands/aionas-prompt-use.sh,
//     which records the use) and opens it; the plugin holds no prompt text.
//   footer: who, plan/route, versions, policy sync time, and "Send a note to
//     support" with the visible list of everything sent with it (W34-10)
//
// Data: commands/aionas-panel.sh (numbers, names, versions, the cached
// recommendations; it reads files, never the network, while the panel draws)
// and the chat's size from $.session.usage(). Writes nothing itself: actions run
// the plugin's scripts (shared.ts runScript, argument vector, no shell).
//
// Engine guard: everything newer than 2.1.299 ($.state, $.session.usage,
// $.model.complete) runs inside try/catch (the engine refuses a typeof probe
// of $), and mod.tsx
// registers this module inside try/catch, so an older engine keeps the 0.7.0
// band, effort grant, handoff and limit guard.
//
// Privacy: no $.http, no $.fs, no transcript; the support note travels in the
// environment of one script run and is never written by the mod (the draft is
// the engine's session state).
import type { EngineInterface, On, RenderChildren, RenderInput } from 'claude-code'
import type { PanelLang } from '../types'
import { ASK_SYSTEM, askModel } from './ask.ts'
import { STRINGS } from './panel-strings.ts'
import type { Strings } from './panel-strings.ts'
import { PANE_ID, runScript, scriptPath, sharedState } from './shared.ts'

// The "This chat" thresholds (AIO-1150): Write handoff doc from 100K tokens,
// Compact from 150K; compacting brings a chat to about 40K.
export const HANDOFF_AT = 100_000
export const COMPACT_AT = 150_000
export const COMPACT_TO = 40_000
// Facts are read again when older than this while the panel draws.
const FACTS_MAX_AGE_MS = 30_000
// Under this many cells the method rows stack (a narrow or docked pane).
const NARROW_COLUMNS = 44
// The closed list of method_on:<id> actions the gateway may send (WIRE CONTRACT G2a).
const CARD_METHODS = ['handoff', 'subagent_sonnet', 'unused_services', 'effort_default']
const BAND_METHODS = ['effort_default', 'subagent_sonnet', 'handoff', 'unused_services', 'write_minimum']
const MAX_CARDS = 3
// The side-panel sections a savings prompt may belong to (the "section" of a
// gateway prompt entry); any other section id is ignored. start_context is
// the "Context at the start of every chat" card, drawn only with its entry.
export const PROMPT_SECTIONS = ['start_context', 'this_chat', 'for_you', 'methods'] as const
export type PromptSection = (typeof PROMPT_SECTIONS)[number]

const LANG_REF = { plugin: 'aionas-savings', key: 'panelLang' } as const
const SEEN_REF = { plugin: 'aionas-savings', key: 'whatsNewSeenVersion' } as const
const DRAFT_REF = { plugin: 'aionas-savings', key: 'noteDraft' } as const

export type PMethod = {
  id: string
  state: 'on' | 'off'
  active: boolean
  selfOverride: boolean
  released: boolean
  until: number
  pending: boolean
}
export type PCard = {
  id: string
  kind: string
  title: string
  body: string
  gainUnit: 'tokens_per_week' | 'usd_per_week' | undefined
  gainValue: number | undefined
  action: string | undefined
}
export type PInsights = { days: number | undefined; cards: PCard[] }
export type PPrompt = { section: PromptSection; id: string; version: string }
export type PanelFacts = {
  now: number
  tz: number
  plugin: string | undefined
  // the version whose What's new was seen, from the file the script keeps
  seen: string | undefined
  claudeCode: string | undefined
  me: { name: string; org: string; role: string; computer: string } | undefined
  savings: { kind: 'usd' | 'api_value'; sinceUsd: number | undefined; sinceTokens: number | undefined; sinceDate: string | undefined; asOf: number } | undefined
  methods: PMethod[]
  handoff: { status: string | undefined; coldAt: number; hasDoc: boolean }
  synced: number
  update: string | undefined
  gatewayHost: string | undefined
  lang: PanelLang
  caps: { supportNote: boolean; insights: boolean; prompts: boolean }
  // one per section at most, only while the gateway lists savings_prompts
  prompts: PPrompt[]
  suppress: string[]
  whatsNew: string[]
  insights: PInsights | undefined
}

type Turn = { q: string; a: string | undefined; reason: string | undefined; meta: { model: string; ms: number; inTokens: number; outTokens: number } | undefined; sent: string; isPending: boolean }
type NoteState = 'closed' | 'open' | 'sending' | 'sent' | 'error' | 'invalid' | 'unavailable'

// ---------------------------------------------------------------- parsing

const isUint = (s: string | undefined): boolean => s !== undefined && /^[0-9]{1,15}$/.test(s)
const num = (s: string | undefined): number | undefined => (s !== undefined && /^-?[0-9]+(\.[0-9]+)?$/.test(s) ? Number(s) : undefined)
const dash = (s: string | undefined): string | undefined => (s === undefined || s === '' || s === '-' ? undefined : s)
const isVersion = (s: string | undefined): boolean => s !== undefined && /^v?[0-9]+(\.[0-9]+){1,3}([-+][A-Za-z0-9.-]{1,24})?$/.test(s)

// Control characters out (a server string is drawn as text, never markup).
export const clean = (s: string, max: number): string =>
  s
    .replace(/[\u0000-\u001f\u007f-\u009f]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, max)

const CARD_ID = /^[a-z][a-z0-9_.:-]{0,63}$/
const PROMPT_ID = /^[a-z0-9][a-z0-9_.-]{0,63}$/

// The cached GET /enroll/v1/savings/insights answer -> at most 3 cards, in
// the server's order, without the ones held back on this computer. Unknown
// fields are ignored; a card without an id, a title or a body is skipped.
export function parseInsights(json: string, suppress: string[]): PInsights | undefined {
  let doc: unknown
  try {
    doc = JSON.parse(json)
  } catch {
    return undefined
  }
  if (doc === null || typeof doc !== 'object') return undefined
  const d = doc as Record<string, unknown>
  if (d.schema !== 1 || !Array.isArray(d.recommendations)) return undefined
  const w = d.window as Record<string, unknown> | null | undefined
  const days = w !== null && typeof w === 'object' && typeof w.days === 'number' && w.days > 0 && w.days < 100 ? Math.round(w.days) : undefined
  const cards: PCard[] = []
  for (const raw of d.recommendations as unknown[]) {
    if (cards.length >= MAX_CARDS) break
    if (raw === null || typeof raw !== 'object') continue
    const r = raw as Record<string, unknown>
    const id = typeof r.id === 'string' && CARD_ID.test(r.id) ? r.id : undefined
    if (id === undefined || suppress.includes(id)) continue
    if (typeof r.title !== 'string' || typeof r.body !== 'string') continue
    const title = clean(r.title, 160)
    const body = clean(r.body, 800)
    if (title === '' || body === '') continue
    const g = r.gain as Record<string, unknown> | null | undefined
    const unit = g !== null && typeof g === 'object' && (g.unit === 'tokens_per_week' || g.unit === 'usd_per_week') ? g.unit : undefined
    const value = g !== null && typeof g === 'object' && typeof g.value === 'number' && Number.isFinite(g.value) && g.value > 0 ? g.value : undefined
    cards.push({
      id,
      kind: typeof r.kind === 'string' ? clean(r.kind, 64) : '',
      title,
      body,
      gainUnit: unit,
      gainValue: unit === undefined ? undefined : value,
      action: typeof r.action === 'string' && /^[a-z_]+:[A-Za-z0-9_.-]{1,64}$/.test(r.action) ? r.action : undefined,
    })
  }
  return { days, cards }
}

// commands/aionas-panel.sh's lines -> the panel's facts. Unknown lines are
// skipped; anything missing stays undefined (never 0, F10).
export function parsePanelFacts(out: string): PanelFacts {
  const f: PanelFacts = {
    now: 0,
    tz: 0,
    plugin: undefined,
    seen: undefined,
    claudeCode: undefined,
    me: undefined,
    savings: undefined,
    methods: [],
    handoff: { status: undefined, coldAt: 0, hasDoc: false },
    synced: 0,
    update: undefined,
    gatewayHost: undefined,
    lang: 'en',
    caps: { supportNote: false, insights: false, prompts: false },
    prompts: [],
    suppress: [],
    whatsNew: [],
    insights: undefined,
  }
  let insightsJson: string | undefined
  for (const line of out.split('\n')) {
    const p = line.split('\t')
    switch (p[0]) {
      case 'clock':
        if (isUint(p[1])) f.now = Number(p[1])
        if (p[2] !== undefined && /^-?[0-9]{1,6}$/.test(p[2])) f.tz = Number(p[2])
        break
      case 'plugin':
        f.plugin = isVersion(p[1]) ? p[1] : undefined
        break
      case 'seen':
        f.seen = isVersion(p[1]) ? p[1] : undefined
        break
      case 'claude_code':
        f.claudeCode = isVersion(p[1]) ? p[1] : undefined
        break
      case 'me':
        if (p.length >= 6) f.me = { name: clean(p[1] ?? '', 80), org: clean(p[2] ?? '', 80), role: clean(p[3] ?? '', 40), computer: clean(p[5] ?? '', 80) }
        break
      case 'savings':
        if (p[1] === 'usd' || p[1] === 'api_value')
          f.savings = {
            kind: p[1],
            sinceUsd: num(dash(p[3])),
            sinceTokens: num(dash(p[5])),
            sinceDate: p[6] !== undefined && /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(p[6]) ? p[6] : undefined,
            asOf: isUint(p[11]) ? Number(p[11]) : 0,
          }
        break
      case 'method':
        if (p.length === 9 && BAND_METHODS.includes(p[1] ?? '') && (p[2] === 'on' || p[2] === 'off'))
          f.methods.push({
            id: p[1] as string,
            state: p[2],
            active: p[3] === '1',
            selfOverride: p[4] === '1',
            released: p[5] === '1',
            until: isUint(p[6]) ? Number(p[6]) : 0,
            pending: p[7] === '1',
          })
        break
      case 'handoff':
        f.handoff = { status: dash(p[1]), coldAt: isUint(p[3]) ? Number(p[3]) : 0, hasDoc: p[4] === '1' }
        break
      case 'synced':
        f.synced = isUint(p[1]) ? Number(p[1]) : 0
        break
      case 'update':
        f.update = isVersion(p[1]) ? p[1] : undefined
        break
      case 'gateway_host':
        f.gatewayHost = dash(p[1])
        break
      case 'lang':
        f.lang = p[1] === 'he' ? 'he' : 'en'
        break
      case 'cap':
        if (p[1] === 'support_note') f.caps.supportNote = p[2] === '1'
        if (p[1] === 'savings_insights') f.caps.insights = p[2] === '1'
        if (p[1] === 'savings_prompts') f.caps.prompts = p[2] === '1'
        break
      case 'prompt': {
        const sec = PROMPT_SECTIONS.find(x => x === p[1])
        if (
          sec !== undefined &&
          !f.prompts.some(x => x.section === sec) &&
          p[2] !== undefined &&
          PROMPT_ID.test(p[2]) &&
          !p[2].includes('..') &&
          p[3] !== undefined &&
          /^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$/.test(p[3])
        )
          f.prompts.push({ section: sec, id: p[2], version: p[3] })
        break
      }
      case 'suppress':
        f.suppress = (dash(p[1]) ?? '').split(',').filter(x => CARD_ID.test(x))
        break
      case 'whatsnew':
        if (p[1] !== undefined && f.whatsNew.length < 8) {
          const it = clean(p.slice(1).join(' '), 400)
          if (it !== '') f.whatsNew.push(it)
        }
        break
      case 'insights':
        insightsJson = p.slice(1).join('\t')
        break
    }
  }
  if (f.caps.insights && insightsJson !== undefined) f.insights = parseInsights(insightsJson, f.suppress)
  if (!f.caps.prompts) f.prompts = []
  return f
}

// ---------------------------------------------------------------- formatting

// 950 -> "950", 61000 -> "61K", 1.4e6 -> "1.4M", 1 894 400 000 -> "1.9B"
export const fmtTokens = (n: number): string => {
  if (n < 999.5) return String(Math.round(n))
  if (n < 999_500) return `${Math.round(n / 1e3)}K`
  if (n < 999_950_000) return `${Math.round(n / 1e5) / 10}M`
  return `${Math.round(n / 1e8) / 10}B`
}
export const fmtUsd = (v: number): string =>
  v < 100 ? `$${v.toFixed(2)}` : `$${Math.round(v).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',')}`

export const hhmm = (epoch: number, tz: number): string => {
  const d = new Date((epoch + tz) * 1000)
  return `${String(d.getUTCHours()).padStart(2, '0')}:${String(d.getUTCMinutes()).padStart(2, '0')}`
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
export const dateLabel = (iso: string, lang: PanelLang): string => {
  const [y, m, d] = iso.split('-').map(Number)
  if (y === undefined || m === undefined || d === undefined || m < 1 || m > 12) return iso
  return lang === 'he' ? `${d}.${m}.${y}` : `${d} ${MONTHS[m - 1]}`
}

// "{n} tokens" with its values; a placeholder without a value stays as written.
// isolate: wrap each filled value in a Unicode first-strong isolate (U+2068 ...
// U+2069) so a number, a date or an English name inside Hebrew keeps its own
// direction and does not reorder the words around it.
export function fill(t: string, vars: Record<string, string> = {}, isolate = false): string {
  return t.replace(/\{([a-z]+)\}/g, (m: string, k: string) => {
    const v = vars[k]
    if (v === undefined) return m
    return isolate && v !== '' ? `\u2068${v}\u2069` : v
  })
}

const fillText = fill

// The question box: a fixed height (the engine scrolls a longer text inside it).
export const ASK_INPUT_ROWS = 3

export const stringsOf = (lang: PanelLang): Strings => (lang === 'he' ? STRINGS.he : STRINGS.en)

// No method on for the person: the panel and the band only observe (W34-6).
export const isObserve = (f: PanelFacts): boolean => !f.methods.some(m => m.state === 'on' && !m.released)

export type ChatAction = 'cold' | 'compact' | 'handoff'
// "This chat": an action only with its reason; cold first (then the size
// actions do not apply), Compact from 150K, Write handoff doc from 100K.
export function chatActions(f: PanelFacts, tokens: number): ChatAction[] {
  if (f.handoff.status === 'delivered' && f.handoff.coldAt > 0 && f.handoff.coldAt <= f.now && f.handoff.hasDoc) return ['cold']
  const out: ChatAction[] = []
  if (tokens >= COMPACT_AT) out.push('compact')
  if (tokens >= HANDOFF_AT) out.push('handoff')
  return out
}

// A card's button: method_on:<id> only for a method of the closed list that
// is off by the person's own bypass right now (turning it back on ends that
// bypass; the panel never writes a policy). Every other action: no button.
export function cardMethod(c: PCard, f: PanelFacts): string | undefined {
  if (c.action === undefined || !c.action.startsWith('method_on:')) return undefined
  const id = c.action.slice('method_on:'.length)
  if (!CARD_METHODS.includes(id)) return undefined
  const m = f.methods.find(x => x.id === id)
  return m !== undefined && m.state === 'on' && !m.released && !m.active ? id : undefined
}

export const surfaceOf = (s: string | undefined): string =>
  s === 'terminal' ? 'cli' : s === 'desktop' ? 'desktop' : s === 'vscode' ? 'ide' : 'unknown'

export const routeOf = (baseUrl: string | undefined, gatewayHost: string | undefined): 'gateway' | 'claude_subscription' => {
  if (baseUrl === undefined || baseUrl.trim() === '' || gatewayHost === undefined) return 'claude_subscription'
  const host = baseUrl.replace(/^[a-z]+:\/\//i, '').split('/')[0]?.toLowerCase() ?? ''
  return host === gatewayHost ? 'gateway' : 'claude_subscription'
}

// The prompt entry of a section, when its Optimize action is drawn: the
// gateway lists savings_prompts and an entry for the section, and the panel is
// in the desktop app or the terminal (the two surfaces the use is recorded for).
export function promptFor(f: PanelFacts, section: PromptSection, surface: string | undefined): PPrompt | undefined {
  if (!f.caps.prompts || (surface !== 'desktop' && surface !== 'terminal')) return undefined
  return f.prompts.find(p => p.section === section)
}

// ---------------------------------------------------------------- state

const ps = {
  facts: undefined as PanelFacts | undefined,
  status: 'idle' as 'idle' | 'ok' | 'none' | 'nobash',
  at: 0,
  loading: undefined as Promise<void> | undefined,
  contextTokens: 0,
  baseUrl: undefined as string | undefined,
  turns: [] as Turn[],
  askSeq: 0,
  askDraft: '',
  sentOpen: -1,
  note: 'closed' as NoteState,
  noteRef: '',
  noteCode: '',
  metaOpen: false,
  preview: undefined as Record<string, unknown> | undefined,
  shown: [] as string[],
  lang: undefined as PanelLang | undefined,
  seen: undefined as string | undefined,
  // per section: the press in flight or the one that failed (its event_uid is
  // kept, so pressing again retries the same use and the gateway counts it once)
  opt: {} as Record<string, { uid: string; state: 'busy' | 'error'; code: string }>,
}

async function nowMs($: EngineInterface): Promise<number> {
  try {
    return await $.clock.now()
  } catch {
    return 0
  }
}

// The live context size (the status line's figure); 0 when unknown or on an
// engine without $.session.usage (2.1.330 API).
async function contextTokens($: EngineInterface): Promise<number> {
  try {
    const t = (await $.session.usage()).context.tokens
    return typeof t === 'number' && Number.isFinite(t) && t > 0 ? t : 0
  } catch {
    return 0
  }
}

async function readLang($: EngineInterface): Promise<PanelLang | undefined> {
  try {
    const v = (await $.state.get(LANG_REF)).value
    return v === 'he' || v === 'en' ? v : ps.lang
  } catch {
    return ps.lang
  }
}

async function readSeen($: EngineInterface): Promise<string | undefined> {
  if (ps.seen !== undefined && ps.seen !== '') return ps.seen
  if (ps.facts?.seen !== undefined) return ps.facts.seen
  try {
    const v = (await $.state.get(SEEN_REF)).value
    return typeof v === 'string' ? v : ps.seen
  } catch {
    return ps.seen
  }
}

async function readDraft($: EngineInterface): Promise<string> {
  try {
    const v = (await $.state.get(DRAFT_REF)).value
    return typeof v === 'string' ? v : ''
  } catch {
    return ''
  }
}

async function writeDraft($: EngineInterface, v: string): Promise<void> {
  try {
    await $.state.set(DRAFT_REF, v.slice(0, 4000))
  } catch {}
}

function panelScript($: EngineInterface, args: string[], env: Record<string, string> = {}) {
  return runScript($, [scriptPath($.plugin.root, 'commands/aionas-panel.sh'), ...args], env)
}

// Reads the facts again; one read at a time.
function refresh($: EngineInterface): Promise<void> {
  if (ps.loading !== undefined) return ps.loading
  const p = (async () => {
    const r = await panelScript($, ['facts'])
    ps.at = await nowMs($)
    if (r.code === 0 && r.out === '') ps.status = 'none'
    else if (r.code === 0) {
      ps.facts = parsePanelFacts(r.out)
      ps.status = 'ok'
    } else if (sharedState().isBashMissing) ps.status = 'nobash'
    $.ui.invalidate('ui.render')
  })().finally(() => {
    ps.loading = undefined
  })
  ps.loading = p
  return p
}

// ---------------------------------------------------------------- actions

async function bypassRun($: EngineInterface, args: string[]): Promise<string> {
  let cwd = ''
  try {
    cwd = await $.session.cwd()
  } catch {
    cwd = ''
  }
  const r = await runScript($, [scriptPath($.plugin.root, 'commands/aionas-bypass.sh'), ...args], cwd === '' ? {} : { AIONAS_SESSION_CWD: cwd })
  return r.out
}

async function toastRefresh($: EngineInterface, text: string): Promise<void> {
  if (text !== '') $.ui.toast(text)
  await refresh($)
}

async function setLang($: EngineInterface, lang: PanelLang): Promise<void> {
  ps.lang = lang
  try {
    await $.state.set(LANG_REF, lang)
  } catch {}
  if (ps.facts !== undefined) ps.facts = { ...ps.facts, lang }
  $.ui.invalidate('ui.render')
  // Kept on the computer too (outlives the session), and the cards fetched in
  // that language when the cache holds the other.
  await panelScript($, ['lang', lang])
  await refresh($)
}

async function whatsNewSeen($: EngineInterface, version: string): Promise<void> {
  ps.seen = version
  try {
    await $.state.set(SEEN_REF, version)
  } catch {}
  await panelScript($, ['seen', version])
  $.ui.invalidate('ui.render')
}

async function compact($: EngineInterface, s: Strings): Promise<void> {
  try {
    await $.command.run({ command: 'compact' })
    $.ui.toast(s.compactRan)
  } catch {
    $.ui.toast(s.compactFailed)
    return
  }
  // One count of the press (a number only), as the band's /compact counts.
  void bypassRun($, ['--count', 'handoff', 'compact_pressed']).catch(() => undefined)
}

async function handoffDoc($: EngineInterface, s: Strings): Promise<void> {
  for (const command of ['aionas-savings:aionas-handoff', 'aionas-handoff']) {
    try {
      await $.command.run({ command })
      return
    } catch {}
  }
  $.ui.toast(s.handoffFailed)
}

// Continue in a new chat from the handoff doc: in the desktop app a new
// session of its own (this one stays in the list); elsewhere the starting
// prompt is copied for the person to paste.
async function newChat($: EngineInterface, surface: string | undefined, s: Strings): Promise<void> {
  let sid = ''
  try {
    sid = await $.session.id()
  } catch {
    sid = ''
  }
  const wake = scriptPath($.plugin.root, 'hooks/handoff-wake.sh')
  const r = await runScript($, [wake, 'prompt', sid])
  if (r.code !== 0 || r.out === '') {
    $.ui.toast(s.coldNoDoc)
    return
  }
  if (surface === 'desktop') {
    let cwd = ''
    try {
      cwd = await $.session.cwd()
    } catch {
      cwd = ''
    }
    const url = `claude://code/new?q=${encodeURIComponent(r.out)}&folder=${encodeURIComponent(cwd)}`
    const o = await runScript($, [wake, 'open-app', url])
    if (o.code === 0) {
      $.ui.toast(s.coldOpened)
      return
    }
  }
  await $.ui.copy({ text: r.out }).catch(() => undefined)
  $.ui.toast(s.coldCopied)
}

// The gateway's answer to a use: the text, when it names this prompt.
export function promptText(out: string, id: string): string | undefined {
  try {
    const v: unknown = JSON.parse(out)
    if (v === null || typeof v !== 'object') return undefined
    const o = v as Record<string, unknown>
    if (o.prompt_id !== id || typeof o.text !== 'string' || o.text.trim() === '') return undefined
    return o.text.slice(0, 32000)
  } catch {
    return undefined
  }
}

const newUid = (): string | undefined => {
  try {
    return crypto.randomUUID()
  } catch {
    return undefined
  }
}

// Optimize (AIO-1169): one POST that returns the prompt text and records the
// use, then the text opens. Desktop: a new chat of its own in this folder (the
// app's new-session link), else the text is copied. Terminal: /clear, then the
// text is put in the prompt box for the person to send. A failed POST opens
// nothing (no prompt of the plugin's own) and keeps the event_uid for a retry.
async function optimize($: EngineInterface, p: PPrompt, surface: string | undefined, s: Strings): Promise<void> {
  const cur = ps.opt[p.section]
  if (cur?.state === 'busy') return
  const uid = cur?.uid ?? newUid()
  if (uid === undefined || (surface !== 'desktop' && surface !== 'terminal')) return
  ps.opt = { ...ps.opt, [p.section]: { uid, state: 'busy', code: '' } }
  $.ui.invalidate('ui.render')
  const r = await runScript($, [scriptPath($.plugin.root, 'commands/aionas-prompt-use.sh'), p.id, surface, uid])
  const [head, ...rest] = r.out.split('\n')
  const text = r.code === 0 && head === 'ok' ? promptText(rest.join('\n'), p.id) : undefined
  if (text === undefined) {
    const m = /^error\t([0-9]{3})$/.exec(head ?? '')
    ps.opt = { ...ps.opt, [p.section]: { uid, state: 'error', code: m?.[1] ?? '000' } }
    $.ui.invalidate('ui.render')
    return
  }
  const { [p.section]: _done, ...left } = ps.opt
  ps.opt = left
  $.ui.invalidate('ui.render')
  if (surface === 'desktop') {
    let cwd = ''
    try {
      cwd = await $.session.cwd()
    } catch {
      cwd = ''
    }
    const url = `claude://code/new?q=${encodeURIComponent(text)}&folder=${encodeURIComponent(cwd)}`
    const o = await runScript($, [scriptPath($.plugin.root, 'hooks/handoff-wake.sh'), 'open-app', url])
    if (o.code === 0) {
      $.ui.toast(s.optimizeOpened)
      return
    }
    await $.ui.copy({ text }).catch(() => undefined)
    $.ui.toast(s.optimizeCopied)
    return
  }
  await $.command.run({ command: 'clear' }).catch(() => undefined)
  let filled = false
  try {
    filled = (await $.prompt.fill({ text })).isFilled
  } catch {
    filled = false
  }
  if (filled) {
    $.ui.toast(s.optimizeFilled)
    return
  }
  await $.ui.copy({ text }).catch(() => undefined)
  $.ui.toast(s.optimizeCopied)
}

async function cardTurnOn($: EngineInterface, c: PCard, method: string): Promise<void> {
  const out = await bypassRun($, ['--end', method])
  await panelScript($, ['acted', c.id])
  await toastRefresh($, out)
}

async function cardHide($: EngineInterface, c: PCard): Promise<void> {
  await panelScript($, ['dismiss', c.id])
  await refresh($)
}

// What "Ask" sends: the panel's own figures and names, nothing else.
export function askData(f: PanelFacts, tokens: number, fiveHourPct: number | undefined): string {
  const observe = isObserve(f)
  return JSON.stringify(
    {
      observingOnly: observe,
      saved:
        f.savings === undefined
          ? null
          : { kind: f.savings.kind === 'usd' ? 'usd' : 'tokens', sinceDate: f.savings.sinceDate ?? null, tokens: f.savings.sinceTokens ?? null, usd: f.savings.sinceUsd ?? null },
      fiveHourWindowPct: fiveHourPct ?? null,
      thisChatTokens: tokens > 0 ? tokens : null,
      methods: f.methods.map(m => ({ id: m.id, name: STRINGS.en[`method_${m.id}` as keyof Strings] ?? m.id, state: m.released ? 'released' : m.state === 'off' ? 'off by organization' : m.active ? 'on' : 'off by you' })),
      recommendations: (f.insights?.cards ?? []).map(c => ({ title: c.title, body: c.body, gain: c.gainValue === undefined ? null : { unit: c.gainUnit, value: c.gainValue } })),
    },
    null,
    1,
  )
}

function fiveHourPct(): number | undefined {
  const w = sharedState().usage.fiveHour
  return w !== undefined && Number.isFinite(w.pct) ? Math.round(w.pct) : undefined
}

async function ask($: EngineInterface, q: string): Promise<void> {
  const question = q.trim()
  const f = ps.facts
  if (question === '' || f === undefined) return
  // The box empties at once (a new field, since the engine keeps what was typed
  // until another value is drawn) and the question shows as sent.
  ps.askSeq += 1
  ps.askDraft = ''
  const turn: Turn = { q: question.slice(0, 500), a: undefined, reason: undefined, meta: undefined, sent: '', isPending: true }
  ps.turns = [...ps.turns, turn].slice(-6)
  $.ui.invalidate('ui.render')
  const r = await askModel($, question, askData(f, ps.contextTokens, fiveHourPct()))
  turn.a = r.answer
  turn.reason = r.reason
  turn.meta = r.meta
  turn.sent = r.sent
  turn.isPending = false
  // Answered: an empty, enabled box again. Failed: a fresh box that keeps the
  // unsent question, so one press retries.
  ps.askSeq += 1
  ps.askDraft = r.answer === undefined ? question : ''
  $.ui.invalidate('ui.render')
}

function bandState(f: PanelFacts): string {
  return isObserve(f) ? 'observe_only' : 'active'
}

function noteArgs(f: PanelFacts, surface: string | undefined): string[] {
  return [surfaceOf(surface), routeOf(ps.baseUrl, f.gatewayHost), bandState(f), String(ps.contextTokens > 0 ? Math.round(ps.contextTokens) : 0)]
}

async function openNote($: EngineInterface, f: PanelFacts, surface: string | undefined): Promise<void> {
  ps.note = 'open'
  try {
    ps.baseUrl = await $.env.get('ANTHROPIC_BASE_URL')
  } catch {
    ps.baseUrl = undefined
  }
  ps.preview = undefined
  $.ui.invalidate('ui.render')
  const r = await runScript($, [scriptPath($.plugin.root, 'commands/aionas-support-note.sh'), 'preview', ...noteArgs(f, surface)])
  try {
    const v: unknown = JSON.parse(r.out)
    ps.preview = v !== null && typeof v === 'object' ? (v as Record<string, unknown>) : undefined
  } catch {
    ps.preview = undefined
  }
  $.ui.invalidate('ui.render')
}

async function sendNote($: EngineInterface, f: PanelFacts, surface: string | undefined, text: string): Promise<void> {
  if (text.trim() === '' || text.length > 1000) {
    ps.note = 'invalid'
    $.ui.invalidate('ui.render')
    return
  }
  await writeDraft($, text)
  ps.note = 'sending'
  $.ui.invalidate('ui.render')
  const r = await runScript($, [scriptPath($.plugin.root, 'commands/aionas-support-note.sh'), 'send', ...noteArgs(f, surface)], { AIONAS_SUPPORT_NOTE: text })
  const [head, value] = r.out.split('\t')
  if (head === 'sent') {
    ps.note = 'sent'
    ps.noteRef = value !== undefined && /^[A-Za-z0-9_-]{1,32}$/.test(value) ? value : ''
    await writeDraft($, '')
  } else if (head === 'invalid') ps.note = 'invalid'
  else if (head === 'unavailable') ps.note = 'unavailable'
  else {
    ps.note = 'error'
    ps.noteCode = value !== undefined && /^[0-9]{3}$/.test(value) ? value : '000'
  }
  $.ui.invalidate('ui.render')
}

// Cooldown bookkeeping: each card drawn is recorded once per module life.
function recordShown($: EngineInterface, cards: PCard[]): void {
  const fresh = cards.map(c => c.id).filter(id => !ps.shown.includes(id))
  if (fresh.length === 0) return
  ps.shown = [...ps.shown, ...fresh]
  void panelScript($, ['shown', ...fresh]).catch(() => undefined)
}

// ---------------------------------------------------------------- drawing

type DrawCtx = { lang: PanelLang; seen: string | undefined; draft: string; now: number }

export function drawPanel($: EngineInterface, e: RenderInput<'Pane'>, c: DrawCtx) {
  const { Box, Text, Button, Input, Markdown } = $.ui.resolve(e)
  const s = stringsOf(c.lang)
  const isHe = c.lang === 'he'
  const t = isHe ? { dir: 'rtl' as const } : {}
  const fill = (tpl: string, vars: Record<string, string> = {}): string => fillText(tpl, vars, isHe)
  // Rows are laid out explicitly, not mirrored with row-reverse (a graphical
  // surface drew those flush left): a Hebrew row is a normal row that ends at
  // the right edge, so the action button sits at the right and the text reads
  // on to its left. Columns of plain text take alignItems flex-end (right
  // edge); the Text dir=rtl does the rest where the engine orders letters.
  const row = 'row' as const
  const end = isHe ? { justifyContent: 'flex-end' as const } : {}
  const colEnd = isHe ? { alignItems: 'flex-end' as const } : {}
  const selfEnd = isHe ? { alignSelf: 'flex-end' as const } : {}
  const isNarrow = e.props.bodyColumns < NARROW_COLUMNS
  const f = ps.facts

  const langSwitch = (
    <Box key="p-lang" flexDirection="row" justifyContent="flex-end" columnGap={1}>
      <Button key="p-lang-en" variant={isHe ? 'secondary' : 'primary'} onPress={() => void setLang($, 'en')}>
        {s.langEn}
      </Button>
      <Text {...t} dimColor>|</Text>
      <Button key="p-lang-he" variant={isHe ? 'primary' : 'secondary'} onPress={() => void setLang($, 'he')}>
        {s.langHe}
      </Button>
    </Box>
  )

  if (f === undefined) {
    const msg = ps.status === 'none' ? s.notEnrolled : ps.status === 'nobash' ? s.noBash : s.loading
    return (
      <Box key="p-root" flexDirection="column" paddingX={1}>
        {langSwitch}
        <Text {...t} dimColor>
          {msg}
        </Text>
      </Box>
    )
  }

  const observe = isObserve(f)
  const pct = fiveHourPct()
  const fh = sharedState().usage.fiveHour

  // The Optimize action of a section (AIO-1169): only with its prompt entry.
  const optStatus = (p: PPrompt) => {
    const o = ps.opt[p.section]
    if (o === undefined) return undefined
    return o.state === 'busy' ? (
      <Text key={`p-opt-st-${p.section}`} {...t} dimColor size="footnote">
        {s.optimizeBusy}
      </Text>
    ) : (
      <Text key={`p-opt-st-${p.section}`} {...t} color="warning" size="footnote">
        {fill(s.optimizeFailed, { code: o.code })}
      </Text>
    )
  }
  const section = (key: string, title: string, body: RenderChildren, opt?: PromptSection) => {
    const p = opt === undefined || f === undefined ? undefined : promptFor(f, opt, e.surface)
    if (p === undefined)
      return (
        <Box key={key} flexDirection="column" rowGap={1} marginTop={1}>
          <Text {...t} weight="semibold" size="footnote" dimColor>
            {title}
          </Text>
          {body}
        </Box>
      )
    return (
      <Box key={key} flexDirection="column" rowGap={1} marginTop={1}>
        <Box key={`${key}-head`} flexDirection={row} justifyContent="space-between" columnGap={1}>
          <Text {...t} weight="semibold" size="footnote" dimColor>
            {title}
          </Text>
          <Button key={`p-opt-${p.section}`} onPress={() => void optimize($, p, e.surface, s)}>
            {`${s.optimizeBtn} ›`}
          </Button>
        </Box>
        {optStatus(p)}
        {body}
      </Box>
    )
  }

  // The figure: the saving, or "Observing only" (never a saving, W34-6).
  let heroMain = s.savedNone
  let heroSub = s.savedNoneSub
  if (observe) {
    heroMain = s.observeTitle
    heroSub = pct !== undefined && fh !== undefined ? `${fill(s.fiveHour, { pct: String(pct), time: hhmm(fh.resetsAt, f.tz) })} · ${s.observeSub}` : s.observeSub
  } else if (f.savings !== undefined) {
    const sv = f.savings
    const since = sv.sinceDate !== undefined ? fill(s.savedSince, { date: dateLabel(sv.sinceDate, c.lang) }) : undefined
    const updated = sv.asOf > 0 ? fill(s.savedUpdated, { time: hhmm(sv.asOf, f.tz) }) : undefined
    if (sv.kind === 'api_value' && sv.sinceTokens !== undefined && sv.sinceTokens > 0) {
      heroMain = fill(s.savedTokens, { n: fmtTokens(sv.sinceTokens) })
      const value = sv.sinceUsd !== undefined && sv.sinceUsd > 0 ? fill(s.savedApiValue, { usd: fmtUsd(sv.sinceUsd) }) : undefined
      heroSub = [since, value, updated].filter(x => x !== undefined).join(' · ')
    } else if (sv.kind === 'usd' && sv.sinceUsd !== undefined && sv.sinceUsd > 0) {
      heroMain = fill(s.savedUsd, { n: fmtUsd(sv.sinceUsd) })
      heroSub = [since, updated].filter(x => x !== undefined).join(' · ')
    }
  }
  const hero = (
    <Box key="p-hero" flexDirection="column" {...colEnd}>
      <Text {...t} weight="bold" size="title" color={observe ? undefined : 'success'}>
        {heroMain}
      </Text>
      {heroSub !== '' && (
        <Text {...t} dimColor size="footnote">
          {heroSub}
        </Text>
      )}
    </Box>
  )

  if (e.props.placement === 'widget') {
    return (
      <Box key="p-root" flexDirection="column" paddingX={1}>
        {hero}
      </Box>
    )
  }

  // What's new: once per version after it arrived (the seen version set and
  // different from this one; a fresh install records it silently, lane P1a).
  const isNew = f.plugin !== undefined && c.seen !== undefined && c.seen !== '' && c.seen !== f.plugin
  const whatsNew = !isNew ? undefined : (
    <Box key="p-new" flexDirection="column" borderStyle="round" borderColor="claude" paddingX={1} marginTop={1}>
      <Text {...t} weight="semibold">
        {`✦ ${fill(s.whatsNewTitle, { v: f.plugin ?? '' })}`}
      </Text>
      <Box key="p-new-items" flexDirection="column" {...colEnd}>
        {(f.whatsNew.length > 0 ? f.whatsNew : [s.whatsNewGeneric]).map(it => (
          <Text {...t} dimColor>
            {`• ${it}`}
          </Text>
        ))}
      </Box>
      <Box key="p-new-row" flexDirection={row} {...end} marginTop={1}>
        <Button key="p-new-ok" variant="primary" onPress={() => void whatsNewSeen($, f.plugin ?? '')}>
          {s.whatsNewOk}
        </Button>
      </Box>
    </Box>
  )

  // This chat.
  const tokens = ps.contextTokens
  const k = fmtTokens(tokens)
  const acts = chatActions(f, tokens)
  const card = (key: string, why: string, label: string, onPress: () => void) => (
    <Box key={key} flexDirection="column" borderStyle="round" borderDimColor paddingX={1}>
      <Text {...t} dimColor>
        {why}
      </Text>
      <Box key={`${key}-row`} flexDirection={row} {...end}>
        <Button key={`${key}-btn`} variant="primary" onPress={onPress}>
          {`${label} ›`}
        </Button>
      </Box>
    </Box>
  )
  const nowCards = acts.map(a =>
    a === 'cold'
      ? card('p-now-cold', fill(s.coldWhy, { n: k }), s.coldBtn, () => void newChat($, e.surface, s))
      : a === 'compact'
        ? card('p-now-compact', fill(s.compactWhy, { n: k, d: fmtTokens(Math.max(0, tokens - COMPACT_TO)) }), s.compactBtn, () => void compact($, s))
        : card('p-now-handoff', fill(s.handoffWhy, { n: k }), s.handoffBtn, () => void handoffDoc($, s)),
  )
  const now = section(
    'p-now',
    `${s.now} · ${tokens > 0 ? fill(s.chatSize, { n: k }) : s.chatUnknown}`,
    <Box key="p-now-body" flexDirection="column" rowGap={1}>
      {nowCards.length === 0 ? (
        <Text {...t} dimColor>
          {s.nothing}
        </Text>
      ) : (
        nowCards
      )}
    </Box>,
    'this_chat',
  )

  // Context at the start of every chat (AIO-1169): drawn only when the
  // gateway serves its prompt; the button is that section's Optimize action.
  const startP = promptFor(f, 'start_context', e.surface)
  const startCtx =
    startP === undefined ? undefined : (
      <Box key="p-start" flexDirection="column" rowGap={1} marginTop={1}>
        <Text {...t} weight="semibold" size="footnote" dimColor>
          {s.startTitle}
        </Text>
        <Box key="p-start-card" flexDirection="column" borderStyle="round" borderDimColor paddingX={1}>
          <Text {...t} dimColor>
            {s.startWhy}
          </Text>
          {optStatus(startP)}
          <Box key="p-start-row" flexDirection={row} {...end}>
            <Button key="p-opt-start_context" variant="primary" onPress={() => void optimize($, startP, e.surface, s)}>
              {`${s.startBtn} ›`}
            </Button>
          </Box>
        </Box>
      </Box>
    )

  // For you: the server's cards as they are.
  const cards = f.insights?.cards ?? []
  if (cards.length > 0) recordShown($, cards)
  const gainText = (cd: PCard): string | undefined =>
    cd.gainValue === undefined
      ? undefined
      : cd.gainUnit === 'usd_per_week'
        ? fill(s.gainUsd, { usd: fmtUsd(cd.gainValue) })
        : fill(s.gainTokens, { n: fmtTokens(cd.gainValue) })
  const recs = section(
    'p-recs',
    s.recs,
    <Box key="p-recs-list" flexDirection="column" rowGap={1}>
      {cards.length === 0 ? (
        <Text {...t} dimColor>
          {s.recsNone}
        </Text>
      ) : (
        cards.map(cd => {
          const m = cardMethod(cd, f)
          const g = gainText(cd)
          return (
            <Box key={`p-rec-${cd.id}`} flexDirection="column" borderStyle="round" borderDimColor paddingX={1}>
              <Text {...t} weight="semibold">
                {cd.title}
              </Text>
              <Text {...t} dimColor>
                {cd.body}
              </Text>
              <Box key={`p-rec-row-${cd.id}`} flexDirection={row} justifyContent="space-between" columnGap={1} flexWrap="wrap">
                {g !== undefined && (
                  <Text {...t} color="success" size="footnote">
                    {`↓ ${g}`}
                  </Text>
                )}
                <Box key={`p-rec-btns-${cd.id}`} flexDirection={row} {...end} columnGap={2}>
                  {m !== undefined && (
                    <Button key={`p-rec-on-${cd.id}`} variant="primary" onPress={() => void cardTurnOn($, cd, m)}>
                      {s.recTurnOn}
                    </Button>
                  )}
                  <Button key={`p-rec-hide-${cd.id}`} onPress={() => void cardHide($, cd)}>
                    {s.recHide}
                  </Button>
                </Box>
              </Box>
            </Box>
          )
        })
      )}
      {cards.length > 0 && (
        <Text {...t} dimColor size="caption">
          {fill(s.recsNote, { days: String(f.insights?.days ?? 7) })}
        </Text>
      )}
    </Box>,
    'for_you',
  )

  // The methods: a toggle only where the person may use it.
  const methodRow = (m: PMethod) => {
    const name = s[`method_${m.id}` as keyof Strings] ?? m.id
    const what = s[`method_${m.id}_what` as keyof Strings] ?? ''
    const byOrg = m.state === 'off'
    const byYou = !byOrg && !m.released && !m.active
    const label = m.released
      ? s.released
      : byOrg
        ? s.offByOrg
        : byYou
          ? m.until > 0
            ? fill(s.offUntil, { time: hhmm(m.until, f.tz) })
            : s.offByYou
          : s.stateOn
    const isOff = byOrg || byYou || m.released
    let btn: RenderChildren = undefined
    if (byYou) {
      btn = (
        <Button key={`p-m-b-${m.id}`} onPress={() => void bypassRun($, ['--end', m.id]).then(out => toastRefresh($, out))}>
          {s.turnOn}
        </Button>
      )
    } else if (!isOff && m.id === 'effort_default') {
      btn = (
        <Button key="p-m-b-effort" onPress={() => void runScript($, [scriptPath($.plugin.root, 'commands/aionas-xhigh.sh')]).then(r => toastRefresh($, r.out))}>
          {s.allowMore}
        </Button>
      )
    } else if (!isOff && m.selfOverride) {
      btn = (
        <Button key={`p-m-b-${m.id}`} onPress={() => void bypassRun($, [m.id, '1h']).then(out => toastRefresh($, out))}>
          {s.off1h}
        </Button>
      )
    }
    return (
      <Box key={`p-m-${m.id}`} flexDirection={isNarrow ? 'column' : row} justifyContent="space-between" columnGap={1} {...(isNarrow ? colEnd : {})}>
        <Box key={`p-m-l-${m.id}`} flexDirection="column" flexShrink={1} {...(isHe && !isNarrow ? { flexGrow: 1 } : {})} {...colEnd}>
          <Text {...t}>
            <Text {...t} color={isOff ? 'warning' : 'success'}>{isOff ? '○ ' : '● '}</Text>
            <Text {...t} dimColor={isOff}>{name}</Text>
            <Text {...t} dimColor>{` · ${label}${m.pending ? ` · ${s.pending}` : ''}`}</Text>
          </Text>
          <Text {...t} dimColor size="footnote">
            {m.id === 'effort_default' && !isOff ? `${what} ${s.allowWhy}` : what}
          </Text>
        </Box>
        {btn}
      </Box>
    )
  }
  const methods = section(
    'p-methods',
    s.methods,
    <Box key="p-methods-list" flexDirection="column" rowGap={0}>
      {f.methods.map(methodRow)}
    </Box>,
    'methods',
  )

  // Ask about your usage.
  const chat = section(
    'p-ask',
    s.ask,
    <Box key="p-ask-body" flexDirection="column" rowGap={1}>
      {ps.turns.map((tn, i) => (
        <Box key={`p-turn-${i}`} flexDirection="column" {...colEnd}>
          <Text {...t} dimColor size="caption">
            {s.askYou}
          </Text>
          <Text {...t} weight="semibold">
            {tn.q}
          </Text>
          {tn.isPending ? (
            <Text {...t} dimColor>
              {s.askThinking}
            </Text>
          ) : tn.a !== undefined ? (
            // Markdown has no direction prop in the engine: a Hebrew panel draws
            // the answer as right-to-left Text (no markdown styling).
            isHe ? (
              <Text key={`p-ans-${i}`} {...t}>
                {tn.a}
              </Text>
            ) : (
              <Markdown key={`p-ans-${i}`} text={tn.a} />
            )
          ) : (
            <Text key={`p-err-${i}`} {...t} color={tn.reason === 'error' ? 'warning' : undefined} dimColor={tn.reason !== 'error'}>
              {tn.reason === 'unavailable' ? s.askUnavailable : tn.reason === 'error' ? s.askError : fill(s.askNoAnswer, { reason: tn.reason ?? '' })}
            </Text>
          )}
          {tn.meta !== undefined && (
            <Box key={`p-meta-${i}`} flexDirection={row} {...end} columnGap={1} flexWrap="wrap">
              <Text {...t} dimColor size="caption">
                {fill(s.askMeta, { model: 'Sonnet', s: (tn.meta.ms / 1000).toFixed(1), in: String(tn.meta.inTokens), out: String(tn.meta.outTokens) })}
              </Text>
              <Button
                key={`p-sent-${i}`}
                onPress={() => {
                  ps.sentOpen = ps.sentOpen === i ? -1 : i
                  $.ui.invalidate('ui.render')
                }}
              >
                {ps.sentOpen === i ? s.hideSent : s.showSent}
              </Button>
            </Box>
          )}
          {ps.sentOpen === i && tn.sent !== '' && (
            <Box key={`p-sent-body-${i}`} flexDirection="column" {...colEnd}>
              <Text {...t} dimColor size="caption">{`${s.sentSystem}: ${ASK_SYSTEM}`}</Text>
              <Text {...t} dimColor size="caption">{`${s.sentPrompt}:\n${tn.sent}`}</Text>
            </Box>
          )}
        </Box>
      ))}
      {ps.turns.some(tn => tn.isPending) ? (
        // Greyed while the answer is on its way (the Input has no disabled prop):
        // a dim box with the thinking line, drawn in place of the field.
        <Box key="p-ask-wait" borderStyle="round" borderDimColor paddingX={1}>
          <Text {...t} dimColor>
            {s.askThinking}
          </Text>
        </Box>
      ) : (
        <Input
          key={ps.askSeq === 0 ? 'p-ask-input' : `p-ask-input-${ps.askSeq}`}
          rows={ASK_INPUT_ROWS}
          placeholder={s.askPlaceholder}
          submitLabel={s.askSubmit}
          value={ps.askDraft}
          autoFocus
          onSubmit={(v: string) => void ask($, v)}
        />
      )}
      <Text {...t} dimColor size="caption">
        {s.askNote}
      </Text>
    </Box>,
  )

  // Footer: who, versions, sync, and the note to support.
  const route = routeOf(ps.baseUrl, f.gatewayHost)
  const who = [
    f.me?.name,
    f.me?.org,
    f.me?.role,
    f.me?.computer,
    route === 'gateway' ? s.routeGateway : s.routeSubscription,
    f.plugin !== undefined ? fill(s.pluginVersion, { v: f.plugin }) : undefined,
  ]
    .filter(x => x !== undefined && x !== '' && x !== '-')
    .map(x => (isHe && x !== undefined ? `\u2068${x}\u2069` : x))
  const synced = f.synced > 0 ? fill(s.policySynced, { time: hhmm(f.synced, f.tz) }) : s.policyNever
  const metaRows = metaList(f, s)
  const note = ps.note
  const noteBlock =
    !f.caps.supportNote ? undefined : note === 'sent' ? (
      <Box key="p-note-done" flexDirection="column" {...colEnd}>
        <Text {...t} color="success">
          {s.noteSent}
        </Text>
        {ps.noteRef !== '' && (
          <Text {...t} dimColor size="caption">
            {fill(s.noteRef, { ref: ps.noteRef })}
          </Text>
        )}
      </Box>
    ) : note === 'closed' ? (
      <Box key="p-note-open-row" flexDirection={row} {...end}>
        <Button key="p-note-open" onPress={() => void openNote($, f, e.surface)}>
          {s.noteBtn}
        </Button>
      </Box>
    ) : (
      <Box key="p-note" flexDirection="column" rowGap={1} borderStyle="round" borderDimColor paddingX={1}>
        <Input
          key="p-note-input"
          rows={3}
          value={c.draft}
          placeholder={s.notePlaceholder}
          submitLabel={s.noteSend}
          onInput={(v: string) => void writeDraft($, v)}
          onSubmit={(v: string) => void sendNote($, f, e.surface, v)}
        />
        {note === 'sending' && (
          <Text {...t} dimColor>
            {s.noteSending}
          </Text>
        )}
        {note === 'error' && (
          <Text {...t} color="warning">
            {ps.noteCode === '429' ? s.noteRateLimited : fill(s.noteError, { code: ps.noteCode })}
          </Text>
        )}
        {note === 'invalid' && (
          <Text {...t} color="warning">
            {s.noteInvalid}
          </Text>
        )}
        {note === 'unavailable' && (
          <Text {...t} color="warning">
            {s.noteUnavailable}
          </Text>
        )}
        <Box key="p-note-row" flexDirection={row} {...end} columnGap={2} flexWrap="wrap">
          <Button
            key="p-note-meta"
            onPress={() => {
              ps.metaOpen = !ps.metaOpen
              $.ui.invalidate('ui.render')
            }}
          >
            {ps.metaOpen ? s.noteHide : s.noteWhat}
          </Button>
          <Button
            key="p-note-cancel"
            onPress={() => {
              ps.note = 'closed'
              $.ui.invalidate('ui.render')
            }}
          >
            {s.noteCancel}
          </Button>
        </Box>
        {ps.metaOpen && (
          <Box key="p-note-meta-list" flexDirection="column" {...colEnd}>
            {metaRows.map(([label, value]) => (
              <Text {...t} size="caption">
                <Text {...t} dimColor>{`${label}: `}</Text>
                <Text {...t}>{isHe && value !== '' ? `\u2068${value}\u2069` : value}</Text>
              </Text>
            ))}
          </Box>
        )}
        <Text {...t} dimColor size="caption">
          {s.notePrivacy}
        </Text>
      </Box>
    )
  const footer = (
    <Box key="p-foot" flexDirection="column" marginTop={1} rowGap={1}>
      <Text {...t} dimColor size="caption">
        {[...who, synced, ...(f.update !== undefined ? [fill(s.updateWaiting, { v: f.update })] : [])].join(' · ')}
      </Text>
      {noteBlock}
    </Box>
  )

  return (
    <Box key="p-root" flexDirection="column" paddingX={1} {...selfEnd}>
      {langSwitch}
      {whatsNew}
      {hero}
      {now}
      {startCtx}
      {recs}
      {methods}
      {chat}
      {footer}
    </Box>
  )
}

// The visible list of what goes with a note: exactly the metadata the script
// sends (its preview), plus the person, organization, role and computer the
// gateway adds from the enrollment (W34-10).
export function metaList(f: PanelFacts, s: Strings): [string, string][] {
  const p = ps.preview ?? {}
  const v = (key: string): string => {
    const x = p[key]
    return typeof x === 'string' || typeof x === 'number' ? String(x) : s.unknown
  }
  const methods = p.methods !== null && typeof p.methods === 'object' ? (p.methods as Record<string, unknown>) : {}
  const saving = typeof p.saving_tokens === 'number' ? fmtTokens(p.saving_tokens) : s.unknown
  const chatTok = typeof p.chat_tokens === 'number' ? fmtTokens(p.chat_tokens) : s.unknown
  return [
    [s.metaPerson, [f.me?.name, f.me?.org, f.me?.role].filter(x => x !== undefined && x !== '' && x !== '-').join(' · ') || s.unknown],
    [s.metaComputer, f.me?.computer !== undefined && f.me.computer !== '-' && f.me.computer !== '' ? f.me.computer : s.unknown],
    [s.metaRoute, v('plan_route')],
    [s.metaPlugin, v('plugin_version')],
    [s.metaClaude, v('claude_code_version')],
    [s.metaSurface, v('surface')],
    [s.metaMethods, Object.keys(methods).map(k => `${k}=${String(methods[k])}`).join(' ') || s.unknown],
    [s.metaBand, v('band_state')],
    [s.metaChat, chatTok],
    [s.metaSaving, saving],
    [s.metaSynced, v('policy_synced_at')],
    [s.metaUpdate, v('pending_update')],
    [s.metaSent, s.metaSentWhen],
  ]
}

// ---------------------------------------------------------------- hooks

// One hook only: mod.tsx already holds session.start and session.measure (the
// engine refuses a second unmatched hook on an event), so the panel reads the
// chat's size from $.session.usage() while it draws, and the route from the
// environment when a note is opened. The band (lane P1a) opens the pane.
export function registerPanel(on: On): void {
  on('ui.render', { component: 'Pane', requestId: PANE_ID }, async ($, e) => {
    const now = await nowMs($)
    if (ps.facts === undefined) await refresh($)
    else if (now - ps.at > FACTS_MAX_AGE_MS) void refresh($)
    ps.contextTokens = await contextTokens($)
    try {
      ps.baseUrl = await $.env.get('ANTHROPIC_BASE_URL')
    } catch {
      ps.baseUrl = undefined
    }
    const lang = (await readLang($)) ?? ps.facts?.lang ?? 'en'
    return drawPanel($, e, { lang, seen: await readSeen($), draft: await readDraft($), now })
  })
}
