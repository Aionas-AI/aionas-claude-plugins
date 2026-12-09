// The aionas-savings mod (hooks/mod.tsx + hooks/band.tsx), run by
// `claude plugin test` on Claude Code 2.1.330. The scripts it runs are mocked
// at process.run (the band is seeded through the scripts' fake output,
// wave-24 mod spec §9) and the What's-new atom at state.get / state.set;
// the scripts' own behaviour is covered by tests/unit/*.test.sh in the repo.
import { describe, expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import type { MockClock } from 'claude-code/testing'
import { subagentOutcome, turnTokens } from '../hooks/mod.tsx'
import { COMPACT_MIN, HOVER, fmtTokens, tierOf } from '../hooks/band.tsx'

const T0 = 1792490400 // 2026-10-20T10:00:00Z; the fixture's clock is UTC+3
const SURFACES = ['terminal', 'desktop'] as const

const BAND = {
  plugin: 'aionas-savings',
  component: 'AbovePrompt',
  props: {
    hasSurvey: false,
    isCollapsed: false,
    isWorking: false,
    maxRows: 10,
    bodyColumns: 220,
    scroll: { offset: 0, bodyRows: 10 },
    view: {},
  },
} as const

type M = { state: 'on' | 'off'; active: 0 | 1; so: 0 | 1; released: 0 | 1; until: number; pending: 0 | 1; fired: number }
const ORDER = ['effort_default', 'subagent_sonnet', 'handoff', 'unused_services', 'write_minimum']

type World = {
  argv: string[][]
  envSets: (string | undefined)[]
  env: Map<string, string | undefined>
  methods: Record<string, M>
  me: string | undefined
  savings: string | undefined
  window: string
  settings: Record<string, unknown>
  flag: Record<string, unknown>
  parentArgs: string
  compactAt: string
  handoff: string
  surfaces: string[]
  now: number
  bandReads: () => number
  clock: MockClock
  sessionId: string
  toasts: string[]
  // Windows only: the bash.exe paths that start (a `-c true` exits 0 there), and the paths recorded for support.
  files: string[]
  recorded: string[]
  // AIO-1083: what lib/limit-guard.sh state prints, and every env name set.
  limit: string
  envNames: string[]
  // Wave 34 (P1a): the new --band lines, the notes the update script prints,
  // the atoms (undefined: never written), whether $.state throws (an engine
  // without atoms), the panes opened, the Update press and each run's timeout.
  observe: string
  seat: string
  usage5h: string
  release: string
  update: string
  notes: { running: string; latest: string }
  state: Map<string, unknown>
  hasNoAtoms: boolean
  isUnenrolled: boolean
  opened: string[]
  press: () => Promise<{ exitCode: number; stdout: string }>
  timeouts: Map<string, number>
}

const ME = ['me', 'Noa Levi', 'Acme', 'member', 'Omer Katz', 'mbp-noa'].join('\t')
const SAVINGS_USD = ['savings', 'usd', '3.8', '46.2', '0', '0', '2026-10-08', '-', '-', '13', String(T0 + 300)].join('\t')
const SAVINGS_SUB = ['savings', 'api_value', '5.1', '40', '1400000', '9000000', '2026-10-08', '-', '-', '13', String(T0)].join('\t')

function bandOut(w: World): string {
  const lines = [`clock\t${w.now}\t10800`]
  if (w.me !== undefined) lines.push(w.me)
  if (w.savings !== undefined) lines.push(w.savings)
  for (const id of ORDER) {
    const m = w.methods[id] as M
    lines.push(['method', id, m.state, m.active, m.so, m.released, m.until, m.pending, m.fired].join('\t'))
  }
  // A line the band must never turn into a chip (required, gateway-side).
  lines.push(['method', 'cache_guard', 'on', 1, 0, 0, 0, 0, 0].join('\t'))
  lines.push(w.window, w.compactAt, w.handoff, 'gateway_host\tgw.example.test')
  lines.push(w.observe, w.seat, w.usage5h, w.release, w.update)
  return lines.join('\n')
}

function world(on: On, grant: string = 'high'): World {
  const env = new Map<string, string | undefined>()
  let reads = 0
  const methods: Record<string, M> = {}
  for (const id of ORDER) methods[id] = { state: 'on', active: 1, so: 1, released: 0, until: 0, pending: 0, fired: 0 }
  methods.handoff = { ...(methods.handoff as M), state: 'off', active: 0 }
  methods.subagent_sonnet = { ...(methods.subagent_sonnet as M), fired: 4 }
  const w: World = {
    argv: [],
    envSets: [],
    env,
    methods,
    me: ME,
    savings: SAVINGS_USD,
    window: 'window\t-\t0\thigh',
    settings: { effortLevel: 'medium', maxEffortLevel: 'high' },
    flag: {},
    parentArgs: '',
    compactAt: 'compact_at\t200000\t55',
    handoff: 'handoff\t-\t0\t0\t0',
    surfaces: ['terminal'],
    now: T0,
    bandReads: () => reads,
    clock: mock.clock(on, { now: T0 * 1000 }),
    sessionId: 'sess-test-1',
    toasts: [],
    files: [],
    recorded: [],
    limit: '',
    envNames: [],
    observe: 'observe\t-',
    seat: 'seat\t-',
    usage5h: 'usage5h\t-\t0',
    release: 'whatsnew\t0.8.0\t-',
    update: 'update\t-\tnone\t1',
    notes: { running: '', latest: '' },
    state: new Map<string, unknown>([['whatsNewSeenVersion', '0.8.0']]),
    hasNoAtoms: false,
    isUnenrolled: false,
    opened: [],
    press: async () => ({ exitCode: 0, stdout: 'Aionas savings 0.8.0 is installed. Restart Claude to use it.' }),
    timeouts: new Map<string, number>(),
  }
  on('state.get', ($, e) => {
    if (w.hasNoAtoms) throw new Error('no atoms on this engine')
    return { value: { value: w.state.get(e.key), version: 0 } } as never
  })
  on('state.set', ($, e) => {
    if (w.hasNoAtoms) throw new Error('no atoms on this engine')
    w.state.set(e.key, (e as { value: unknown }).value)
    return { value: { isSet: true, version: 1 } } as never
  })
  on('ui.open', ($, e) => {
    w.opened.push(e.id)
    return { value: { isOpen: true } } as never
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.id', () => ({ value: w.sessionId }))
  on('session.cwd', () => ({ value: '/work/my repo' }))
  on('session.surfaces', () => ({ value: w.surfaces }) as never)
  on('command.register', ($, e) => ({ value: { command: e.name } }))
  on('env.get', ($, e) => ({ value: env.get(e.name) }))
  on('settings.read', ($, e) => ({ value: e.source === 'flag' ? w.flag : w.settings }) as never)
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('ui.toast', ($, e) => {
    w.toasts.push(String(e.text))
    return { value: undefined }
  })
  // The engine's own band beneath the plugin (what next(e) draws).
  on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', props: {}, children: ['engine band'] }) as never)
  on('process.run', async ($, e) => {
    w.argv.push([...e.argv])
    const a = e.argv.join(' ')
    const script = (e.argv[1] ?? '').split('/').slice(-2).join('/')
    if (script !== '') w.timeouts.set(script, (e as { init?: { timeoutMs?: number } }).init?.timeoutMs ?? 0)
    if (a.includes('aionas-update.sh --notes')) {
      const which = e.argv.at(-1) === 'latest' ? 'latest' : 'running'
      return { value: { exitCode: 0, stdout: w.notes[which], stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
    }
    if (a.includes('aionas-update.sh')) {
      const r = await w.press()
      return { value: { exitCode: r.exitCode, stdout: r.stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
    }
    const last = e.argv.slice(-2)
    let stdout = ''
    let exitCode = 0
    if (e.argv[1] === '-c' && e.argv[2] === 'true') exitCode = w.files.includes(e.argv[0] as string) ? 0 : 127
    else if (a.includes('git-bash-path')) w.recorded.push(last[1] as string)
    else if (a.includes('lib/limit-guard.sh state')) stdout = w.limit
    else if (a.includes('effort-window.sh grant')) stdout = grant
    else if (a.includes('--subagent-start')) stdout = ''
    else if (a.includes('--subagent-model')) {
      const base = last[1] as string
      stdout = base !== '' ? base : w.methods.subagent_sonnet?.active === 1 ? 'sonnet' : '-'
    }
    else if (a.includes('ps -o args=')) stdout = w.parentArgs
    else if (a.includes('--band')) {
      reads += 1
      stdout = w.isUnenrolled ? '' : bandOut(w)
    } else if (a.includes('--end')) {
      const id = last[1] as string
      w.methods[id] = { ...(w.methods[id] as M), active: 1, until: 0 }
      stdout = `${id} is back on for you on this computer, from now (new and running sessions).`
    } else if (a.includes('aionas-bypass.sh') && last[1] === '1h') {
      const id = last[0] as string
      const m = w.methods[id] as M
      if (m.so === 1) {
        w.methods[id] = { ...m, active: 0, until: w.now + 3600 }
        stdout = `${id} is off for you for 1 hour, from now (new and running sessions). Recorded with Aionas.`
      } else {
        w.methods[id] = { ...m, pending: 1 }
        stdout = `${id}: sent for approval to your org admin or lead. It applies from your next session once approved.`
      }
    } else if (a.includes('aionas-bypass.sh')) stdout = 'unused_services is off for you for 1 hour, from now. Reason: debugging a flaky test.'
    else if (a.includes('handoff-wake.sh end')) {
      w.handoff = 'handoff\tended\t0\t0\t0'
      stdout = 'Done: no handoff doc will be written for this chat. A new message here takes it back.'
    } else if (a.includes('handoff-wake.sh prompt')) stdout = 'Continue the work described in the handoff document /h/handoff-sess-test-1.md. Read it fully first.'
    else if (a.includes('aionas-xhigh.sh')) {
      w.window = `window\txhigh\t${w.now + 600}\thigh`
      stdout = 'Higher effort is allowed for 10 minutes: sessions you open now start at their usual level, and you may raise them to xhigh (Extra) or max with /effort.'
    }
    return { value: { exitCode, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('env.set', ($, e) => {
    // The effort tests count only the effort variables (subagent_sonnet's are
    // read back from env).
    w.envNames.push(e.name)
    if (!e.name.includes('SUBAGENT_MODEL')) w.envSets.push(e.value)
    env.set(e.name, e.value)
    return { value: undefined }
  })
  return w
}

const textOf = (n: any): string =>
  typeof n === 'string'
    ? n
    : n === null || typeof n !== 'object'
      ? ''
      : n.type === 'Button' && (n.children ?? []).length === 0
        ? `[ ${String(n.props?.label ?? '')} ]`
        : (n.children ?? []).map(textOf).join('')

const scriptRuns =(w: World, script: string): string[][] => w.argv.filter(a => a.some(x => x.endsWith(script)))

async function start($: any): Promise<void> {
  await $.session.start({ cwd: '/tmp', surface: 'terminal', isInteractive: true })
}

async function measure($: any, tokens: number): Promise<void> {
  await $.session.measure({ context: { tokens, window: 1000000 }, rateLimits: [], changed: ['context'] })
}

async function step($: any, effort: string | undefined, agentId?: string): Promise<void> {
  const stream = $.turn.step({ turnId: 't1', index: 0, model: 'claude-opus-5-5', effort, messageCount: 1, agentId })
  for await (const _chunk of stream) {
    // drain
  }
}

function bottomStep(on: On, w: World, seen: (string | undefined)[]): void {
  on('turn.step', async function* ($, e) {
    seen.push(w.env.get('CLAUDE_CODE_EXTRA_BODY'))
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: 'end_turn', usage: null }
  })
}

// What a surface shows of a node: no hidden tip row, no hover card.
const shown = (n: any): string =>
  typeof n === 'string'
    ? n
    : n === null || typeof n !== 'object'
      ? ''
      : n.props?.position === 'absolute' || n.props?.display === 'none'
        ? ''
        : n.type === 'Button' && (n.children ?? []).length === 0
          ? `[ ${String(n.props?.label ?? '')} ]`
          : (n.children ?? []).map(shown).join('')

// The one line's parts as drawn, and the line as one string.
async function lineParts(ui: any): Promise<string[]> {
  const line = await ui.find({ key: 'aionas-line' })
  expect(line).toBeDefined()
  return (line.children ?? []).map(shown).filter((t: string) => t !== '')
}
const lineText = async (ui: any): Promise<string> => (await lineParts(ui)).join(' ')
const rowOf = async (ui: any, key: string): Promise<string | undefined> => {
  const n = await ui.find({ key })
  return n === undefined ? undefined : shown(n)
}
const cellsOf = (s: string): number => [...s].length

// The hover text of element `key`: on the desktop its card (absolute, hidden
// until hovered); on the terminal the hidden row under the band its scope
// reveals.
async function tipText(ui: any, key: string, surface: string): Promise<string> {
  if (surface === 'terminal') {
    let row: any
    const walk = (n: any): void => {
      if (n === null || typeof n !== 'object' || row !== undefined) return
      if (n.props?.key === `aionas-tip-${key}`) row = n
      for (const c of n.children ?? []) walk(c)
    }
    walk(await ui.drawn())
    expect(row).toBeDefined()
    return (row.children ?? []).map(textOf).join(' ')
  }
  const at = await ui.find({ key: `${key}-hover` })
  expect(at).toBeDefined()
  const card = (at.children ?? []).find((c: any) => c?.props?.position === 'absolute')
  expect(card).toBeDefined()
  return (card.children ?? []).map(textOf).join(' ')
}

const SAVINGS_BIG = ['savings', 'api_value', '12.5', '1472.25', '42000000', '1894400000', '2026-10-21', '-', '-', '30', String(T0)].join('\t')
const SAVINGS_NONE = ['savings', 'api_value', '-', '0', '-', '0', '2026-10-20', '61.2', '2100000', '0', String(T0)].join('\t')
const offByOrg = (w: World) => {
  for (const id of ORDER) w.methods[id] = { ...(w.methods[id] as M), state: 'off', active: 0 }
}
const at = ($: any, surface: string, columns: number, extra: Record<string, unknown> = {}) =>
  $.ui.mount({ ...BAND, surface, props: { ...BAND.props, bodyColumns: columns, ...extra } })

describe('band: one line (AIO-1150)', () => {
  test('all methods on and no alert: exactly the brand, the saving and ›; no chips, no "N savings on"', async ($, on) => {
    const w = world(on)
    w.methods.handoff = { ...(w.methods.handoff as M), state: 'on', active: 1 }
    await start($)
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await lineParts(ui)).toEqual(['aionas', 'saved ~$46.20 since 8 Oct', '›'])
      const all = (await rowOf(ui, 'aionas-band')) as string
      expect(all).toBe('aionassaved ~$46.20 since 8 Oct›')
      expect(all).not.toMatch(/savings on|sonnet|medium|handoff|unused|write/)
      for (const key of ['aionas-alert', 'aionas-off', 'aionas-update-row', 'aionas-whatsnew', 'aionas-more', 'aionas-compact'])
        expect(await ui.find({ key })).toBeUndefined()
      expect(await ui.find({ text: /👍|👎|Pause/ })).toBeUndefined()
      await ui.unmount()
    }
  })

  test('the whole line opens the side panel: every part of it is a press', async ($, on) => {
    const w = world(on)
    await start($)
    const ui = await at($, 'desktop', 100)
    for (const key of ['aionas-brand', 'aionas-saved', 'aionas-open']) await ui.press({ key })
    await w.clock.settle()
    expect(w.opened).toEqual(['aionas-panel', 'aionas-panel', 'aionas-panel'])
  })

  test('the saved figure reads 1.9B (fmtTokens has a B tier) and names the day it counts from', async ($, on) => {
    const w = world(on)
    w.savings = SAVINGS_BIG
    await start($)
    expect(fmtTokens(1_894_400_000)).toBe('1.9B')
    expect(fmtTokens(999_999_999)).toBe('1B')
    expect(fmtTokens(1_400_000)).toBe('1.4M')
    expect(fmtTokens(999_600)).toBe('1M')
    expect(fmtTokens(61_000)).toBe('61K')
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await lineText(ui)).toBe('aionas saved 1.9B tokens since 21 Oct ›')
      expect(await tipText(ui, 'aionas-saved', surface)).toContain('about $1472.25 at API prices')
      await ui.unmount()
    }
  })

  test('tiers by width: wide at 100, mid at 60, narrow at 40, each fitting on one line', async ($, on) => {
    const w = world(on)
    w.savings = SAVINGS_BIG
    await start($)
    expect([tierOf(100), tierOf(60), tierOf(40)]).toEqual(['wide', 'mid', 'narrow'])
    const want: Record<number, string> = {
      100: 'aionas saved 1.9B tokens since 21 Oct ›',
      60: 'aionas saved 1.9B tokens ›',
      40: 'aionas 1.9B saved ›',
    }
    for (const surface of SURFACES) {
      for (const cols of [100, 60, 40]) {
        const ui = await at($, surface, cols)
        const parts = await lineParts(ui)
        expect(parts.join(' ')).toBe(want[cols] as string)
        const gap = cols >= 46 ? 2 : 1
        expect(parts.reduce((n, p) => n + cellsOf(p), 0) + gap * (parts.length - 1)).toBeLessThanOrEqual(cols)
        await ui.unmount()
      }
    }
  })

  test('fresh install, nothing saved yet: "no saving yet", never "saved 0" and never a potential', async ($, on) => {
    const w = world(on)
    w.savings = SAVINGS_NONE
    await start($)
    for (const surface of SURFACES) {
      for (const cols of [100, 60, 40]) {
        const ui = await at($, surface, cols)
        expect(await lineText(ui)).toBe('aionas no saving yet ›')
        expect(shown(await ui.drawn())).not.toMatch(/saved 0|\$0|potential/)
        await ui.unmount()
      }
    }
  })

  test('an old server (no savings block): the brand and › only', async ($, on) => {
    const w = world(on)
    w.me = undefined
    w.savings = undefined
    await start($)
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await lineText(ui)).toBe('aionas ›')
      await ui.unmount()
    }
  })

  test('not enrolled: no band at all, as before', async ($, on) => {
    const w = world(on)
    w.isUnenrolled = true
    await start($)
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await ui.find({ text: /aionas/ })).toBeUndefined()
      expect(await ui.find({ type: 'Text', text: 'engine band' })).toBeDefined()
      await ui.unmount()
    }
  })

  test('nothing of the design preview ships: no state switcher, no old/current toggle, no sample data', async ($, on) => {
    const w = world(on)
    w.update = 'update\t0.8.1\tavailable\t1'
    await start($)
    for (const surface of SURFACES) {
      for (const cols of [100, 60, 40]) {
        const ui = await at($, surface, cols)
        const tree = JSON.stringify(await ui.drawn())
        expect(tree).not.toMatch(/preview|show current band|hide current|"old"|hide old|lab-|Tal Chaim|tal-mbp|aionas-gateway-Vb/)
        await ui.unmount()
      }
    }
  })

  test('hasSurvey: the band yields to the survey; cache_guard is never drawn', async ($, on) => {
    world(on)
    await start($)
    for (const surface of SURFACES) {
      const ui = await $.ui.mount({ ...BAND, surface, props: { ...BAND.props, hasSurvey: true } })
      expect(await ui.find({ text: /aionas/ })).toBeUndefined()
      expect(await ui.find({ type: 'Text', text: 'engine band' })).toBeDefined()
      await ui.unmount()
      const band = await at($, surface, 100)
      expect(shown(await band.drawn())).not.toMatch(/cache/)
      await band.unmount()
    }
  })

  test('every element has hover info; the hover settings are one constant (300 ms wanted)', async ($, on) => {
    const w = world(on)
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 0, until: T0 + 3600 }
    w.update = 'update\t0.8.1\tavailable\t1'
    w.state.set('whatsNewSeenVersion', '0.7.0')
    w.limit = 'limit\twarn\tfive_hour\t86\t' + String(T0 + 7200)
    expect(HOVER.delayMs).toBe(300)
    expect(HOVER.maxWidth).toBe(52)
    await start($)
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      for (const key of ['aionas-brand', 'aionas-saved', 'aionas-whatsnew', 'aionas-open', 'aionas-off', 'aionas-back-on', 'aionas-update-what', 'aionas-update', 'aionas-alert-head', 'aionas-sonnet'])
        expect((await tipText(ui, key, surface)).length).toBeGreaterThan(10)
      expect(await tipText(ui, 'aionas-brand', surface)).toContain('Noa Levi · Acme · via subscription')
      await ui.unmount()
    }
  })
})

