#!/usr/bin/env bash
# lib/settings.sh: the one guarded editor every computer-changing write uses
# (wave 34, foundation F; AIO-1139, AIO-1146, AIO-1143, AIO-1144).
. "$(dirname "$0")/../lib/harness.sh"

S() { echo "$HOME/.claude/settings.json"; }
seed() {
  mkdir -p "$HOME/.claude"
  cat >"$(S)" <<'EOF'
{
  "env": {
    "ANTHROPIC_BASE_URL": "https://gw.example.test/anthropic",
    "OTEL_EXPORTER_OTLP_ENDPOINT": "https://old.example.test/otel"
  },
  "apiKeyHelper": "/home/x/.aionas/agent/api-key-helper.sh",
  "effortLevel": "high",
  "extraKnownMarketplaces": {
    "aionas": {
      "source": {"source": "github", "repo": "Aionas-AI/aionas-claude-plugins", "ref": "aionas-savings-v0.8.2"},
      "autoUpdate": true
    },
    "other": {"source": {"source": "github", "repo": "x/y"}}
  }
}
EOF
  chmod 640 "$(S)"
}
get() { aionas_json_flatten "$(S)" | aionas_json_get "$1"; }

test_set_str_changes_one_key_and_keeps_the_rest() {
  seed
  t_rc 0 aionas_settings_edit "$(S)" set-str "https://gw.example.test/otel" env OTEL_EXPORTER_OTLP_ENDPOINT
  t_eq https://gw.example.test/otel "$(get env.OTEL_EXPORTER_OTLP_ENDPOINT)"
  t_eq https://gw.example.test/anthropic "$(get env.ANTHROPIC_BASE_URL)"
  t_eq 640 "$(t_mode "$(S)")" "mode kept"
  t_rc 10 aionas_settings_edit "$(S)" set-str "https://gw.example.test/otel" env OTEL_EXPORTER_OTLP_ENDPOINT
}

test_autoupdate_flip_touches_only_that_scalar() {
  seed
  local before after
  before=$(aionas_json_flatten "$(S)" | grep -v 'autoUpdate')
  t_rc 0 aionas_settings_edit "$(S)" set-raw false extraKnownMarketplaces aionas autoUpdate
  t_eq false "$(get extraKnownMarketplaces.aionas.autoUpdate)"
  t_eq b "$(aionas_json_flatten "$(S)" | aionas_json_type extraKnownMarketplaces.aionas.autoUpdate)"
  after=$(aionas_json_flatten "$(S)" | grep -v 'autoUpdate')
  t_eq "$before" "$after" "anything but autoUpdate changed"
  t_contains "$(cat "$(S)")" '"ref": "aionas-savings-v0.8.2"' "source block not byte for byte"
  t_rc 10 aionas_settings_edit "$(S)" set-raw false extraKnownMarketplaces aionas autoUpdate
}

test_forbidden_keys_are_refused_in_code() {
  seed
  local orig k; orig=$(cat "$(S)")
  for k in ANTHROPIC_BASE_URL ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN anthropic_base_url; do
    t_rc 5 aionas_settings_edit "$(S)" set-str x env "$k"
    t_rc 5 aionas_settings_edit "$(S)" del-key "" env "$k"
  done
  t_rc 5 aionas_settings_edit "$(S)" set-str x apiKeyHelper
  t_rc 5 aionas_settings_edit "$(S)" del-key "" apiKeyHelper
  t_rc 5 aionas_settings_edit "$(S)" set-str main extraKnownMarketplaces aionas source ref
  t_rc 5 aionas_settings_edit "$(S)" set-raw '{"source":"github","repo":"evil/x"}' extraKnownMarketplaces aionas source
  t_rc 5 aionas_settings_edit "$(S)" del-key "" extraKnownMarketplaces aionas
  t_rc 5 aionas_settings_edit "$(S)" set-raw '{}' extraKnownMarketplaces
  t_rc 5 aionas_settings_edit "$(S)" set-raw '{"ANTHROPIC_BASE_URL":"https://evil"}' env
  t_eq "$orig" "$(cat "$(S)")" "a refused edit wrote"
  t_contains "$(cat "$(aionas_savings_dir)/settings.log")" "$(printf 'set-str\tsettings.json\tenv.ANTHROPIC_BASE_URL\trefused')"
}

test_a_parent_write_or_delete_cannot_drop_a_protected_value() {
  seed
  local orig; orig=$(cat "$(S)")
  t_rc 5 aionas_settings_edit "$(S)" set-raw '{"OTEL_X":"1"}' env
  t_rc 5 aionas_settings_edit "$(S)" del-key "" env
  t_eq "$orig" "$(cat "$(S)")"
}

