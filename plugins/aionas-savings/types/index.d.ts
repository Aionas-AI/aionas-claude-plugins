// aionas-savings: the mod's own persisted state (wave 34, foundation F), kept
// by the engine per plugin (atoms; shown as $.state.get / $.state.set in the
// validate report). Values are names, versions and numbers only: never a
// prompt, a reply, a path or anything typed in the chat.
//   whatsNewSeenVersion  the plugin version whose What's-new card was seen
//                        ("" until the first session records it silently)
//   panelLang            the side panel's language (the band stays English)
//   insightCooldowns     per recommendation id: when it was shown, dismissed
//                        or acted on (epoch seconds), sent as suppress=
//   noteDraft            the support note being typed, kept until sent (the
//                        person's own words, on this computer only)
export type PanelLang = 'en' | 'he'
export type InsightCooldown = { shownAt?: number; dismissedAt?: number; actedAt?: number }

declare module 'claude-code' {
  interface PluginState {
    'aionas-savings': {
      whatsNewSeenVersion: string
      panelLang: PanelLang
      insightCooldowns: Record<string, InsightCooldown>
      noteDraft: string
    }
  }
}
