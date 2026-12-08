// The side panel (hooks/panel.tsx, AIO-1150 panel half, AIO-1147 plugin
// half), run by `claude plugin test` on Claude Code 2.1.330. The scripts it
// runs are mocked at process.run: commands/aionas-panel.sh answers the facts
// lines tests/unit/panel-facts.test.sh pins, the support-note script its
// preview / send lines (tests/unit/support-note.test.sh), the bypass script a
// line for the toast.
import { describe, expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import { EN, HE } from '../hooks/panel-strings.ts'
import { ASK_INPUT_ROWS, chatActions, fill, fmtTokens, parseInsights, parsePanelFacts, promptFor, promptText } from '../hooks/panel.tsx'

const T0 = 1796724000 // 2026-12-08T10:00:00Z; the fixture's clock is UTC+2
const PANE = {
  plugin: 'aionas-savings',
  component: 'Pane',
  requestId: 'aionas-panel',
  props: { title: 'Aionas', isFocused: false, bodyColumns: 60, placement: 'dock', scroll: { offset: 0, bodyRows: 40 }, view: {} },
} as const

type M = { state: 'on' | 'off'; active: 0 | 1; so: 0 | 1; released: 0 | 1; until: number }
const ORDER = ['effort_default', 'subagent_sonnet', 'handoff', 'unused_services', 'write_minimum']

const card = (id: string, title: string, body: string, gain: number | null, unit: string, action: string | null) => ({
  id,
  kind: id,
  template_id: `${id}.v1`,
  title,
  body,
  params: {},
  gain: { unit, value: gain, basis: 'estimated' },
  action,
  facts: {},
  rank: 1,
})
const insights = (cards: unknown[], lang = 'en') => JSON.stringify({ schema: 1, lang, window: { days: 7 }, facts: {}, recommendations: cards, later_field: 1 })
const THREE = insights([
  card('compact_earlier', 'Compact around 150K tokens', '4 of your last 7 days had a chat past 200K tokens.', 30_000_000, 'tokens_per_week', 'compact_at:150000'),
  card('opus_subagents', 'Sub-agents on Sonnet', 'Sub-agents used 46% of your tokens this week, all on Opus.', 12_000_000, 'tokens_per_week', 'method_on:subagent_sonnet'),
  card('heavy_instructions', 'Trim the fixed part', 'Each request starts with about 21000 tokens.', 4_000_000, 'tokens_per_week', 'something_new:later'),
])

type World = {
  methods: Record<string, M>
  caps: { support: 0 | 1; insights: 0 | 1; prompts: 0 | 1 }
  // AIO-1169: the facts' prompt lines (section, prompt id, version)
  prompts: string[][]
  useReply: string
  useCode: number
  openCode: number
  fillOk: boolean
  copies: string[]
  fills: string[]
  insights: string | undefined
  savings: string | undefined
  handoff: string
  lang: string
  plugin: string
  update: string
  suppress: string
  context: number | undefined
  argv: string[][]
  envs: Record<string, string>[]
  toasts: string[]
  commands: string[]
  noteReply: string
  model: { prompt: string; system: string }[]
  failModel: boolean
  seen: string
  gate: Promise<void> | undefined
  state: Map<string, unknown>
}

function world(on: On): World {
  const methods: Record<string, M> = {}
  for (const id of ORDER) methods[id] = { state: 'on', active: 1, so: 1, released: 0, until: 0 }
  const w: World = {
    methods,
    caps: { support: 1, insights: 1, prompts: 0 },
    prompts: [],
    useReply: '',
    useCode: 0,
    openCode: 0,
    fillOk: true,
    copies: [],
    fills: [],
    insights: undefined,
    savings: ['savings', 'api_value', '5.1', '1472.25', '42000000', '1894400000', '2026-10-21', '-', '-', '40', String(T0)].join('\t'),
    handoff: 'handoff\t-\t0\t0\t0\t0',
    lang: 'en',
    plugin: '0.8.0',
    update: '-',
    suppress: '-',
    context: undefined,
    argv: [],
    envs: [],
    toasts: [],
    commands: [],
    noteReply: 'sent\t123',
    model: [],
    failModel: false,
    seen: '-',
    gate: undefined,
    state: new Map(),
  }
  mock.clock(on, { now: T0 * 1000 })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.id', () => ({ value: 'sess-test-1' }))
  on('session.cwd', () => ({ value: '/work/repo' }))
  on('session.surfaces', () => ({ value: [] }) as never)
  on('command.register', ($, e) => ({ value: { command: e.name } }))
  on('env.get', () => ({ value: undefined }))
  on('env.set', () => ({ value: undefined }) as never)
  // The engine's session state, from memory (the mod's own atoms).
  on('state.get', ($, e) => ({ value: { value: w.state.get(String((e as { key: string }).key)), version: 1 } }) as never)
  on('state.set', ($, e) => {
    const ev = e as { key: string; value: unknown }
    w.state.set(ev.key, ev.value)
    return { value: { isSet: true, version: 2 } } as never
  })
  on('settings.read', () => ({ value: {} }) as never)
  on('session.usage', () => ({ value: { startedAt: T0 * 1000, context: { tokens: w.context, window: 200000 }, rateLimits: [] } }) as never)
  on('ui.toast', ($, e) => {
    w.toasts.push(String(e.text))
    return { value: undefined }
  })
  on('ui.copy', ($, e) => {
    w.copies.push(String((e as { text: string }).text))
    return { value: undefined } as never
  })
  on('prompt.fill', ($, e) => {
    w.fills.push(String((e as { text: string }).text))
    return { isFilled: w.fillOk } as never
  })
  on('command.run', ($, e) => {
    w.commands.push(e.command)
    return { text: '' } as never
  })
  on('model.complete', async ($, e) => {
    if (w.gate !== undefined) await w.gate
    w.model.push({ prompt: String(e.prompt), system: String(e.system) })
    if (w.failModel) throw new Error('boom')
    return {
      value: { isAnswered: true, text: 'Most go to long chats.', usage: { input_tokens: 900, output_tokens: 40, cache_read_input_tokens: 100, cache_creation_input_tokens: 0 } },
    } as never
  })
  on('process.run', ($, e) => {
    w.argv.push([...e.argv])
    w.envs.push({ ...(e.init?.env ?? {}) })
    const a = e.argv.join(' ')
    let stdout = ''
    if (a.includes('commands/aionas-panel.sh facts')) stdout = facts(w)
    else if (a.includes('aionas-support-note.sh preview'))
      stdout =
        '{"plugin_version":"0.8.0","claude_code_version":"2.1.330","surface":"desktop","plan_route":"claude_subscription","methods":{"handoff":"on"},"band_state":"active","chat_tokens":211000,"saving_tokens":1894400000,"policy_synced_at":"2026-12-08T10:00:00Z","pending_update":null,"sent_at":"2026-12-08T10:00:00Z"}'
    else if (a.includes('aionas-support-note.sh send')) stdout = w.noteReply
    else if (a.includes('commands/aionas-prompt-use.sh')) return { value: { exitCode: w.useCode, stdout: w.useReply, stderr: '' } } as never
    else if (a.includes('handoff-wake.sh open-app')) return { value: { exitCode: w.openCode, stdout: '', stderr: '' } } as never
    else if (a.includes('aionas-bypass.sh --end')) stdout = 'subagent_sonnet is back on for you on this computer, from now (new and running sessions).'
    else if (a.includes('aionas-bypass.sh')) stdout = 'done'
    return { value: { exitCode: 0, stdout, stderr: '' } } as never
  })
  return w
}

function facts(w: World): string {
  const lines = [
    `clock\t${T0}\t7200`,
    `plugin\t${w.plugin}`,
    'claude_code\t2.1.330',
    ['me', 'Noa Levi', 'Acme', 'member', '-', 'mbp-noa'].join('\t'),
  ]
  if (w.savings !== undefined) lines.push(w.savings)
  for (const id of ORDER) {
    const m = w.methods[id] as M
    lines.push(['method', id, m.state, m.active, m.so, m.released, m.until, 0, 0].join('\t'))
  }
  lines.push('window\t-\t0\t-', 'compact_at\t200000\t55', w.handoff, `synced\t${T0}`, 'gateway_host\tgw.example.test', `lang\t${w.lang}`, `seen\t${w.seen}`, `update\t${w.update}`)
  lines.push(`cap\tsupport_note\t${w.caps.support}`, `cap\tsavings_insights\t${w.caps.insights}`, `cap\tsavings_prompts\t${w.caps.prompts}`)
  for (const p of w.prompts) lines.push(['prompt', ...p].join('\t'))
  lines.push(`suppress\t${w.suppress}`)
  if (w.insights !== undefined) lines.push(`insights\t${w.insights}`)
  return lines.join('\n')
}

async function start($: Parameters<Parameters<typeof test>[1]>[0]) {
  await $.session.start({ cwd: '/work/repo', surface: 'desktop', isInteractive: true } as never)
}

const texts = async (ui: { findAll: (q: { type: string }) => Promise<{ text: string }[]> }) => (await ui.findAll({ type: 'Text' })).map(t => t.text).join('\n')

describe('panel strings (W34-10)', () => {
  test('every panel string exists in English and Hebrew', () => {
    expect(Object.keys(HE).sort()).toEqual(Object.keys(EN).sort())
    for (const k of Object.keys(EN) as (keyof typeof EN)[]) {
      expect(typeof HE[k]).toBe('string')
      expect(HE[k].length > 0).toBe(true)
      // the same placeholders in both
      expect((HE[k].match(/\{[a-z]+\}/g) ?? []).sort()).toEqual((EN[k].match(/\{[a-z]+\}/g) ?? []).sort())
    }
  })
})

describe('pure helpers', () => {
  test('1,894,400,000 reads 1.9B (the fmtTokens fix)', () => {
    expect(fmtTokens(1_894_400_000)).toBe('1.9B')
    expect(fmtTokens(211_000)).toBe('211K')
    expect(fmtTokens(999_999)).toBe('1M')
    expect(fmtTokens(950)).toBe('950')
  })

  test('This chat: handoff from 100K, compact from 150K, cold first', () => {
    const f = parsePanelFacts(`clock\t${T0}\t0\nhandoff\t-\t0\t0\t0\t0`)
    expect(chatActions(f, 99_999)).toEqual([])
    expect(chatActions(f, 100_000)).toEqual(['handoff'])
    expect(chatActions(f, 149_999)).toEqual(['handoff'])
    expect(chatActions(f, 150_000)).toEqual(['compact', 'handoff'])
    const cold = parsePanelFacts(`clock\t${T0}\t0\nhandoff\tdelivered\t0\t${T0 - 60}\t1\t${T0 - 3600}`)
    expect(chatActions(cold, 211_000)).toEqual(['cold'])
    const warm = parsePanelFacts(`clock\t${T0}\t0\nhandoff\tdelivered\t0\t${T0 + 60}\t1\t${T0 - 3600}`)
    expect(chatActions(warm, 211_000)).toEqual(['compact', 'handoff'])
  })

  test('insights: at most 3 cards, suppressed ids out, unknown fields ignored, junk skipped', () => {
    const four = insights([
      card('a_one', 'A', 'a', 1, 'tokens_per_week', null),
      { id: 'BAD ID', title: 'x', body: 'y' },
      card('b_two', 'B', 'b', null, 'tokens_per_week', null),
      card('c_three', 'C', 'c', 2.5, 'usd_per_week', null),
      card('d_four', 'D', 'd', 3, 'tokens_per_week', null),
    ])
    const r = parseInsights(four, ['b_two'])
    expect(r?.cards.map(c => c.id)).toEqual(['a_one', 'c_three', 'd_four'])
    expect(r?.cards[1]?.gainUnit).toBe('usd_per_week')
    expect(parseInsights('{"schema":2,"recommendations":[]}', [])).toBeUndefined()
    expect(parseInsights('not json', [])).toBeUndefined()
  })

  test('old gateway (no savings_insights): no cards even with a cache line', () => {
    const f = parsePanelFacts(`cap\tsavings_insights\t0\ninsights\t${THREE}`)
    expect(f.insights).toBeUndefined()
  })
})

describe('For you (AIO-1147)', () => {
  for (const n of [0, 1, 3] as const) {
    test(`${n} recommendation(s) render as the server wrote them`, async ($, on) => {
      const w = world(on)
      const all = JSON.parse(THREE).recommendations
      w.insights = insights(all.slice(0, n))
      await start($)
      const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
      const all_ = await texts(ui)
      if (n === 0) expect(all_).toContain('No recommendations yet')
      else expect(all_).not.toContain('No recommendations yet')
      for (const c of all.slice(0, n)) {
        expect(all_).toContain(c.title)
        expect(all_).toContain(c.body)
      }
      if (n >= 1) expect(all_).toContain('↓ about 30M tokens a week')
      await ui.unmount()
    })
  }

  test('no savings_insights capability: "No recommendations yet"', async ($, on) => {
    const w = world(on)
    w.caps.insights = 0
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
    expect(await texts(ui)).toContain('No recommendations yet')
    expect(await texts(ui)).not.toContain('Compact around 150K')
    await ui.unmount()
  })

  test('a card is recorded as shown once (cooldown bookkeeping)', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const shown = w.argv.filter(a => a.join(' ').includes('aionas-panel.sh shown'))
    expect(shown.length).toBe(1)
    expect(shown[0]?.slice(-3)).toEqual(['compact_earlier', 'opus_subagents', 'heavy_instructions'])
    await ui.unmount()
  })

  test('"Turn on" only for a known method the person bypassed; unknown actions get no button', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await ui.find({ key: 'p-rec-on-opus_subagents' })).toBeUndefined()
    expect(await ui.find({ key: 'p-rec-on-heavy_instructions' })).toBeUndefined()
    expect(await ui.find({ key: 'p-rec-on-compact_earlier' })).toBeUndefined()
    await ui.unmount()
  })

  test('"Turn on" ends the person\'s own bypass and records the card as acted on', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    w.methods.subagent_sonnet = { state: 'on', active: 0, so: 1, released: 0, until: T0 + 1800 }
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await ui.find({ key: 'p-rec-on-opus_subagents' })).toBeDefined()
    expect(await ui.find({ key: 'p-rec-on-heavy_instructions' })).toBeUndefined()
    expect(await texts(ui)).toContain('off by you until 12:30')
    await ui.press({ key: 'p-rec-on-opus_subagents' })
    const runs = w.argv.map(a => a.join(' '))
    expect(runs.some(r => r.endsWith('aionas-bypass.sh --end subagent_sonnet'))).toBe(true)
    expect(runs.some(r => r.endsWith('aionas-panel.sh acted opus_subagents'))).toBe(true)
    expect(w.toasts.some(t => t.includes('back on'))).toBe(true)
    await ui.unmount()
  })

  test('"Hide" records a dismissal', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-rec-hide-compact_earlier' })
    expect(w.argv.some(a => a.join(' ').endsWith('aionas-panel.sh dismiss compact_earlier'))).toBe(true)
    await ui.unmount()
  })

  test('API key: the gain in dollars a week', async ($, on) => {
    const w = world(on)
    w.insights = insights([card('cold_resume', 'New chat', 'Five cold resumes.', 6.2, 'usd_per_week', null)])
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await texts(ui)).toContain('↓ about $6.20 a week')
    await ui.unmount()
  })
})