describe('band: observe only (W34-6)', () => {
  const observing = (w: World) => {
    offByOrg(w)
    w.observe = 'observe\t42000000'
    w.usage5h = `usage5h\t34\t${T0 + 3 * 3600}`
    w.seat = 'seat\tteam_premium'
  }

  test('every method off by the organization: tokens today, the 5-hour % and the seat, then ›; never a saving', async ($, on) => {
    const w = world(on)
    observing(w)
    w.savings = SAVINGS_BIG
    await start($)
    const want: Record<number, string> = {
      100: 'aionas 42M tokens today 5-hour 34% Team premium ›',
      60: 'aionas 42M tokens today 5h 34% Team premium ›',
      40: 'aionas 42M today 5h 34% Team+ ›',
    }
    for (const surface of SURFACES) {
      for (const cols of [100, 60, 40]) {
        const ui = await at($, surface, cols)
        const parts = await lineParts(ui)
        expect(parts.join(' ')).toBe(want[cols] as string)
        const gap = cols >= 46 ? 2 : 1
        expect(parts.reduce((n, p) => n + cellsOf(p), 0) + gap * (parts.length - 1)).toBeLessThanOrEqual(cols)
        expect(shown(await ui.drawn())).not.toMatch(/saved|saving|potential|\$/)
        await ui.unmount()
      }
    }
    const ui = await at($, 'desktop', 100)
    expect(await tipText(ui, 'aionas-5h', 'desktop')).toContain("5-hour window is used: 34%. It resets at 16:00.")
    expect(await tipText(ui, 'aionas-today', 'desktop')).toContain('on this computer')
    expect(await tipText(ui, 'aionas-seat', 'desktop')).toContain('Your Claude seat')
  })

  test('a figure that is not known is left out, never drawn as 0', async ($, on) => {
    const w = world(on)
    offByOrg(w)
    await start($)
    for (const surface of SURFACES) {
      for (const cols of [100, 60, 40]) {
        const ui = await at($, surface, cols)
        expect(await lineText(ui)).toBe(cols >= 46 ? 'aionas savings off by your organization ›' : 'aionas observing ›')
        expect(shown(await ui.drawn())).not.toMatch(/ 0 |0%|0 tokens/)
        await ui.unmount()
      }
    }
    w.observe = 'observe\t0'
    w.usage5h = 'usage5h\t-\t0'
    await w.clock.advance(30_000)
    const ui = await at($, 'terminal', 100)
    expect(await lineText(ui)).toBe('aionas savings off by your organization ›')
  })

  test('a released method counts as off; a method you turned off for a while does not make it observe only', async ($, on) => {
    const w = world(on)
    observing(w)
    w.methods.write_minimum = { ...(w.methods.write_minimum as M), state: 'off', active: 0, released: 1 }
    await start($)
    let ui = await at($, 'terminal', 100)
    expect(await lineText(ui)).toContain('42M tokens today')
    await ui.unmount()
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), state: 'on', active: 0, until: T0 + 3600 }
    await w.clock.advance(30_000)
    ui = await at($, 'terminal', 100)
    expect(await lineText(ui)).toBe('aionas saved ~$46.20 since 8 Oct ›')
  })

  test('tokens used today: each ended turn\'s usage (main loop and sub-agents) goes to the next read; a failed read keeps it', async ($, on) => {
    const w = world(on)
    on('turn.complete', ($, e) => ({ text: e.answer }))
    await start($)
    await w.clock.settle()
    const usage = { input_tokens: 1000, output_tokens: 200, cache_read_input_tokens: 5000, cache_creation_input_tokens: 300, model: 'claude-opus-5-5' }
    expect(turnTokens(usage)).toBe(6500)
    expect(turnTokens(undefined)).toBe(0)
    expect(turnTokens({ input_tokens: -5, output_tokens: 'x' })).toBe(0)
    await $.turn.complete({ turnId: 't1', reason: 'answer', answer: '', durationMs: 1, isAborted: false, usage, agentId: 'agent-1' } as never)
    await $.turn.complete({ turnId: 't2', reason: 'answer', answer: '', durationMs: 1, isAborted: false, usage } as never)
    await w.clock.settle()
    const reads = w.argv.filter(a => a.includes('--band'))
    expect(reads.at(-1)?.slice(-3)).toEqual(['--band', '--add-tokens', '13000'])
    expect(reads.filter(a => a.includes('--add-tokens')).length).toBe(1)
    await w.clock.advance(30_000)
    expect(w.argv.filter(a => a.includes('--band')).at(-1)?.slice(-1)).toEqual(['--band'])
  })
})

