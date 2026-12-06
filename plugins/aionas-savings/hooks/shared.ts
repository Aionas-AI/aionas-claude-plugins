// aionas-savings: what the mod's modules share (wave 34, foundation F).
// hooks/mod.tsx (band, effort, handoff; P1a), hooks/panel.tsx (side panel;
// P1b) and hooks/usage.tsx (usage windows; P1c) are one module graph loaded
// from hooks.json's "./mod.tsx": this file is the only place they meet, so no
// lane imports another lane's code.
//
// Rules for every module of the mod:
// - No value import from 'claude-code' in this file, and in the others only
//   behind a guard: an engine older than 2.1.330 has no atoms, no panel, no
//   $.model.complete, no $.session.usage. A missing export or a throwing
//   registration must never take the 0.7.0 band, effort grant, handoff or
//   limit guard down with it (mod.tsx registers panel.tsx and usage.tsx
//   inside try/catch; typeof checks and try/catch around each newer call).
// - The privacy gate (tests/unit/band-privacy-gate.test.sh) reads every
//   module: no $.http, no $.session.messages / append, no $.fs, no
//   ~/.claude/projects, no credential.
import type { EngineInterface } from 'claude-code'

export const PLUGIN = 'aionas-savings' as const
export const PANE_ID = 'aionas-panel'

export type Ran = { code: number; out: string }

// One rate-limit window as the engine last measured it (P1c writes, the band
// reads): whole percent, reset and reading time in epoch seconds.
export type UsageWindow = { pct: number; resetsAt: number; at: number }

// Data only: the engine checks every call statically (a callee must be a
// function declared in, or imported from, the module's own files), so a
// function kept here could not be called from another module. Share values;
// call the exported functions below.
export type Shared = {
  // the bash mod.tsx resolved for this session (Git Bash on Windows)
  bash: string | undefined
  isBashMissing: boolean
  usage: { fiveHour?: UsageWindow; sevenDay?: UsageWindow }
}

const shared: Shared = { bash: undefined, isBashMissing: false, usage: {} }

export const sharedState = (): Shared => shared

// mod.tsx hands over the bash it resolved (session start, and each run).
export function shareBash(bash: string, isMissing: boolean): void {
  shared.bash = bash
  shared.isBashMissing = isMissing
}

export function scriptPath(root: string, path: string): string {
  return `${root.replace(/\\/g, '/')}/${path}`
}

// Runs one of the plugin's scripts the way mod.tsx does: the resolved bash,
// argument vector (no shell, nothing typed is parsed by a shell),
// AIONAS_SESSION_ID plus the extra environment, 15 s. Before mod.tsx resolved
// bash (or where there is none) it runs nothing: { code: 127 }.
export async function runScript($: EngineInterface, argv: string[], env: Record<string, string> = {}): Promise<Ran> {
  const bash = shared.bash
  if (bash === undefined || bash === '' || shared.isBashMissing) return { code: 127, out: '' }
  try {
    const sid = await $.session.id().catch(() => '')
    const r = await $.process.run([bash, ...argv], { timeoutMs: 15000, env: { ...env, AIONAS_SESSION_ID: sid } })
    return { code: r.exitCode, out: r.stdout.trim() }
  } catch {
    return { code: 127, out: '' }
  }
}