describe('the panel (AIO-1150)', () => {
  test('the saving figure, the methods, versions and sync time', async ($, on) => {
    world(on)
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const all = await texts(ui)
    expect(all).toContain('1.9B tokens saved')
    expect(all).toContain('since 21 Oct')
    expect(all).toContain('Sonnet sub-agents')
    expect(all).toContain('plugin 0.8.0')
    expect(all).toContain('policy synced 12:00')
    expect(await ui.find({ key: 'p-m-b-effort' })).toBeDefined()
    expect((await ui.find({ key: 'p-m-b-effort' }))?.text).toBe('allow xhigh 10 min')
    await ui.unmount()
  })

  test('observe only: no saving, methods off by the organization, no toggles', async ($, on) => {
    const w = world(on)
    for (const id of ORDER) w.methods[id] = { state: 'off', active: 0, so: 1, released: 0, until: 0 }
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
    const all = await texts(ui)
    expect(all).toContain('Observing only')
    expect(all).not.toContain('tokens saved')
    expect(all).toContain('off by your organization')
    for (const id of ORDER) expect(await ui.find({ key: `p-m-b-${id}` })).toBeUndefined()
    expect(await ui.find({ key: 'p-m-b-effort' })).toBeUndefined()
    await ui.unmount()
  })

  test('nothing saved yet never reads "0 tokens saved"', async ($, on) => {
    const w = world(on)
    w.savings = ['savings', 'api_value', '0', '0', '0', '0', '2026-12-07', '-', '-', '1', String(T0)].join('\t')
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const all = await texts(ui)
    expect(all).toContain('No saving yet')
    expect(all).not.toContain('0 tokens saved')
    await ui.unmount()
  })

  test('This chat: compact and handoff with their reasons at 211K', async ($, on) => {
    const w = world(on)
    w.context = 211_000
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const all = await texts(ui)
    expect(all).toContain('Every turn re-reads all 211K tokens of this chat. Compacting brings it to about 40K, so each next turn is about 171K lighter.')
    expect(await ui.find({ key: 'p-now-compact-btn' })).toBeDefined()
    expect(await ui.find({ key: 'p-now-handoff-btn' })).toBeDefined()
    await ui.press({ key: 'p-now-compact-btn' })
    expect(w.commands).toContain('compact')
    await ui.unmount()
  })

  test('This chat: nothing under 100K', async ($, on) => {
    const w = world(on)
    w.context = 99_000
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await ui.find({ key: 'p-now-handoff-btn' })).toBeUndefined()
    expect(await ui.find({ key: 'p-now-compact-btn' })).toBeUndefined()
    expect(await texts(ui)).toContain('Nothing to do now.')
    await ui.unmount()
  })

  test('Hebrew: every string from the Hebrew table, right to left; back to English', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-lang-he' })
    expect(w.argv.some(a => a.join(' ').endsWith('aionas-panel.sh lang he'))).toBe(true)
    const all = await texts(ui)
    expect(all).toContain(HE.recs)
    expect(all).toContain(HE.methods)
    expect(all).toContain(HE.ask)
    expect(all).not.toContain(EN.methods)
    const head = await ui.find({ type: 'Text', text: HE.methods })
    expect(head?.props.dir).toBe('rtl')
    await ui.press({ key: 'p-lang-en' })
    expect(await texts(ui)).toContain(EN.methods)
    await ui.unmount()
  })

  test('a narrow pane still draws every section', async ($, on) => {
    world(on)
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'terminal', props: { ...PANE.props, bodyColumns: 30 } })
    const all = await texts(ui)
    expect(all).toContain(EN.methods)
    expect(all).toContain(EN.ask)
    await ui.unmount()
  })

  test('What\'s new shows after a version change and goes with "Got it"', async ($, on) => {
    const w = world(on)
    await start($)
    w.state.set('whatsNewSeenVersion', '0.7.0')
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await texts(ui)).toContain("What's new in 0.8.0")
    await ui.press({ key: 'p-new-ok' })
    expect(w.state.get('whatsNewSeenVersion')).toBe('0.8.0')
    expect(await texts(ui)).not.toContain("What's new in 0.8.0")
    await ui.unmount()
  })

  test('What\'s new never shows on a fresh install (no seen version)', async ($, on) => {
    world(on)
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await texts(ui)).not.toContain("What's new")
    await ui.unmount()
  })
})