describe('band: one alert at most (AIO-1150)', () => {
  const handoffOn = (w: World) => (w.methods.handoff = { ...(w.methods.handoff as M), state: 'on', active: 1 })

  test('Compact never shows under 150K; at 150K the row is what (amber) and "Compact ›" with the agreed reason', async ($, on) => {
    const w = world(on)
    await start($)
    expect(COMPACT_MIN).toBe(150_000)
    await measure($, 149_999)
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await ui.find({ key: 'aionas-alert' })).toBeUndefined()
      expect(await ui.find({ key: 'aionas-compact' })).toBeUndefined()
      await ui.unmount()
    }
    await measure($, 211_000)
    for (const surface of SURFACES) {
      for (const [cols, head] of [[100, '▲ 211K in this chat'], [60, '▲ 211K chat'], [40, '▲ 211K']] as const) {
        const ui = await at($, surface, cols)
        expect(await rowOf(ui, 'aionas-alert')).toBe(`${head}Compact ›`)
        await ui.unmount()
      }
      const ui = await at($, surface, 100)
      expect(await tipText(ui, 'aionas-compact', surface)).toBe(
        'Every turn re-reads all 211K tokens of this chat. Compacting brings it to about 40K, so each next turn is about 171K lighter.',
      )
      await ui.unmount()
      const working = await at($, surface, 100, { isWorking: true })
      expect(await working.find({ key: 'aionas-compact' })).toBeUndefined()
      expect(await working.find({ key: 'aionas-alert' })).toBeDefined()
      await working.unmount()
    }
    expect(w.argv.some(a => a.includes('compact'))).toBe(false)
  })

  test('limit > cold > big chat: only one row at a time, each with its agreed reason', async ($, on) => {
    const w = world(on)
    handoffOn(w)
    w.limit = 'limit\twarn\tfive_hour\t86\t' + String(T0 + 7200)
    w.handoff = `handoff\tdelivered\t0\t${T0 - 20 * 60}\t1`
    await start($)
    await measure($, 211_000)
    const rows = async (ui: any): Promise<number> => (await ui.findAll({ key: 'aionas-alert' })).length
    let ui = await at($, 'terminal', 100)
    expect(await rows(ui)).toBe(1)
    expect(await rowOf(ui, 'aionas-alert')).toBe('▲ 5-hour window 86% · resets 15:00Switch to Sonnet ›')
    expect(await tipText(ui, 'aionas-sonnet', 'terminal')).toBe(
      'Your 5-hour window is at 86% and resets at 15:00. Sonnet uses less of it, so you can keep working until then. Aionas never changes your model by itself.',
    )
    await ui.press({ key: 'aionas-sonnet' })
    expect(w.toasts.at(-1)).toBe('To switch, type /model sonnet. Aionas never changes your model by itself.')
    expect(w.envNames.filter(n => /MODEL/.test(n) && !n.includes('SUBAGENT'))).toEqual([])
    await ui.unmount()

    w.limit = ''
    await w.clock.advance(30_000)
    ui = await at($, 'terminal', 100)
    expect(await rows(ui)).toBe(1)
    expect(await rowOf(ui, 'aionas-alert')).toBe('◷ cold for 20 minNew chat ›')
    expect(await tipText(ui, 'aionas-new-chat', 'terminal')).toBe(
      'Opens a new conversation from the handoff doc already written for this chat: it starts from about 3K tokens. Going on here re-reads all 211K. This chat is kept, so you can come back to it.',
    )
    await ui.unmount()

    w.handoff = 'handoff\t-\t0\t0\t0'
    await w.clock.advance(30_000)
    ui = await at($, 'terminal', 100)
    expect(await rows(ui)).toBe(1)
    expect(await rowOf(ui, 'aionas-alert')).toBe('▲ 211K in this chatCompact ›')
  })
})