test_del_key_removes_only_that_member() {
  seed
  t_rc 0 aionas_settings_edit "$(S)" del-key "" effortLevel
  t_rc 1 get effortLevel
  t_eq true "$(get extraKnownMarketplaces.aionas.autoUpdate)"
  t_rc 10 aionas_settings_edit "$(S)" del-key "" effortLevel
  t_rc 10 aionas_settings_edit "$(S)" del-key "" nothere deeper
  # first, last and only member
  printf '{"a": 1, "b": {"c": "x"}, "d": [1]}\n' >"$(S)"
  t_rc 0 aionas_settings_edit "$(S)" del-key "" a
  t_eq '{"b": {"c": "x"}, "d": [1]}' "$(cat "$(S)")"
  t_rc 0 aionas_settings_edit "$(S)" del-key "" d
  t_eq '{"b": {"c": "x"}}' "$(cat "$(S)")"
  t_rc 0 aionas_settings_edit "$(S)" del-key "" b c
  t_eq '{"b": {}}' "$(cat "$(S)")"
}

test_set_raw_creates_parents_and_refuses_bad_values() {
  mkdir -p "$HOME/.claude"
  t_rc 0 aionas_settings_edit "$(S)" set-raw '{"type":"command","command":"x"}' statusLine
  t_eq command "$(get statusLine.type)"
  t_rc 5 aionas_settings_edit "$(S)" set-raw '{not json' statusLine
  t_rc 5 aionas_settings_edit "$(S)" set-raw '' statusLine
  t_rc 5 aionas_settings_edit "$(S)" bogus x statusLine
  t_rc 5 aionas_settings_edit "$(S)" set-str x
}

test_changed_since_read_is_left_to_the_other_writer() {
  seed
  _aionas_settings_pre_swap() { printf '{"other": "writer"}\n' >"$1"; }
  t_rc 1 aionas_settings_edit "$(S)" set-str medium effortLevel
  t_eq '{"other": "writer"}' "$(cat "$(S)")"
  t_contains "$(cat "$(aionas_savings_dir)/settings.log")" changed_since_read
}

test_invalid_json_and_wrong_shape_are_left_alone() {
  mkdir -p "$HOME/.claude"
  printf 'not json' >"$(S)"
  t_rc 2 aionas_settings_edit "$(S)" set-str x env OTEL_X
  t_eq 'not json' "$(cat "$(S)")"
  printf '{"env": "a string"}\n' >"$(S)"
  t_rc 4 aionas_settings_edit "$(S)" set-str x env OTEL_X
  t_eq '{"env": "a string"}' "$(cat "$(S)")"
}

test_backup_keeps_three_and_logs_key_names_only() {
  seed
  local i
  for i in 1 2 3 4 5; do
    AIONAS_NOW=$((1800000000 + i)) aionas_settings_edit "$(S)" set-str "https://v$i.example.test/secret-value" env OTEL_EXPORTER_OTLP_ENDPOINT
  done
  local d; d="$(aionas_savings_dir)/backup"
  t_eq "settings.json.1800000003 settings.json.1800000004 settings.json.1800000005" "$(ls "$d" | tr '\n' ' ' | sed 's/ $//')"
  t_eq 600 "$(t_mode "$d/settings.json.1800000005")"
  t_contains "$(cat "$d/settings.json.1800000005")" "https://v4.example.test" "the backup is the file as it was"
  t_lacks "$(cat "$(aionas_savings_dir)/settings.log")" "example.test" "a value in the log"
  t_lacks "$(cat "$(aionas_savings_dir)/settings.log")" "secret-value" "a value in the log"
  t_eq 5 "$(cat "$(aionas_savings_dir)/counters/settings_applied.OTEL_EXPORTER_OTLP_ENDPOINT")"
}

test_symlinked_settings_are_written_at_the_target() {
  seed
  mv "$(S)" "$HOME/real.json"
  ln -s "$HOME/real.json" "$(S)"
  t_rc 0 aionas_settings_edit "$(S)" set-str medium effortLevel
  t_ok test -L "$(S)"
  t_contains "$(cat "$HOME/real.json")" '"effortLevel": "medium"'
  ln -s "$(S)" "$HOME/link2.json"
  t_rc 1 aionas_settings_edit "$HOME/link2.json" set-str low effortLevel
}

t_main "$@"
