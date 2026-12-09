// aionas-savings: "Ask about your usage" in the side panel (AIO-1150).
//
// One question to Sonnet through the person's own Claude connection
// ($.model.complete; it counts there, query_source plugin_model_complete),
// answering ONLY from the panel's own data: the same numbers and names the
// panel shows (askData builds it), never the chat, a file, a path or anything
// the person did not see in the panel. Each answer keeps its model, time and
// token counts, and "what was sent" (the exact system and prompt), in memory
// only: nothing here is written to disk or logged (the design preview's file
// log is not ported).
//
// Engine guard: $.model.complete is 2.1.330 API; on an older engine the call
// throws, the answer is `unavailable` and the panel says so.
import type { EngineInterface } from 'claude-code'

export const ASK_MODEL = 'sonnet'
export const ASK_MAX_TOKENS = 500
export const ASK_TIMEOUT_MS = 60_000
export const ASK_QUESTION_MAX = 500

export const ASK_SYSTEM =
  'You are the Aionas savings assistant inside Claude Code. Answer ONLY from the JSON data in the user message: ' +
  "this person's own usage and savings as the Aionas panel shows them. If the data does not answer the question, say so " +
  'in one line and say what would answer it. Never invent numbers. Plain language, short (at most 5 sentences or 4 ' +
  'bullets), in the language of the question. Recommend concrete next steps when asked what to do.'

export type AskMeta = { model: string; ms: number; inTokens: number; outTokens: number; isAnswered: boolean }
export type AskResult = { answer: string | undefined; reason: string | undefined; meta: AskMeta | undefined; sent: string }

// The prompt: the panel's data, then the question (cut at 500 characters).
export function askPrompt(data: string, question: string): string {
  return `DATA:\n${data}\n\nQUESTION:\n${question.trim().slice(0, ASK_QUESTION_MAX)}`
}

export async function askModel($: EngineInterface, question: string, data: string): Promise<AskResult> {
  const prompt = askPrompt(data, question)
  let started = 0
  try {
    started = await $.clock.now()
  } catch {
    started = 0
  }
  try {
    const r = await $.model.complete({ model: ASK_MODEL, system: ASK_SYSTEM, prompt, maxTokens: ASK_MAX_TOKENS, timeoutMs: ASK_TIMEOUT_MS })
    let ended = started
    try {
      ended = await $.clock.now()
    } catch {
      ended = started
    }
    const u = r.usage
    const inTokens = u === undefined ? 0 : u.input_tokens + u.cache_read_input_tokens + u.cache_creation_input_tokens
    const meta: AskMeta = { model: ASK_MODEL, ms: Math.max(0, ended - started), inTokens, outTokens: u === undefined ? 0 : u.output_tokens, isAnswered: r.isAnswered }
    if (r.isAnswered) return { answer: r.text, reason: undefined, meta, sent: prompt }
    return { answer: undefined, reason: String(r.reason ?? 'no-answer'), meta, sent: prompt }
  } catch (err) {
    // An engine without $.model.complete (older than 2.1.330) throws a TypeError.
    return { answer: undefined, reason: err instanceof TypeError ? 'unavailable' : 'error', meta: undefined, sent: prompt }
  }
}