describe('band: off by you, and back on', () => {
  test('a method you turned off: named with its end time and "back on"; the press ends it with --end', async ($, on) => {
    const w = world(on)
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 0, until: T0 + 3600 }
    await start($)
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await rowOf(ui, 'aionas-off-hover')).toBe('○ sonnet sub-agents off by you until 14:00')
      expect(await rowOf(ui, 'aionas-back-on-hover')).toBe('back on')
      expect(await tipText(ui, 'aionas-off', surface)).toContain('turns back on by itself at 14:00')
      await ui.unmount()
    }
    const ui = await at($, 'terminal', 40)
    expect(await rowOf(ui, 'aionas-off-hover')).toBe('○ sonnet sub-agents off')
    await ui.press({ key: 'aionas-back-on' })
    await w.clock.settle()
    expect(w.argv.find(a => a.includes('--end'))?.slice(-2)).toEqual(['--end', 'subagent_sonnet'])
    expect(w.toasts.at(-1)).toMatch(/is back on for you/)
    expect(await ui.find({ key: 'aionas-off' })).toBeUndefined()
  })

  test('a request the admin must approve: request pending, no "back on"; effort turned off has no "back on"', async ($, on) => {
    const w = world(on)
    w.methods.unused_services = { ...(w.methods.unused_services as M), pending: 1 }
    await start($)
    let ui = await at($, 'terminal', 100)
    expect(await rowOf(ui, 'aionas-pending-hover')).toBe('◌ unused tools off off · request pending')
    expect(await ui.find({ key: 'aionas-back-on' })).toBeUndefined()
    await ui.unmount()
    w.methods.unused_services = { ...(w.methods.unused_services as M), pending: 0 }
    w.methods.effort_default = { ...(w.methods.effort_default as M), active: 0, until: T0 + 3600 }
    await w.clock.advance(30_000)
    ui = await at($, 'terminal', 100)
    expect(await rowOf(ui, 'aionas-off-hover')).toBe('○ medium effort off by you until 14:00')
    expect(await ui.find({ key: 'aionas-back-on' })).toBeUndefined()
  })

  test('the higher-effort window shows its countdown and moves every 15 s', async ($, on) => {
    const w = world(on)
    w.window = `window\txhigh\t${T0 + 600}\thigh`
    await start($)
    const ui = await at($, 'terminal', 100)
    expect(await rowOf(ui, 'aionas-window-hover')).toBe('◆ higher effort allowed · 10:00 left')
    w.now += 15
    await w.clock.advance(15_000)
    expect(await rowOf(ui, 'aionas-window-hover')).toBe('◆ higher effort allowed · 9:45 left')
  })
})

describe("band: What's new, once per version (AIO-1150)", () => {
  const NOTES = ['version\t0.8.0', 'item\tA calmer band with a side panel', 'item\tUpdates wait for you'].join('\n')

  test('a fresh install records its version silently and shows nothing', async ($, on) => {
    const w = world(on)
    w.state = new Map()
    w.release = 'whatsnew\t0.8.0\t-'
    await start($)
    await w.clock.settle()
    expect(w.state.get('whatsNewSeenVersion')).toBe('0.8.0')
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await ui.find({ key: 'aionas-whatsnew' })).toBeUndefined()
      await ui.unmount()
    }
  })

  test('after an update: the marker, the card with that version\'s CHANGELOG items, and "Got it" hides both for good', async ($, on) => {
    const w = world(on)
    w.state = new Map()
    w.release = 'whatsnew\t0.8.0\t0.7.0'
    w.notes.running = NOTES
    await start($)
    await w.clock.settle()
    expect(w.state.get('whatsNewSeenVersion')).toBe('0.7.0')
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await rowOf(ui, 'aionas-whatsnew-hover')).toBe('✦ new look in 0.8.0 · see what changed')
      expect(await tipText(ui, 'aionas-whatsnew', surface)).toContain('Version 0.8.0 arrived on this computer')
      await ui.unmount()
    }
    expect((await at($, 'terminal', 60).then(u => rowOf(u, 'aionas-whatsnew-hover')))).toBe("✦ 0.8.0: what's new")
    const ui = await at($, 'desktop', 100)
    expect(await ui.find({ key: 'aionas-whatsnew-card' })).toBeUndefined()
    await ui.press({ key: 'aionas-whatsnew' })
    expect(await rowOf(ui, 'aionas-whatsnew-card')).toBe("What's new in 0.8.0• A calmer band with a side panel• Updates wait for you[ Got it ]")
    expect(await ui.find({ text: /update ›|Update ›/ })).toBeUndefined()
    await ui.press({ key: 'aionas-got-it' })
    await w.clock.settle()
    expect(w.state.get('whatsNewSeenVersion')).toBe('0.8.0')
    expect(await ui.find({ key: 'aionas-whatsnew' })).toBeUndefined()
    expect(await ui.find({ key: 'aionas-whatsnew-card' })).toBeUndefined()
    // A new session: still nothing.
    await start($)
    await w.clock.settle()
    const again = await at($, 'terminal', 100)
    expect(await again.find({ key: 'aionas-whatsnew' })).toBeUndefined()
  })

  test('a seen version older than the running one shows the marker; the card degrades to one line without notes', async ($, on) => {
    const w = world(on)
    w.state.set('whatsNewSeenVersion', '0.7.0')
    w.notes.running = ''
    await start($)
    const ui = await at($, 'terminal', 100)
    await ui.press({ key: 'aionas-whatsnew' })
    expect(await rowOf(ui, 'aionas-whatsnew-card')).toBe("What's new in 0.8.0Version 0.8.0 is installed. Its notes are in the plugin's CHANGELOG.[ Got it ]")
  })
})

describe('band: the update marker (AIO-1146)', () => {
  const NOTES = ['version\t0.8.1', 'item\tThe saved figure reads 1.9B', 'item\tUpdates wait for you'].join('\n')

  test('none: no marker when the marketplace has only the running version (no false positive)', async ($, on) => {
    const w = world(on)
    await start($)
    for (const update of ['update\t-\tnone\t1', 'update\t0.8.0\tnone\t1']) {
      w.update = update
      await w.clock.advance(30_000)
      for (const surface of SURFACES) {
        const ui = await at($, surface, 100)
        expect(await ui.find({ key: 'aionas-update-row' })).toBeUndefined()
        expect(shown(await ui.drawn())).not.toMatch(/Update|update/)
        await ui.unmount()
      }
    }
  })

  test('available: names the version, the hover lists its release notes, and the button updates', async ($, on) => {
    const w = world(on)
    w.update = 'update\t0.8.1\tavailable\t1'
    w.notes.latest = NOTES
    let release: (r: { exitCode: number; stdout: string }) => void = () => undefined
    w.press = () => new Promise(r => (release = r))
    await start($)
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await rowOf(ui, 'aionas-update-row')).toBe('Update available · 0.8.1Update ›')
      expect(await tipText(ui, 'aionas-update', surface)).toContain("What's new in 0.8.1")
      expect(await tipText(ui, 'aionas-update', surface)).toContain('The saved figure reads 1.9B')
      await ui.unmount()
    }
    const ui = await at($, 'terminal', 100)
    const pressing = ui.press({ key: 'aionas-update' })
    await w.clock.settle()
    expect(await rowOf(ui, 'aionas-updating-hover')).toBe('Updating…')
    expect(await ui.find({ key: 'aionas-update' })).toBeUndefined()
    w.update = 'update\t0.8.1\tinstalled\t1'
    release({ exitCode: 0, stdout: 'Aionas savings 0.8.1 is installed. Restart Claude to use it.' })
    await pressing
    await w.clock.settle()
    const run = w.argv.find(a => (a[1] ?? '').endsWith('commands/aionas-update.sh') && a.length === 2)
    expect(run).toBeDefined()
    expect(w.timeouts.get('commands/aionas-update.sh')).toBeGreaterThanOrEqual(120_000)
    expect(w.toasts.at(-1)).toBe('Aionas savings 0.8.1 is installed. Restart Claude to use it.')
    expect(await rowOf(ui, 'aionas-update-done-hover')).toBe('✓ 0.8.1 installed · restart Claude to use it')
    expect(await ui.find({ key: 'aionas-update' })).toBeUndefined()
  })

  test('failed: one plain line that this version keeps working, and the button comes back', async ($, on) => {
    const w = world(on)
    w.update = 'update\t0.8.1\tavailable\t1'
    w.press = async () => {
      w.update = 'update\t0.8.1\tfailed\t1'
      return { exitCode: 1, stdout: 'The update did not finish. This version keeps working, and you can try again.' }
    }
    await start($)
    const ui = await at($, 'desktop', 100)
    await ui.press({ key: 'aionas-update' })
    await w.clock.settle()
    expect(w.toasts.at(-1)).toMatch(/This version keeps working/)
    expect(await rowOf(ui, 'aionas-update-row')).toBe('update failed · this version keeps workingUpdate ›')
    expect(await ui.find({ key: 'aionas-update' })).toBeDefined()
  })

  test('the self-check did not pass: the marker shows, the button does not', async ($, on) => {
    const w = world(on)
    w.update = 'update\t0.8.1\tavailable\t0'
    await start($)
    for (const surface of SURFACES) {
      const ui = await at($, surface, 100)
      expect(await rowOf(ui, 'aionas-update-row')).toBe('Update available · 0.8.1')
      expect(await ui.find({ key: 'aionas-update' })).toBeUndefined()
      await ui.unmount()
    }
  })
})