describe('Ask about your usage', () => {
  test('an answer with its model, time and tokens; the prompt holds the panel data only', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.input({ key: 'p-ask-input', text: 'Where do most of my tokens go?' })
    const all = await texts(ui)
    expect(all).toContain('Where do most of my tokens go?')
    expect(all).toMatch(/Sonnet · [0-9.]+s · 1000 tokens in · 40 out/)
    expect(w.model.length).toBe(1)
    const p = w.model[0]?.prompt ?? ''
    expect(p).toContain('DATA:')
    expect(p).toContain('"tokens": 1894400000')
    expect(p).toContain('Compact around 150K tokens')
    expect(p).not.toContain('/work/repo')
    expect(p).not.toContain('Noa Levi')
    await ui.press({ key: 'p-sent-0' })
    expect(await texts(ui)).toContain('QUESTION:')
    await ui.unmount()
  })
})

describe('Ask chat box and sending state (0.8.1)', () => {
  test('a fixed-height box that empties on send, the question shown as sent, then the answer', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const before = await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })
    expect(before?.props.rows).toBe(ASK_INPUT_ROWS)
    const keyBefore = before?.key
    await ui.input({ key: keyBefore ?? 'p-ask-input', text: 'What did I save?' })
    const all = await texts(ui)
    expect(all).toContain(EN.askYou)
    expect(all).toContain('What did I save?')
    const after = await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })
    expect(after?.props.rows).toBe(ASK_INPUT_ROWS)
    expect(after?.key).not.toBe(keyBefore)
    await ui.unmount()
  })

  test('states: idle, sending (greyed), answered (empty, enabled), error (text kept)', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    // idle: the field, enabled, empty
    const idle = await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })
    expect(idle).toBeDefined()
    expect(idle?.props.autoFocus).toBe(true)
    // answered: back to an empty enabled field
    await ui.input({ key: idle?.key ?? 'p-ask-input', text: 'What did I save?' })
    const done = await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })
    expect(done?.props.value ?? '').toBe('')
    expect(await ui.find({ key: 'p-ask-wait' })).toBeUndefined()
    // error: the unsent question stays in the new field
    w.failModel = true
    await ui.input({ key: done?.key ?? 'p-ask-input', text: 'Try again please' })
    expect(await texts(ui)).toContain(EN.askError)
    const failed = await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })
    expect(failed?.props.value).toBe('Try again please')
    await ui.unmount()
  })

  test('sending: the field is replaced by the greyed thinking box until the answer', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    let release: () => void = () => undefined
    w.gate = new Promise<void>(r => {
      release = r
    })
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const box = await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })
    void ui.input({ key: box?.key ?? 'p-ask-input', text: 'Slow one' })
    await new Promise(r => setTimeout(r, 20))
    expect(await ui.find({ key: 'p-ask-wait' })).toBeDefined()
    expect(await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })).toBeUndefined()
    expect(await texts(ui)).toContain('Slow one')
    release()
    await new Promise(r => setTimeout(r, 20))
    expect(await ui.find({ key: 'p-ask-wait' })).toBeUndefined()
    expect(await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })).toBeDefined()
    await ui.unmount()
  })
})

