// The usage windows from the mod (hooks/usage.tsx, AIO-1134), run by
// `claude plugin test` on Claude Code 2.1.330 (the 2.1.299 kit has no
// $.session.usage). The post script is mocked at process.run; its own
// behaviour (body, throttle, ids, capability) is covered by
// tests/unit/usage-post.test.sh.
import { describe, expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import { band, decide, readLimits } from '../hooks/usage.tsx'

const T0 = 1792490400 // 2026-10-20T10:00:00Z
const RESET5 = '2026-10-20T13:00:00Z'
const RESET7 = '2026-10-23T10:00:00Z'
const EPOCH5 = Date.parse(RESET5) / 1000
const EPOCH7 = Date.parse(RESET7) / 1000

type World = { posts: string[][]; reply: string; code: number; clock: ReturnType<typeof mock.clock>; limits: unknown[]; surfaces: string[]; allArgv: string[][] }

function world(on: On): World {
  const w: World = {
    posts: [],
    allArgv: [],
    reply: 'posted',
    code: 0,
    clock: mock.clock(on, { now: T0 * 1000 }),
    limits: [],
    surfaces: ['terminal'],
  }
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.id', () => ({ value: 'sess-usage-1' }))
  on('session.cwd', () => ({ value: '/work/repo' }))
  on('session.surfaces', () => ({ value: w.surfaces }) as never)
  on('command.register', ($, e) => ({ value: { command: e.name } }))
  on('env.get', () => ({ value: undefined }))
  on('env.set', () => ({ value: undefined }))
  on('settings.read', () => ({ value: {} }) as never)
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('session.usage', () => ({ value: { startedAt: T0, context: { window: 1000000 }, rateLimits: w.limits, cost: {} } }) as never)
  on('ui.toast', () => ({ value: undefined }))
  on('process.run', ($, e) => {
    w.allArgv.push([...e.argv])
    let stdout = ''
    let exitCode = 0
    if (e.argv.some(a => a.endsWith('aionas-usage-post.sh'))) {
      w.posts.push(e.argv.slice(-3))
      stdout = w.reply
      exitCode = w.code
    }
    return { value: { exitCode, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  return w
}

const lim = (five: number | undefined, seven: number | undefined, f5 = RESET5, f7 = RESET7) =>
  [
    ...(five === undefined ? [] : [{ kind: 'five_hour', percentUsed: five, resetsAt: f5 }]),
    ...(seven === undefined ? [] : [{ kind: 'seven_day', percentUsed: seven, resetsAt: f7 }]),
  ]

async function start($: any): Promise<void> {
  await $.session.start({ cwd: '/work/repo', surface: 'terminal', isInteractive: true })
}
async function measure($: any, w: World, rateLimits: unknown[], changed: string[] = ['rateLimits']): Promise<void> {
  await $.session.measure({ context: { tokens: 1000, window: 1000000 }, rateLimits, changed })
  await w.clock.settle()
}

describe('usage windows: reading the engine figures', () => {
  test('the real 2.1.330 shape: kind, percentUsed (one decimal), resetsAt as ISO', () => {
    const got = readLimits(lim(23.5, 7))
    expect(got.five).toEqual({ pct: 24, resetsAt: EPOCH5 })
    expect(got.seven).toEqual({ pct: 7, resetsAt: EPOCH7 })
  })
  test('an empty list (an API-key session), a spend limit and junk give no figure', () => {
    expect(readLimits([])).toEqual({})
    expect(readLimits(undefined)).toEqual({})
    expect(readLimits([{ kind: 'spend_limit', percentUsed: 40, resetsAt: RESET7 }])).toEqual({})
    expect(readLimits([{ kind: 'five_hour', percentUsed: 'x', resetsAt: RESET5 }, { kind: 'seven_day', percentUsed: 5 }])).toEqual({})
  })
  test('bands: 50, 80, 90 and 100 are the crossings', () => {
    expect([0, 49, 50, 79, 80, 89, 90, 99, 100].map(band)).toEqual([0, 0, 1, 1, 2, 2, 3, 3, 4])
  })
  test('the weekly figure waits 10 minutes after the last try; a five-hour crossing does not', () => {
    const tried = { pct: 40, resetsAt: EPOCH7, at: 1_000_000 }
    expect(decide('seven_day', { pct: 41, resetsAt: EPOCH7 }, tried, 1_000_000 + 599_000)).toEqual({ go: 'later', waitMs: 1000 })
    expect(decide('seven_day', { pct: 41, resetsAt: EPOCH7 }, tried, 1_000_000 + 600_000)).toEqual({ go: 'now' })
    expect(decide('seven_day', { pct: 40, resetsAt: EPOCH7 + 5 }, tried, 9e9)).toEqual({ go: 'skip' })
    expect(decide('five_hour', { pct: 80, resetsAt: EPOCH5 }, { pct: 79, resetsAt: EPOCH5, at: 1 }, 2)).toEqual({ go: 'now' })
    expect(decide('five_hour', { pct: 78, resetsAt: EPOCH5 }, { pct: 51, resetsAt: EPOCH5, at: 1 }, 2)).toEqual({ go: 'skip' })
  })
})

describe('usage windows: what the mod sends', () => {
  test('a measure with both windows posts the weekly and the five-hour figure once each', async ($, on) => {
    const w = world(on)
    await start($)
    await measure($, w, lim(12, 41))
    expect(w.posts).toEqual([
      ['seven_day', '41', String(EPOCH7)],
      ['five_hour', '12', String(EPOCH5)],
    ])
  })

  test('the same figures again inside the throttle post nothing', async ($, on) => {
    const w = world(on)
    await start($)
    await measure($, w, lim(12, 41))
    await measure($, w, lim(12, 41), ['context'])
    await measure($, w, lim(12, 41))
    expect(w.posts.length).toBe(2)
  })

  test('a weekly change inside 10 minutes waits, then posts once when the time is up', async ($, on) => {
    const w = world(on)
    await start($)
    await measure($, w, lim(12, 41))
    await w.clock.advance(120_000)
    await measure($, w, lim(12, 42))
    expect(w.posts.filter(p => p[0] === 'seven_day').length).toBe(1)
    await w.clock.advance(600_000)
    await w.clock.settle()
    const weekly = w.posts.filter(p => p[0] === 'seven_day')
    expect(weekly.length).toBe(2)
    expect(weekly[1]).toEqual(['seven_day', '42', String(EPOCH7)])
  })

  test('the five-hour figure posts on a crossing and on a new reset only', async ($, on) => {
    const w = world(on)
    await start($)
    await measure($, w, lim(12, undefined))
    await measure($, w, lim(49, undefined))
    expect(w.posts.length).toBe(1)
    await measure($, w, lim(50, undefined))
    await measure($, w, lim(79, undefined))
    await measure($, w, lim(80, undefined))
    expect(w.posts.map(p => p[1])).toEqual(['12', '50', '80'])
    await measure($, w, lim(3, undefined, '2026-10-20T18:00:00Z'))
    expect(w.posts.length).toBe(4)
  })

  test('the five-hour figure is due again 10 minutes after its last post', () => {
    const tried = { pct: 51, resetsAt: EPOCH5, at: 1_000_000 }
    const w = { pct: 52, resetsAt: EPOCH5 }
    expect(decide('five_hour', w, undefined, 1)).toEqual({ go: 'now' })
    expect(decide('five_hour', w, tried, 1_000_000 + 599_000)).toEqual({ go: 'skip' })
    expect(decide('five_hour', w, tried, 1_000_000 + 600_000)).toEqual({ go: 'now' })
  })

  test('the same five-hour band posts again after 10 minutes, and not before', async ($, on) => {
    const w = world(on)
    await start($)
    await measure($, w, lim(12, undefined))
    await w.clock.advance(599_000)
    await measure($, w, lim(13, undefined))
    expect(w.posts.length).toBe(1)
    await w.clock.advance(1000)
    await measure($, w, lim(14, undefined))
    expect(w.posts.map(p => p[1])).toEqual(['12', '14'])
  })

  test('no rate limits (an API-key session) sends nothing and spawns nothing', async ($, on) => {
    const w = world(on)
    await start($)
    await measure($, w, [])
    await measure($, w, [], ['context'])
    expect(w.posts).toEqual([])
    expect(w.allArgv.filter(a => a.some(x => x.includes('usage-post')))).toEqual([])
  })

  test('session start posts the figures it can read', async ($, on) => {
    const w = world(on)
    w.limits = lim(20, 55)
    await start($)
    await w.clock.settle()
    expect(w.posts.map(p => p[0]).sort()).toEqual(['five_hour', 'seven_day'])
  })

  test('a gateway that cannot take it (skipped_*) is not asked again for 30 minutes', async ($, on) => {
    const w = world(on)
    w.reply = 'skipped_no_capability'
    await start($)
    await measure($, w, lim(12, 41))
    await measure($, w, lim(60, 42))
    expect(w.posts.length).toBe(1)
    await w.clock.advance(1_800_000)
    await measure($, w, lim(95, 43))
    expect(w.posts.length).toBeGreaterThan(1)
  })

  test('a failed post is retried after 5 minutes, not on every change', async ($, on) => {
    const w = world(on)
    w.code = 1
    w.reply = ''
    await start($)
    await measure($, w, lim(undefined, 41))
    await measure($, w, lim(undefined, 42))
    expect(w.posts.length).toBe(1)
    await w.clock.advance(300_000)
    await measure($, w, lim(undefined, 43))
    expect(w.posts.length).toBe(2)
  })

  test('the figure is passed as three arguments only: kind, percent, reset', async ($, on) => {
    const w = world(on)
    await start($)
    await measure($, w, lim(12, 41))
    for (const p of w.posts) expect(p).toHaveLength(3)
    for (const a of w.allArgv.filter(a => a.some(x => x.endsWith('aionas-usage-post.sh')))) expect(a.slice(-3).join(' ')).not.toMatch(/uuid|@|[A-Za-z]{4,}\//i)
  })
})

describe('usage windows: Claude Desktop (0.8.2)', () => {
  test('a Desktop start (no surface yet, not interactive) still reads the figures once a surface attaches', async ($, on) => {
    const w = world(on)
    w.limits = lim(20, 55)
    await $.session.start({ cwd: '/work/repo', surface: null, isInteractive: false })
    await w.clock.advance(6000)
    await w.clock.settle()
    expect(w.posts.map(p => p[0]).sort()).toEqual(['five_hour', 'seven_day'])
  })

  test('a headless child (no surface, nobody at the prompt, none attaches) reads nothing', async ($, on) => {
    const w = world(on)
    w.surfaces = []
    w.limits = lim(20, 55)
    await $.session.start({ cwd: '/work/repo', surface: null, isInteractive: false })
    await w.clock.advance(6000)
    await w.clock.settle()
    expect(w.posts).toEqual([])
  })

  test('a new reading asks for a redraw so the band shows the 5-hour figure', async ($, on) => {
    const w = world(on)
    let renders = 0
    on('ui.invalidate', () => {
      renders++
      return { value: undefined } as never
    })
    await start($)
    const before = renders
    await measure($, w, lim(12, 41))
    expect(renders).toBeGreaterThan(before)
    const again = renders
    await measure($, w, lim(12, 41))
    expect(renders).toBe(again)
  })

  test('only a weekly figure from the engine leaves the 5-hour figure out (never invented)', async ($, on) => {
    const w = world(on)
    await start($)
    await measure($, w, lim(undefined, 41))
    expect(w.posts).toEqual([['seven_day', '41', String(EPOCH7)]])
  })

  test('a failed post is counted on this computer only, by name', async ($, on) => {
    const w = world(on)
    w.code = 1
    w.reply = ''
    await start($)
    await measure($, w, lim(undefined, 41))
    const counted = w.allArgv.filter(a => a.some(x => x.endsWith('aionas-local-count.sh')))
    expect(counted.map(a => a.slice(-2)[0])).toContain('usage_post_failed')
  })
})