describe('band: /compact once per press, and what it saved (AIO-1022, AIO-1023)', () => {
  const handoffOn = (w: World) => (w.methods.handoff = { ...(w.methods.handoff as M), state: 'on', active: 1 })
  const counts = (w: World): string[][] => w.argv.filter(a => a.includes('--count'))
  const compactRuns = (on: On): { n: number } => {
    const r = { n: 0 }
    on('command.run', { command: 'compact' }, () => {
      r.n += 1
      return { text: 'compacted' }
    })
    return r
  }
  const warn = async ($: any, w: World): Promise<void> => {
    handoffOn(w)
    await start($)
    await measure($, 209000)
  }

  test('four presses give one command.run and one count; "Compacting…" replaces the button on both surfaces', async ($, on) => {
    const w = world(on)
    const c = compactRuns(on)
    await warn($, w)
    const ui = await $.ui.mount({ ...BAND, surface: 'desktop' })
    await Promise.all([1, 2, 3, 4].map(() => ui.press({ key: 'aionas-compact' }).catch(() => undefined)))
    for (let i = 0; i < 3; i++) await ui.press({ key: 'aionas-compact' }).catch(() => undefined)
    await w.clock.settle()
    expect(c.n).toBe(1)
    expect(counts(w).length).toBe(1)
    expect(counts(w)[0]?.slice(-3)).toEqual(['--count', 'handoff', 'compact_pressed'])
    expect(await ui.find({ key: 'aionas-compact' })).toBeUndefined()
    expect(await ui.find({ type: 'Text', text: 'Compacting…' })).toBeDefined()
    const term = await $.ui.mount({ ...BAND, surface: 'terminal' })
    expect(await term.find({ type: 'Text', text: 'Compacting…' })).toBeDefined()
  })

  test('the context size falling draws the line once, the alert goes, and it is not in the saved figure', async ($, on) => {
    const w = world(on)
    compactRuns(on)
    await warn($, w)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    await ui.press({ key: 'aionas-compact' })
    await w.clock.settle()
    await measure($, 26000)
    const line = 'Compacted: 209K → 26K tokens, about 183K fewer tokens on each next turn'
    for (const surface of SURFACES) {
      const u = await $.ui.mount({ ...BAND, surface })
      expect(await u.find({ type: 'Text', text: line })).toBeDefined()
      expect(await u.find({ key: 'aionas-alert' })).toBeUndefined()
      expect(await lineText(u)).toBe('aionas saved ~$46.20 since 8 Oct ›')
      await u.unmount()
    }
    await measure($, 40000)
    expect(textOf(await ui.drawn()).split('Compacted:').length).toBe(2)
    expect(counts(w).length).toBe(1)
  })

  test('a failed /compact gives the button back and counts nothing', async ($, on) => {
    const w = world(on)
    on('command.run', { command: 'compact' }, () => {
      throw new Error('refused')
    })
    await warn($, w)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    await ui.press({ key: 'aionas-compact' })
    await w.clock.settle()
    expect(await ui.find({ key: 'aionas-compact' })).toBeDefined()
    expect(counts(w).length).toBe(0)
    expect(w.toasts.at(-1)).toMatch(/did not run/)
  })

  test('context still above 150K after the run: the button returns, and a second press runs again', async ($, on) => {
    const w = world(on)
    const c = compactRuns(on)
    await warn($, w)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    await ui.press({ key: 'aionas-compact' })
    await w.clock.advance(10_500)
    expect(await ui.find({ key: 'aionas-compact' })).toBeDefined()
    await ui.press({ key: 'aionas-compact' })
    expect(c.n).toBe(2)
  })

  test('a /compact the person types is not counted and draws no line', async ($, on) => {
    const w = world(on)
    compactRuns(on)
    await warn($, w)
    await $.command.run({ command: 'compact' })
    await measure($, 26000)
    expect(counts(w).length).toBe(0)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    expect(await ui.find({ type: 'Text', text: /Compacted:/ as never })).toBeUndefined()
  })
})

describe('band: the handoff (AIO-874)', () => {
  const handoffOn = (w: World) => (w.methods.handoff = { ...(w.methods.handoff as M), state: 'on', active: 1 })

  test('idle above the threshold: minutes left until the doc (quiet, no big-chat row meanwhile), and Done stops it', async ($, on) => {
    const w = world(on)
    handoffOn(w)
    w.handoff = `handoff\tarmed\t${T0 + 42 * 60 + 10}\t0\t0`
    await start($)
    await measure($, 120000)
    for (const surface of SURFACES) {
      const ui = await $.ui.mount({ ...BAND, surface })
      expect(await rowOf(ui, 'aionas-alert')).toBe('◷ handoff doc in 43 min if idleDone with this chat ›')
      expect(await tipText(ui, 'aionas-handoff-done', surface)).toContain('A new message here takes it back')
      await ui.unmount()
    }
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    w.now += 15 * 60
    await w.clock.advance(15_000)
    expect(await rowOf(ui, 'aionas-alert')).toBe('◷ handoff doc in 28 min if idleDone with this chat ›')
    await ui.press({ key: 'aionas-handoff-done' })
    await w.clock.settle()
    expect(scriptRuns(w, 'hooks/handoff-wake.sh').at(-1)?.slice(-2)).toEqual(['end', 'sess-test-1'])
    expect(w.toasts.at(-1)).toMatch(/^Done: no handoff doc/)
    expect(await ui.find({ key: 'aionas-alert' })).toBeUndefined()
  })

  test('a timer of an older version (no deadline) counts down from its arm time + the idle minutes', async ($, on) => {
    const w = world(on)
    handoffOn(w)
    w.handoff = `handoff\tarmed\t0\t0\t0\t${T0 - 5 * 60}`
    await start($)
    const ui = await $.ui.mount({ ...BAND, surface: 'desktop' })
    expect(await rowOf(ui, 'aionas-alert')).toBe('◷ handoff doc in 50 min if idleDone with this chat ›')
  })

  test('a reloaded module whose session.start has not run still reads with this session id', async ($, on) => {
    const w = world(on)
    const r = await $.command.run({ command: 'aionas-done', args: '' } as never)
    expect((r as any).text).toMatch(/^Done: no handoff doc/)
    expect(scriptRuns(w, 'hooks/handoff-wake.sh').at(-1)?.slice(-2)).toEqual(['end', 'sess-test-1'])
  })

  test('/aionas-done does the same without a model turn', async ($, on) => {
    const w = world(on)
    await start($)
    const r = await $.command.run({ command: 'aionas-done', args: '' } as never)
    expect((r as any).text).toMatch(/^Done: no handoff doc/)
    expect(scriptRuns(w, 'hooks/handoff-wake.sh').at(-1)?.slice(-2)).toEqual(['end', 'sess-test-1'])
  })

  test('after the doc: minutes left until cold; once cold, "New chat ›" continues in a new conversation (terminal)', async ($, on) => {
    const w = world(on)
    handoffOn(w)
    const commands: string[] = []
    const fills: string[] = []
    on('command.run', { command: 'clear' }, () => {
      commands.push('clear')
      w.sessionId = 'sess-test-2'
      return { text: '' }
    })
    on('prompt.fill', ($, e) => {
      fills.push(e.text)
      return { isFilled: true, text: e.text, cursor: e.text.length } as never
    })
    w.handoff = `handoff\tdelivered\t0\t${T0 + 30 * 60}\t1`
    await start($)
    await measure($, 120000)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    expect(await rowOf(ui, 'aionas-alert')).toBe('◷ handoff doc written · cold in 30 min')
    w.now += 31 * 60
    await w.clock.advance(15_000)
    await measure($, 209000)
    expect(await rowOf(ui, 'aionas-alert')).toBe('◷ cold for 1 minNew chat ›')
    await ui.press({ key: 'aionas-new-chat' })
    await w.clock.advance(500)
    expect(commands).toEqual(['clear'])
    expect(fills).toEqual(['Continue the work described in the handoff document /h/handoff-sess-test-1.md. Read it fully first.'])
    expect(w.toasts.at(-1)).toBe('New conversation: press Enter to start it. The old one is kept: /resume sess-test-1 goes back to it.')
    await measure($, 12000)
    expect(await ui.find({ type: 'Text', text: 'New conversation: 209K → 12K tokens, about 197K fewer tokens on each next turn' })).toBeDefined()
  })

  test('in the desktop app, "New chat ›" opens a session of its own through the app link; this one stays', async ($, on) => {
    const w = world(on)
    handoffOn(w)
    let clears = 0
    on('command.run', { command: 'clear' }, () => {
      clears += 1
      return { text: '' }
    })
    w.handoff = `handoff\tdelivered\t0\t${T0 - 60}\t1`
    await start($)
    await measure($, 209000)
    const ui = await $.ui.mount({ ...BAND, surface: 'desktop' })
    expect(await tipText(ui, 'aionas-new-chat', 'desktop')).toContain('This chat is kept')
    await ui.press({ key: 'aionas-new-chat' })
    await w.clock.settle()
    const opened = scriptRuns(w, 'hooks/handoff-wake.sh').at(-1) as string[]
    expect(opened.slice(-2, -1)).toEqual(['open-app'])
    const url = new URL(opened.at(-1) as string)
    expect(url.protocol + url.host + url.pathname).toBe('claude:code/new')
    expect(url.searchParams.get('folder')).toBe('/work/my repo')
    expect(clears).toBe(0)
    expect(w.toasts.at(-1)).toMatch(/^A new session opened with the handoff doc/)
    expect(await ui.find({ type: 'Text', text: "Continued in a new conversation: it starts without this chat's 209K tokens." })).toBeDefined()
  })

  test('no doc yet, handoff off, or done: no handoff row', async ($, on) => {
    const w = world(on)
    w.handoff = `handoff\tdelivered\t0\t${T0 + 600}\t0`
    handoffOn(w)
    await start($)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    expect(await ui.find({ key: 'aionas-alert' })).toBeUndefined()
    w.handoff = `handoff\tarmed\t${T0 + 600}\t0\t0`
    w.methods.handoff = { ...(w.methods.handoff as M), active: 0 }
    await w.clock.advance(30_000)
    expect(await ui.find({ key: 'aionas-alert' })).toBeUndefined()
  })
})

describe('band: reading the facts', () => {
  test('the band refreshes every 30 s and after a main-loop turn', async ($, on) => {
    const w = world(on)
    const clock = w.clock
    on('turn.complete', ($, e) => ({ text: e.answer }))
    await start($)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    const n = w.bandReads()
    w.savings = SAVINGS_USD.replace('\t46.2\t', '\t50.25\t')
    await clock.advance(30_000)
    expect(w.bandReads()).toBe(n + 1)
    expect(await lineText(ui)).toBe('aionas saved ~$50.25 since 8 Oct ›')
    await $.turn.complete({ turnId: 't1', reason: 'answer', answer: '', durationMs: 1, isAborted: false })
    await clock.settle()
    expect(w.bandReads()).toBe(n + 2)
    await clock.advance(20_000)
    expect(w.bandReads()).toBe(n + 3)
  })

  test('the 30 s read runs while a surface draws, interactive or not (the desktop app), and never headless', async ($, on) => {
    const w = world(on)
    w.surfaces = []
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    const n = w.bandReads()
    await w.clock.advance(30_000)
    expect(w.bandReads()).toBe(n)
    w.surfaces = ['desktop']
    await w.clock.advance(30_000)
    expect(w.bandReads()).toBe(n + 1)
  })

  test('a band drawn on a surface the roster does not list still reads every 30 s', async ($, on) => {
    const w = world(on)
    w.surfaces = []
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    const ui = await $.ui.mount({ ...BAND, surface: 'desktop' })
    expect(await ui.find({ key: 'aionas-open' })).toBeDefined()
    const n = w.bandReads()
    await w.clock.advance(30_000)
    expect(w.bandReads()).toBe(n + 1)
  })
})