describe('Hebrew layout (0.8.1)', () => {
  test('right to left everywhere, the switch mirrored, values isolated, answers as RTL text', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-lang-he' })
    const sw = await ui.find({ key: 'p-lang' })
    // laid out explicitly: a row that ends at the right edge (never row-reverse, 0.8.2)
    expect(sw?.props.flexDirection).toBe('row')
    expect(sw?.props.justifyContent).toBe('flex-end')
    for (const text of [HE.recs, HE.methods, HE.ask, HE.askNote]) expect((await ui.find({ type: 'Text', text }))?.props.dir).toBe('rtl')
    expect(fill('{n} tokens', { n: '150' }, true)).toBe('\u2068150\u2069 tokens')
    expect(fill('{n} tokens', { n: '150' })).toBe('150 tokens')
    const box = await ui.find({ type: 'Input', placeholder: HE.askPlaceholder })
    await ui.input({ key: box?.key ?? 'p-ask-input', text: 'כמה חסכתי?' })
    const ans = await ui.find({ type: 'Text', text: 'Most go to long chats.' })
    expect(ans?.props.dir).toBe('rtl')
    await ui.unmount()
  })
})

describe('Hebrew panel is flush right on Desktop (0.8.2)', () => {
  test('every Text carries dir=rtl, button rows end at the right edge, English is unchanged', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const enBefore = await ui.findAll({ type: 'Text' })
    expect(enBefore.some(t => t.props.dir === 'rtl')).toBe(false)
    const enRows = await ui.findAll({ type: 'Box' })
    expect(enRows.some(b => b.props.flexDirection === 'row-reverse' || b.props.alignItems === 'flex-end')).toBe(false)
    await ui.press({ key: 'p-lang-he' })
    for (const tx of await ui.findAll({ type: 'Text' })) {
      if (tx.text === '') continue
      expect([tx.text, tx.props.dir]).toEqual([tx.text, 'rtl'])
    }
    const boxes = await ui.findAll({ type: 'Box' })
    expect(boxes.some(b => b.props.flexDirection === 'row-reverse')).toBe(false)
    const rows = boxes.filter(b => b.props.flexDirection === 'row' && b.key !== undefined && /p-(new-row|now-.*-row|rec-btns|note-open-row)/.test(String(b.key)))
    for (const r of rows) expect(r.props.justifyContent).toBe('flex-end')
    await ui.unmount()
  })
})