describe('commands', () => {
  test('/aionas-bypass runs the script by argument vector and prints its line', async ($, on) => {
    const w = world(on)
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    const r = await $.command.run({ command: 'aionas-bypass', args: 'unused_services 2h debugging a flaky test; rm x' } as never)
    expect(r.text).toContain('unused_services is off')
    const ran = w.argv.find(a => a.some(x => x.endsWith('commands/aionas-bypass.sh')) && a.includes('unused_services'))
    expect(ran?.slice(2)).toEqual(['unused_services', '2h', 'debugging', 'a', 'flaky', 'test;', 'rm', 'x'])
  })

  test('/aionas-xhigh runs the script and prints its line', async ($, on) => {
    world(on)
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    const r = await $.command.run({ command: 'aionas-xhigh', args: 'max because' } as never)
    expect(r.text).toContain('Higher effort is allowed for 10 minutes')
  })
})

describe('effort grant', () => {
  test('a high session never touches CLAUDE_CODE_EXTRA_BODY, and /effort goes to Claude Code', async ($, on) => {
    const w = world(on, 'high')
    const seen: (string | undefined)[] = []
    bottomStep(on, w, seen)
    let engineEffort = 0
    on('command.run', { command: 'effort' }, () => {
      engineEffort += 1
      return { text: "Effort 'xhigh' exceeds the cap" }
    })
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    await step($, 'high')
    expect(seen).toEqual([undefined])
    expect(w.envSets).toEqual([])
    await $.command.run({ command: 'effort', args: 'xhigh' } as never)
    expect(engineEffort).toBe(1)
  })

  test('under the install pin CLAUDE_CODE_EFFORT_LEVEL=high, /effort moves the pin for this session and goes to Claude Code', async ($, on) => {
    const w = world(on, 'high')
    w.env.set('CLAUDE_CODE_EFFORT_LEVEL', 'high')
    const engine: string[] = []
    on('command.run', { command: 'effort' }, ($, e) => {
      engine.push(`${e.args}:${w.env.get('CLAUDE_CODE_EFFORT_LEVEL')}`)
      return { text: 'ok' }
    })
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    await $.command.run({ command: 'effort', args: 'low' } as never)
    await $.command.run({ command: 'effort', args: 'xhigh' } as never)
    await $.command.run({ command: 'effort', args: 'nonsense' } as never)
    await $.command.run({ command: 'effort', args: 'auto' } as never)
    // Claude Code sees the pin equal to the pick (xhigh is then clamped by
    // maxEffortLevel); auto lifts the pin; an unknown word changes nothing.
    expect(engine).toEqual(['low:low', 'xhigh:xhigh', 'nonsense:xhigh', 'auto:undefined'])
    expect(w.envSets).toEqual(['low', 'xhigh', undefined])
  })

  test('without the pin, /effort never sets CLAUDE_CODE_EFFORT_LEVEL; a granted session keeps the pin as it is', async ($, on) => {
    const w = world(on, 'xhigh')
    on('command.run', { command: 'effort' }, () => ({ text: 'ok' }))
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    await $.command.run({ command: 'effort', args: 'low' } as never)
    expect(w.envSets).toEqual([])
    w.env.set('CLAUDE_CODE_EFFORT_LEVEL', 'high')
    const r = await $.command.run({ command: 'effort', args: 'max' } as never)
    expect(r.text).toContain('Set effort level to max')
    expect(w.envSets).toEqual([])
  })

  test('a session opened in a window starts at its usual level; /effort max, xhigh raise it; /effort high goes back to Claude Code', async ($, on) => {
    const w = world(on, 'xhigh')
    const seen: (string | undefined)[] = []
    bottomStep(on, w, seen)
    const engine: string[] = []
    on('command.run', { command: 'effort' }, ($, e) => {
      engine.push(e.args)
      return { text: 'engine' }
    })
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    await step($, 'medium')
    expect(seen).toEqual([undefined])
    expect(w.envSets).toEqual([])
    const r = await $.command.run({ command: 'effort', args: 'max' } as never)
    expect(r.text).toContain('Set effort level to max')
    await step($, 'high')
    await step($, 'high', 'agent-1')
    await $.command.run({ command: 'effort', args: 'xhigh' } as never)
    await step($, 'high')
    await $.command.run({ command: 'effort', args: 'high' } as never)
    await step($, 'high')
    expect(seen).toEqual([
      undefined,
      '{"output_config":{"effort":"max"}}',
      undefined,
      '{"output_config":{"effort":"xhigh"}}',
      undefined,
    ])
    expect(engine).toEqual(['high'])
    expect(w.envSets.at(-1)).toBeUndefined()
  })
})

describe('effort grant: the app\'s picker (AIO-868, option 1)', () => {
  const APP = '/Applications/Claude.app/claude --output-format stream-json --effort=max --model=claude-opus-5-5'

  for (const [label, grant, args, want] of [
    ['in a window, launched at Max: sends max', 'xhigh', APP, '{"output_config":{"effort":"max"}}'],
    ['in a window, launched at Extra: sends xhigh', 'xhigh', APP.replace('--effort=max', '--effort xhigh'), '{"output_config":{"effort":"xhigh"}}'],
    ['in a window, launched at Medium: sends nothing extra', 'xhigh', APP.replace('--effort=max', '--effort=medium'), undefined],
    ['outside a window, launched at Max: sends nothing extra', 'high', APP, undefined],
  ] as const) {
    test(`the app's launch-time picker: ${label}`, async ($, on) => {
      const w = world(on, grant)
      w.parentArgs = args
      const seen: (string | undefined)[] = []
      bottomStep(on, w, seen)
      await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
      await step($, 'high')
      expect(seen).toEqual([want])
    })
  }

  test('in a window session, the picker moved to Extra mid-session raises the next request; moved to Low or High drops it', async ($, on) => {
    const w = world(on, 'xhigh')
    const seen: (string | undefined)[] = []
    bottomStep(on, w, seen)
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    await step($, 'medium')
    w.flag = { effortLevel: 'xhigh' }
    await step($, 'high')
    await step($, 'high')
    w.flag = { effortLevel: 'low' }
    await step($, 'low')
    expect(seen).toEqual([undefined, '{"output_config":{"effort":"xhigh"}}', '{"output_config":{"effort":"xhigh"}}', undefined])
  })

  test('the latest choice wins: /effort max after the picker, then the picker again', async ($, on) => {
    const w = world(on, 'xhigh')
    w.flag = { effortLevel: 'xhigh' }
    const seen: (string | undefined)[] = []
    bottomStep(on, w, seen)
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    await step($, 'high')
    await $.command.run({ command: 'effort', args: 'max' } as never)
    await step($, 'high')
    w.flag = { effortLevel: 'high' }
    await step($, 'high')
    expect(seen).toEqual(['{"output_config":{"effort":"xhigh"}}', '{"output_config":{"effort":"max"}}', undefined])
  })

  test('outside a window the picker is never read and nothing is sent above the cap', async ($, on) => {
    const w = world(on, 'high')
    w.flag = { effortLevel: 'xhigh' }
    w.parentArgs = APP
    const seen: (string | undefined)[] = []
    bottomStep(on, w, seen)
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    await step($, 'high')
    expect(seen).toEqual([undefined])
    expect(w.argv.some(a => a.join(' ').includes('ps -o args='))).toBe(false)
  })
})

describe('subagent_sonnet', () => {
  test('a sub-agent starts on Sonnet while the method is on, on the default once it is bypassed, and the person\'s own value is kept', async ($, on) => {
    const w = world(on, 'high')
    const models: (string | undefined)[] = []
    on('agent.spawn', ($, e) => {
      models.push(w.env.get('CLAUDE_CODE_SUBAGENT_MODEL'))
      return { model: 'parent' }
    })
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    expect(w.env.get('AIONAS_SUBAGENT_MODEL_BASE')).toBe('-')
    const spawn = () => $.agent.spawn({ prompt: 'hi' })
    await spawn()
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 0, until: w.now + 3600 }
    await spawn()
    expect(models).toEqual(['sonnet', undefined])
    // A reload (session.start again) keeps the value the process started with.
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 1, until: 0 }
    await spawn()
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    expect(w.env.get('AIONAS_SUBAGENT_MODEL_BASE')).toBe('-')
    // The person's own value.
    w.env.set('AIONAS_SUBAGENT_MODEL_BASE', 'opus')
    w.env.set('CLAUDE_CODE_SUBAGENT_MODEL', 'opus')
    await spawn()
    expect(models).toEqual(['sonnet', undefined, 'sonnet', 'opus'])
  })

  // AIO-1073: counted (and recorded) only when the policy moved the agent.
  const core = (w: World) => ($: unknown, e: { model?: string; parentModel: string }) => ({
    model: e.model ?? w.env.get('CLAUDE_CODE_SUBAGENT_MODEL') ?? e.parentModel ?? 'claude-opus-4-7',
    agentId: 'agent-1',
  })
  const starts = (w: World) => w.argv.map(a => a.join(' ')).filter(a => a.includes('--subagent-start')).map(a => a.split(' ').slice(-1)[0])

  test('an agent that inherits the parent\'s Opus and is moved to Sonnet is counted exactly once, after it started', async ($, on) => {
    const w = world(on, 'high')
    on('agent.spawn', core(w))
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    const r = await $.agent.spawn({ prompt: 'one' })
    expect(r.model).toBe('sonnet')
    expect(starts(w)).toEqual(['moved'])
    const calls = w.argv.map(a => a.join(' ')).filter(a => a.includes('--subagent-start') || a.includes('--subagent-model'))
    expect(calls.map(a => (a.includes('--subagent-start') ? 'count' : 'model'))).toEqual(['model', 'count'])
  })

  test('an agent spawned with its own model is no count and no record', async ($, on) => {
    const w = world(on, 'high')
    on('agent.spawn', core(w))
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    await $.agent.spawn({ prompt: 'one', model: 'opus' })
    await $.agent.spawn({ prompt: 'two', model: 'sonnet' })
    expect(starts(w)).toEqual([])
  })

  test('an agent whose parent already runs on Sonnet is no count and no record', () => {
    expect(subagentOutcome({ fork: false, parentModel: 'claude-sonnet-4-6' }, { model: 'sonnet', agentId: 'a' }, true)).toBeUndefined()
    expect(subagentOutcome({ fork: true, parentModel: 'claude-opus-4-7' }, { model: 'claude-opus-4-7', agentId: 'a' }, true)).toBeUndefined()
    expect(subagentOutcome({ model: 'haiku', fork: false, parentModel: 'claude-opus-4-7' }, { model: 'haiku', agentId: 'a' }, true)).toBeUndefined()
    expect(subagentOutcome({ fork: false, parentModel: 'claude-opus-4-7' }, { deny: 'no' }, true)).toBeUndefined()
    expect(subagentOutcome({ fork: false, parentModel: 'claude-opus-4-7' }, { model: 'sonnet', agentId: 'a' }, true)).toBe('moved')
    // Sonnet the policy did not set (an agent definition's own, the person's own value) is not the method's.
    expect(subagentOutcome({ fork: false, parentModel: 'claude-opus-4-7' }, { model: 'sonnet', agentId: 'a' }, false)).toBe('kept')
    expect(subagentOutcome({ fork: false, parentModel: 'claude-opus-4-7' }, { model: 'claude-haiku-4-5', agentId: 'a' }, true)).toBe('kept')
  })

  test('while the method is bypassed the start is "kept" (the script counts skipped), and the mod passes no counter name', async ($, on) => {
    const w = world(on, 'high')
    on('agent.spawn', core(w))
    await $.session.start({ cwd: '/tmp', surface: null, isInteractive: false })
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 0, until: w.now + 3600 }
    await $.agent.spawn({ prompt: 'two' })
    expect(starts(w)).toEqual(['kept'])
    // The person's own Sonnet is not the method's either.
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 1, until: 0 }
    w.env.set('AIONAS_SUBAGENT_MODEL_BASE', 'sonnet')
    w.env.set('CLAUDE_CODE_SUBAGENT_MODEL', 'sonnet')
    await $.agent.spawn({ prompt: 'three' })
    expect(starts(w)).toEqual(['kept', 'kept'])
  })

  test('a sub-agent started before session start saves the person\'s own value first and keeps it', async ($, on) => {
    const w = world(on, 'high')
    const models: (string | undefined)[] = []
    on('agent.spawn', ($, e) => {
      models.push(w.env.get('CLAUDE_CODE_SUBAGENT_MODEL'))
      return { model: 'parent' }
    })
    w.env.set('CLAUDE_CODE_SUBAGENT_MODEL', 'opus')
    await $.agent.spawn({ prompt: 'hi' })
    expect(w.env.get('AIONAS_SUBAGENT_MODEL_BASE')).toBe('opus')
    expect(models).toEqual(['opus'])
  })
})

// AIO-1083: the guard on the 5-hour window and Fable's weekly cap. The
// script's own rules (thresholds, staleness, counts, Cursor, capability) are
// in tests/unit/limit-guard.test.sh; here: what the mod does with its line.
describe('limit guard (AIO-1083)', () => {
  const R5 = T0 + 7200 // 12:00Z = 15:00 on the fixture's UTC+3 clock
  const lim = (level: string, pct: number, source = 'five_hour', reset = R5) => `limit\t${level}\t${source}\t${pct}\t${reset}`
  // The one alert row (AIO-1150): what, then the action; the guard's reason
  // is the hover.
  const LIMIT_ROW = 'aionas-alert'
  const rowText = async (ui: any): Promise<string | undefined> => {
    const n = await ui.find({ key: LIMIT_ROW })
    return n === undefined ? undefined : shown(n)
  }
  const spawned = (on: On, w: World, models: (string | undefined)[], asked: (string | undefined)[]) =>
    on('agent.spawn', ($, e) => {
      asked.push(e.model)
      models.push(w.env.get('CLAUDE_CODE_SUBAGENT_MODEL'))
      return { model: e.model ?? w.env.get('CLAUDE_CODE_SUBAGENT_MODEL') ?? 'claude-fable-1', agentId: 'agent-1' }
    })
  const MAIN_MODEL_VARS = ['ANTHROPIC_MODEL', 'CLAUDE_CODE_MODEL', 'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL']

  test('79 %: no row, no toast, sub-agents keep their model', async ($, on) => {
    const w = world(on, 'high')
    w.limit = lim('ok', 79)
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 0, until: w.now + 3600 }
    const models: (string | undefined)[] = []
    const asked: (string | undefined)[] = []
    spawned(on, w, models, asked)
    await start($)
    for (const surface of SURFACES) {
      const ui = await $.ui.mount({ ...BAND, surface })
      expect(await rowText(ui)).toBeUndefined()
    }
    await $.agent.spawn({ prompt: 'one' })
    await $.agent.spawn({ prompt: 'two', model: 'opus' })
    expect(models).toEqual([undefined, undefined])
    expect(asked).toEqual([undefined, 'opus'])
    expect(w.toasts).toEqual([])
  })

  test('80 %: the band shows the percent and the reset; every sub-agent runs on Sonnet, also one that asked for Fable', async ($, on) => {
    const w = world(on, 'high')
    w.limit = lim('warn', 82)
    // subagent_sonnet bypassed: the guard still moves sub-agents.
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 0, until: w.now + 3600 }
    const models: (string | undefined)[] = []
    const asked: (string | undefined)[] = []
    spawned(on, w, models, asked)
    await start($)
    for (const surface of SURFACES) {
      const ui = await $.ui.mount({ ...BAND, surface })
      expect(await rowText(ui)).toBe('▲ 5-hour window 82% · resets 15:00Switch to Sonnet ›')
      expect(await tipText(ui, 'aionas-alert-head', surface)).toContain('Sub-agents run on Sonnet until then')
    }
    await $.agent.spawn({ prompt: 'one' })
    await $.agent.spawn({ prompt: 'two', model: 'fable' })
    await $.agent.spawn({ prompt: 'three', model: 'haiku' })
    expect(models).toEqual(['sonnet', 'sonnet', 'sonnet'])
    expect(asked).toEqual([undefined, 'sonnet', 'haiku'])
    // Not subagent_sonnet's Sonnet: that method counts the first start as skipped (kept), not fired.
    const starts = w.argv.map(a => a.join(' ')).filter(a => a.includes('--subagent-start')).map(a => a.split(' ').slice(-1)[0])
    expect(starts).toEqual(['kept'])
    expect(w.toasts).toEqual([])
    // The window resets: the next start is back on the person's own choice.
    w.limit = lim('ok', 2, 'five_hour', T0 + 18000)
    await $.agent.spawn({ prompt: 'four', model: 'fable' })
    expect(models.at(-1)).toBeUndefined()
    expect(asked.at(-1)).toBe('fable')
  })

  test('Fable weekly: the row names the day of the reset', async ($, on) => {
    const w = world(on, 'high')
    w.limit = lim('warn', 86, 'fable_week', T0 + 3 * 86400)
    await start($)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    expect(await rowText(ui)).toBe('▲ Fable weekly 86% · resets Oct 23 13:00Switch to Sonnet ›')
  })

  test('90 %: one toast suggests /model sonnet; the main model is never changed', async ($, on) => {
    const w = world(on, 'high')
    w.limit = lim('suggest', 91)
    const models: (string | undefined)[] = []
    spawned(on, w, models, [])
    await start($)
    const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
    expect(await rowText(ui)).toBe('▲ 5-hour window 91% · resets 15:00Switch to Sonnet ›')
    await $.agent.spawn({ prompt: 'one' })
    await $.agent.spawn({ prompt: 'two' })
    const suggestions = w.toasts.filter(t => t.includes('/model sonnet'))
    expect(suggestions).toEqual([
      'Your 5-hour window is at 91% (resets 15:00). To keep working, you can switch with /model sonnet. Aionas does not change your main model.',
    ])
    // 100 % in the same window: still that one toast.
    w.limit = lim('full', 100)
    await $.agent.spawn({ prompt: 'three' })
    expect(w.toasts.filter(t => t.includes('/model sonnet')).length).toBe(1)
    for (const v of MAIN_MODEL_VARS) expect(w.envNames).not.toContain(v)
    expect(w.envNames.filter(n => n.includes('MODEL') && !n.includes('SUBAGENT_MODEL'))).toEqual([])
  })

  test('the effort grant is held at high while the guard acts, and comes back after the window', async ($, on) => {
    const w = world(on, 'xhigh')
    const seen: (string | undefined)[] = []
    bottomStep(on, w, seen)
    on('command.run', { command: 'effort' }, () => ({ text: 'engine' }))
    w.limit = lim('warn', 85)
    await start($)
    await $.ui.mount({ ...BAND, surface: 'terminal' })
    await $.command.run({ command: 'effort', args: 'max' } as never)
    await step($, 'high')
    w.limit = lim('ok', 1, 'five_hour', T0 + 18000)
    await $.agent.spawn({ prompt: 'reads the guard again' }).catch(() => undefined)
    await step($, 'high')
    expect(seen).toEqual([undefined, '{"output_config":{"effort":"max"}}'])
  })

  test('not measured, off, or no line at all: nothing changes', async ($, on) => {
    const w = world(on, 'high')
    w.methods.subagent_sonnet = { ...(w.methods.subagent_sonnet as M), active: 0, until: w.now + 3600 }
    const models: (string | undefined)[] = []
    const asked: (string | undefined)[] = []
    spawned(on, w, models, asked)
    for (const out of [lim('unmeasured', 0, '-', 0), lim('off', 0, '-', 0), '', 'limit\twarn\t-\t85\t0', 'garbage']) {
      w.limit = out
      await start($)
      const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
      expect(await rowText(ui)).toBeUndefined()
      await $.agent.spawn({ prompt: 'x', model: 'opus' })
      expect(asked.at(-1)).toBe('opus')
      expect(models.at(-1)).toBeUndefined()
      expect(w.toasts).toEqual([])
    }
  })

  test('the model is told once per window, in numbers and a time only', async ($, on) => {
    const w = world(on, 'high')
    const contexts: (readonly string[] | undefined)[] = []
    on('prompt.submit', ($, e) => {
      contexts.push(e.context)
      return { text: e.text }
    })
    w.limit = lim('warn', 83)
    await start($)
    await $.ui.mount({ ...BAND, surface: 'terminal' })
    await $.prompt.submit({ text: 'first' })
    await $.prompt.submit({ text: 'second' })
    expect(contexts[0]).toEqual([
      "Aionas: the person's Claude 5-hour window is at 83% and resets at 15:00. Until then sub-agents run on Sonnet and effort stays at high; keep the work focused and avoid long exploratory runs.",
    ])
    expect(contexts[1] ?? []).toEqual([])
  })
})