describe('Actions look actionable, colours stay (0.8.1)', () => {
  test('every action is a real button with chrome, never plain or grey text', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const buttons = await ui.findAll({ type: 'Button' })
    expect(buttons.length > 3).toBe(true)
    for (const b of buttons) {
      expect([b.key, b.props.plain]).toEqual([b.key, undefined])
      expect([b.key, b.props.dimColor]).toEqual([b.key, undefined])
    }
    expect((await ui.find({ key: 'p-note-open' }))?.props.variant ?? 'secondary').toBe('secondary')
    await ui.unmount()
  })

  test('after a completed question the text colours are what they were on first open', async ($, on) => {
    const w = world(on)
    w.insights = THREE
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    const snap = async () => {
      const m = new Map<string, unknown>()
      for (const tx of await ui.findAll({ type: 'Text' })) m.set(tx.text, `${String(tx.props.dimColor)}|${String(tx.props.color)}`)
      return m
    }
    const first = await snap()
    const box = await ui.find({ type: 'Input', placeholder: EN.askPlaceholder })
    await ui.input({ key: box?.key ?? 'p-ask-input', text: 'What did I save?' })
    const later = await snap()
    for (const [text, style] of first) expect([text, later.get(text)]).toEqual([text, style])
    await ui.unmount()
  })
})