// AIO-905: the band never showed in Claude Desktop on Windows, because the
// mod ran its scripts with the bare word "bash" from PATH. Paths below are
// fixtures; the user folder is C:\Users\<user>.
describe('Git Bash on Windows (AIO-905)', () => {
  const PF = 'C:\\Program Files\\Git\\bin\\bash.exe'
  const PF86 = 'C:\\Program Files (x86)\\Git\\bin\\bash.exe'
  const LOCAL = 'C:\\Users\\<user>\\AppData\\Local\\Programs\\Git\\bin\\bash.exe'
  const SYSTEM32 = 'C:\\Windows\\System32\\bash.exe'
  const NOT_FOUND = 'Aionas: Git Bash not found on this computer; savings methods are off'

  // A Windows desktop: the bash.exe files that start and the environment
  // Desktop passes (no CLAUDE_CODE_GIT_BASH_PATH).
  function windows(on: On, files: string[], vars: Record<string, string> = {}): World {
    const w = world(on)
    w.files = files
    const env: Record<string, string> = {
      OS: 'Windows_NT',
      ProgramFiles: 'C:\\Program Files',
      'ProgramFiles(x86)': 'C:\\Program Files (x86)',
      LOCALAPPDATA: 'C:\\Users\\<user>\\AppData\\Local',
      ...vars,
    }
    for (const [k, v] of Object.entries(env)) w.env.set(k, v)
    return w
  }

  // The scripts the band and the commands run (not the existence probes or the support record).
  const scripts = (w: World): string[] =>
    w.argv.filter(a => !(a[1] === '-c' && a[2] === 'true') && !a.join(' ').includes('git-bash-path')).map(a => a[0] as string)
  const probes = (w: World): string[] => w.argv.filter(a => a[1] === '-c' && a[2] === 'true').map(a => a[0] as string)

  test('no CLAUDE_CODE_GIT_BASH_PATH and Git under Program Files: every script runs with that exact path, and the band draws', async ($, on) => {
    const w = windows(on, [PF])
    await start($)
    expect(scripts(w).length).toBeGreaterThan(0)
    expect(new Set(scripts(w))).toEqual(new Set([PF]))
    const ui = await $.ui.mount({ ...BAND, surface: 'desktop' })
    expect(await lineText(ui)).toBe('aionas saved ~$46.20 since 8 Oct ›')
    expect(await ui.find({ text: NOT_FOUND })).toBeUndefined()
    await ui.unmount()
    // The one local support record: the path, once.
    expect(w.recorded).toEqual([PF])
  })

  test('CLAUDE_CODE_GIT_BASH_PATH set to a file that starts wins over the standard folders', async ($, on) => {
    const own = 'D:\\Tools\\Git\\bin\\bash.exe'
    const w = windows(on, [own, PF], { CLAUDE_CODE_GIT_BASH_PATH: own })
    await start($)
    expect(new Set(scripts(w))).toEqual(new Set([own]))
    expect(w.recorded).toEqual([own])
    expect(probes(w)).toEqual([own])
  })

  test('CLAUDE_CODE_GIT_BASH_PATH set to a file that is not there falls back to the standard folders', async ($, on) => {
    const w = windows(on, [PF], { CLAUDE_CODE_GIT_BASH_PATH: 'D:\\Gone\\bash.exe' })
    await start($)
    expect(new Set(scripts(w))).toEqual(new Set([PF]))
  })

  test('the standard folders are tried in order: Program Files, Program Files (x86), then the per-user install', async ($, on) => {
    const w = windows(on, [PF86, LOCAL])
    await start($)
    expect(probes(w).slice(0, 2)).toEqual([PF, PF86])
    expect(new Set(scripts(w))).toEqual(new Set([PF86]))
  })

  test('only the per-user install present: it is used', async ($, on) => {
    const w = windows(on, [LOCAL])
    await start($)
    expect(probes(w)).toEqual([PF, PF86, LOCAL])
    expect(new Set(scripts(w))).toEqual(new Set([LOCAL]))
  })

  test('Windows\' own bash.exe (the WSL launcher) is never used, not even when the variable names it', async ($, on) => {
    const w = windows(on, [SYSTEM32, 'C:\\Windows\\sysnative\\bash.exe'], { CLAUDE_CODE_GIT_BASH_PATH: SYSTEM32 })
    await start($)
    expect(scripts(w)).toEqual([])
    // never even started: the launcher is rejected before any probe
    expect(probes(w)).not.toContain(SYSTEM32)
    expect(w.recorded).toEqual([])
  })

  // A variable that is not an absolute path to bash.exe is never probed or
  // used (a bare name would be found from the working folder or PATH), and
  // the WSL check cannot be walked around with "..", a missing extension, a
  // doubled separator or a trailing space.
  const BAD_VARS: Array<[string, string]> = [
    ['a bare bash', 'bash'],
    ['a bare bash.exe', 'bash.exe'],
    ['a relative path', 'Git\\bin\\bash.exe'],
    ['a path with ..', 'C:\\Windows\\System32\\..\\System32\\bash.exe'],
    ['a path with ..\\ out of Git', 'C:\\Program Files\\Git\\..\\..\\Windows\\System32\\bash.exe'],
    ['an extension-less System32 path', 'C:\\Windows\\System32\\bash'],
    ['an extension-less Git path', 'C:\\Program Files\\Git\\bin\\bash'],
    ['a doubled separator', 'C:\\Windows\\System32\\\\bash.exe'],
    ['a trailing space', 'C:\\Windows\\System32\\bash.exe '],
    ['a trailing dot', 'C:\\Windows\\System32\\bash.exe.'],
    ['a file that is not bash.exe', 'D:\\Tools\\Git\\bin\\sh.exe'],
    ['a device path', '\\\\?\\C:\\Windows\\System32\\bash.exe'],
  ]
  for (const [name, bad] of BAD_VARS) {
    test(`CLAUDE_CODE_GIT_BASH_PATH as ${name} is never probed or used; the standard folder wins`, async ($, on) => {
      const w = windows(on, [bad, bad.trim(), PF], { CLAUDE_CODE_GIT_BASH_PATH: bad })
      await start($)
      expect(probes(w)).not.toContain(bad)
      expect(new Set(scripts(w))).toEqual(new Set([PF]))
    })
  }

  test('a doubled separator in a System32 path with no Git Bash anywhere: nothing runs', async ($, on) => {
    const bad = 'C:\\Windows\\\\System32\\bash.exe'
    const w = windows(on, [bad], { CLAUDE_CODE_GIT_BASH_PATH: bad })
    await start($)
    expect(probes(w)).toEqual([PF, PF86, LOCAL])
    expect(scripts(w)).toEqual([])
  })

  test('a Program Files folder that is relative gives no candidate; the others are still tried', async ($, on) => {
    const rel = 'Program Files\\Git\\bin\\bash.exe'
    const w = windows(on, [rel, LOCAL], { ProgramFiles: 'Program Files', 'ProgramFiles(x86)': '..\\Program Files (x86)' })
    await start($)
    expect(probes(w)).toEqual([LOCAL])
    expect(new Set(scripts(w))).toEqual(new Set([LOCAL]))
  })

  test('an absolute UNC path to bash.exe is accepted', async ($, on) => {
    const unc = '\\\\server\\tools\\Git\\bin\\bash.exe'
    const w = windows(on, [unc], { CLAUDE_CODE_GIT_BASH_PATH: unc })
    await start($)
    expect(new Set(scripts(w))).toEqual(new Set([unc]))
  })

  test('only System32 bash present: no script runs, the band shows one plain line, the first message says the same', async ($, on) => {
    const w = windows(on, [SYSTEM32])
    await start($)
    expect(scripts(w)).toEqual([])
    expect(w.toasts).toEqual([`${NOT_FOUND}.`])
    for (const surface of SURFACES) {
      const ui = await $.ui.mount({ ...BAND, surface })
      expect(await ui.find({ type: 'Text', text: NOT_FOUND })).toBeDefined()
      expect(await ui.find({ key: 'aionas-open' })).toBeUndefined()
      await ui.unmount()
    }
    // A command fails soft, still without starting a process.
    const before = w.argv.length
    const r = await $.command.run({ command: 'aionas-bypass', args: 'unused_services' } as never)
    expect(r.text).toContain('could not run')
    expect(w.argv.length).toBe(before)
    expect(scripts(w)).toEqual([])
    expect(w.recorded).toEqual([])
  })

  test('macOS and Linux are unchanged: the bare word, no probe, no support record', async ($, on) => {
    const w = world(on)
    await start($)
    expect(new Set(w.argv.map(a => a[0]))).toEqual(new Set(['bash']))
    expect(probes(w)).toEqual([])
    expect(w.recorded).toEqual([])
    expect(w.toasts).toEqual([])
  })

  test('macOS and Linux with the variable set: its value, as before', async ($, on) => {
    const w = world(on)
    w.env.set('CLAUDE_CODE_GIT_BASH_PATH', '/opt/homebrew/bin/bash')
    await start($)
    expect(new Set(w.argv.map(a => a[0]))).toEqual(new Set(['/opt/homebrew/bin/bash']))
    expect(probes(w)).toEqual([])
  })
})