describe("What's new is kept across sessions (0.8.1)", () => {
  test('a new session after "Got it" shows no card', async ($, on) => {
    const w = world(on)
    w.plugin = '0.8.1'
    w.seen = '0.8.1' // the file the script keeps; the session state is empty
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await texts(ui)).not.toContain("What's new")
    await ui.unmount()
  })

  test('an update to a new version shows one card, and "Got it" keeps it away', async ($, on) => {
    const w = world(on)
    w.plugin = '0.8.1'
    w.seen = '0.8.0'
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await texts(ui)).toContain("What's new in 0.8.1")
    await ui.press({ key: 'p-new-ok' })
    expect(w.argv.some(a => a.join(' ').endsWith('aionas-panel.sh seen 0.8.1'))).toBe(true)
    expect(await texts(ui)).not.toContain("What's new in 0.8.1")
    await ui.unmount()
  })
})

describe('Send a note to support (W34-10)', () => {
  test('hidden without the support_note capability', async ($, on) => {
    const w = world(on)
    w.caps.support = 0
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await ui.find({ key: 'p-note-open' })).toBeUndefined()
    await ui.unmount()
  })

  test('open, the visible list, send: "Sent" with the reference', async ($, on) => {
    const w = world(on)
    w.context = 211_000
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-note-open' })
    await ui.press({ key: 'p-note-meta' })
    const list = await texts(ui)
    for (const label of ['person', 'computer', 'plan / route', 'plugin', 'Claude Code', 'surface', 'methods', 'band state', 'chat size', 'saving (tokens)', 'policy synced', 'pending update', 'sent at'])
      expect(list).toContain(`${label}: `)
    expect(list).toContain('Noa Levi · Acme · member')
    expect(list).toContain('mbp-noa')
    await ui.input({ key: 'p-note-input', text: 'The band is empty since this morning.' })
    const send = w.argv.findIndex(a => a.join(' ').includes('aionas-support-note.sh send'))
    expect(send >= 0).toBe(true)
    expect(w.argv[send]?.slice(-4)).toEqual(['desktop', 'claude_subscription', 'active', '211000'])
    expect(w.envs[send]?.AIONAS_SUPPORT_NOTE).toBe('The band is empty since this morning.')
    expect(w.argv[send]?.join(' ')).not.toContain('The band is empty')
    const all = await texts(ui)
    expect(all).toContain('✓ Sent. Support will answer you by email.')
    expect(all).toContain('Reference 123')
    await ui.unmount()
  })

  test('429: one plain line, the form stays with the draft', async ($, on) => {
    const w = world(on)
    w.noteReply = 'error\t429'
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-note-open' })
    await ui.input({ key: 'p-note-input', text: 'help' })
    expect(await texts(ui)).toContain(EN.noteRateLimited)
    expect(await ui.find({ key: 'p-note-input' })).toBeDefined()
    expect((await ui.find({ key: 'p-note-input' }))?.props.value).toBe('help')
    await ui.unmount()
  })

  test('an empty note is not sent', async ($, on) => {
    const w = world(on)
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-note-open' })
    await ui.input({ key: 'p-note-input', text: '   ' })
    expect(w.argv.some(a => a.join(' ').includes('aionas-support-note.sh send'))).toBe(false)
    expect(await texts(ui)).toContain(EN.noteInvalid)
    await ui.unmount()
  })
})

// AIO-1169 (AIO-1160 folded in, wave 34.1): the "Context at the start of every
// chat" card and the Optimize actions. The gateway is faked: the facts list
// what its policy answer listed (ids and versions only), and the use script
// answers what POST /enroll/v1/savings/prompts/{id}/use would. The text below
// is fake test text: the plugin holds no prompt text of its own.
const FAKE_TEXT = 'FAKE-GATEWAY-TEXT-1169 line one\nline two & more?'
const useOk = (id: string, text = FAKE_TEXT) => `ok\n${JSON.stringify({ prompt_id: id, version: '3', text, recorded: true })}`
const optKeys = async (ui: { findAll: (q: { type: string }) => Promise<{ key: string | undefined }[]> }) =>
  (await ui.findAll({ type: 'Button' })).map(b => String(b.key)).filter(k => k.startsWith('p-opt-')).sort()
const useCalls = (w: World) => w.argv.filter(a => a.join(' ').includes('commands/aionas-prompt-use.sh'))

describe('Optimize and the start-of-chat card (AIO-1169)', () => {
  test('pure: no savings_prompts, no entries; one entry per known section, first wins', () => {
    const lines = ['prompt\tstart_context\tctx.start\t3', 'prompt\tmethods\tm.opt\t1', 'prompt\tmethods\tm.other\t2', 'prompt\task\ta.x\t1', 'prompt\tfor_you\t../x\t1']
    const off = parsePanelFacts([`cap\tsavings_prompts\t0`, ...lines].join('\n'))
    expect(off.prompts).toEqual([])
    const on_ = parsePanelFacts([`cap\tsavings_prompts\t1`, ...lines].join('\n'))
    expect(on_.prompts).toEqual([
      { section: 'start_context', id: 'ctx.start', version: '3' },
      { section: 'methods', id: 'm.opt', version: '1' },
    ])
    expect(promptFor(on_, 'methods', 'desktop')?.id).toBe('m.opt')
    expect(promptFor(on_, 'methods', 'vscode')).toBeUndefined()
    expect(promptFor(on_, 'this_chat', 'terminal')).toBeUndefined()
    expect(promptText(JSON.stringify({ prompt_id: 'm.opt', text: 'x' }), 'm.opt')).toBe('x')
    expect(promptText(JSON.stringify({ prompt_id: 'other', text: 'x' }), 'm.opt')).toBeUndefined()
    expect(promptText(JSON.stringify({ prompt_id: 'm.opt', text: '' }), 'm.opt')).toBeUndefined()
    expect(promptText('not json', 'm.opt')).toBeUndefined()
  })

  test('no savings_prompts capability: no card and no Optimize, even with entries', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 0
    w.prompts = [['start_context', 'ctx.start', '3'], ['methods', 'm.opt', '1']]
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await optKeys(ui)).toEqual([])
    expect(await ui.find({ key: 'p-start' })).toBeUndefined()
    expect(await texts(ui)).not.toContain(EN.startTitle)
    await ui.unmount()
  })

  test('capability but no entry (or no gateway: the facts list none): no card and no Optimize', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 1
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
    expect(await optKeys(ui)).toEqual([])
    expect(await texts(ui)).not.toContain(EN.startTitle)
    await ui.unmount()
  })

  test('exactly one Optimize per section with an entry, none elsewhere; the card with its entry', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 1
    w.insights = THREE
    w.prompts = [['start_context', 'ctx.start', '3'], ['methods', 'm.opt', '1'], ['for_you', 'r.opt', '2'], ['unknown_part', 'u.x', '1']]
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    expect(await optKeys(ui)).toEqual(['p-opt-for_you', 'p-opt-methods', 'p-opt-start_context'])
    const all = await texts(ui)
    expect(all).toContain(EN.startTitle)
    expect(all).toContain(EN.startWhy)
    expect(all).not.toContain(FAKE_TEXT)
    expect(useCalls(w).length).toBe(0)
    await ui.unmount()
  })

  test('the Optimize actions are drawn only in the desktop app and the terminal', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 1
    w.prompts = [['start_context', 'ctx.start', '3'], ['methods', 'm.opt', '1']]
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'vscode' } as never)
    expect(await optKeys(ui)).toEqual([])
    await ui.unmount()
  })

  test('Desktop: one use call, then a new chat with the gateway text in this folder', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 1
    w.prompts = [['start_context', 'ctx.start', '3']]
    w.useReply = useOk('ctx.start')
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-opt-start_context' })
    const calls = useCalls(w)
    expect(calls.length).toBe(1)
    const args = (calls[0] ?? []).slice(-3)
    expect(args.slice(0, 2)).toEqual(['ctx.start', 'desktop'])
    expect(/^[A-Za-z0-9_-]{8,64}$/.test(args[2] ?? '')).toBe(true)
    const open = w.argv.find(a => a.join(' ').includes('handoff-wake.sh open-app'))
    expect(open?.[open.length - 1]).toBe(`claude://code/new?q=${encodeURIComponent(FAKE_TEXT)}&folder=${encodeURIComponent('/work/repo')}`)
    expect(w.toasts).toContain(EN.optimizeOpened)
    expect(w.copies).toEqual([])
    await ui.unmount()
  })

  test('Desktop: the app link fails, so the text is copied and a toast says so', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 1
    w.prompts = [['methods', 'm.opt', '1']]
    w.useReply = useOk('m.opt')
    w.openCode = 1
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-opt-methods' })
    expect(w.copies).toEqual([FAKE_TEXT])
    expect(w.toasts).toContain(EN.optimizeCopied)
    await ui.unmount()
  })

  test('Terminal: /clear, then the text goes in the prompt box', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 1
    w.prompts = [['this_chat', 'c.opt', '1']]
    w.useReply = useOk('c.opt')
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
    await ui.press({ key: 'p-opt-this_chat' })
    expect((useCalls(w)[0] ?? []).slice(-3, -1)).toEqual(['c.opt', 'terminal'])
    expect(w.commands).toContain('clear')
    expect(w.fills).toEqual([FAKE_TEXT])
    expect(w.argv.some(a => a.join(' ').includes('open-app'))).toBe(false)
    await ui.unmount()
  })

  test('a failed POST shows a short error and opens nothing; pressing again reuses the event_uid', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 1
    w.prompts = [['start_context', 'ctx.start', '3']]
    w.useReply = 'error\t503'
    w.useCode = 1
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
    await ui.press({ key: 'p-opt-start_context' })
    expect(await texts(ui)).toContain(fill(EN.optimizeFailed, { code: '503' }))
    expect(w.commands).not.toContain('clear')
    expect(w.fills).toEqual([])
    expect(w.copies).toEqual([])
    w.useReply = useOk('ctx.start')
    w.useCode = 0
    await ui.press({ key: 'p-opt-start_context' })
    const calls = useCalls(w)
    expect(calls.length).toBe(2)
    expect(calls[1]?.[calls[1].length - 1]).toBe(calls[0]?.[calls[0].length - 1])
    expect(w.fills).toEqual([FAKE_TEXT])
    // a new press after the success is a new use: a new event_uid
    await ui.press({ key: 'p-opt-start_context' })
    const third = useCalls(w)[2]
    expect(third?.[third.length - 1]).not.toBe(calls[0]?.[calls[0].length - 1])
    await ui.unmount()
  })

  test('an answer for another prompt (or without text) opens nothing', async ($, on) => {
    const w = world(on)
    w.caps.prompts = 1
    w.prompts = [['methods', 'm.opt', '1']]
    w.useReply = useOk('other.prompt')
    await start($)
    const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
    await ui.press({ key: 'p-opt-methods' })
    expect(w.argv.some(a => a.join(' ').includes('open-app'))).toBe(false)
    expect(w.copies).toEqual([])
    expect(await texts(ui)).toContain(fill(EN.optimizeFailed, { code: '000' }))
    await ui.unmount()
  })
})
