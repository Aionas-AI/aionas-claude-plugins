#!/usr/bin/env bash
# lib/claude-bin.sh: the running Claude Code found from CLAUDE_PID (never
# PATH) and its --version self-check (wave 34, foundation F; AIO-1146 point 2,
# W34-2).
. "$(dirname "$0")/../lib/harness.sh"

U() { echo "$(aionas_savings_dir)/update"; }
os_is() { # darwin|linux|windows: a fake uname
  local f; f="$T_ROOT/uname.$1"
  case "$1" in darwin) printf '#!/bin/sh\necho Darwin\n' >"$f" ;; linux) printf '#!/bin/sh\necho Linux\n' >"$f" ;; windows) printf '#!/bin/sh\necho MINGW64_NT-10.0\n' >"$f" ;; esac
  chmod +x "$f"; export AIONAS_UNAME="$f"
}
# fake_claude PATH [BODY]: an executable that answers --version (and records
# its environment next to itself).
fake_claude() {
  mkdir -p "$(dirname "$1")"
  printf '#!/bin/sh\nenv >"%s.env"\n%s\n' "$1" "${2:-echo \"2.1.330 (Claude Code)\"}" >"$1"
  chmod +x "$1"
}
# ps_says TEXT: /bin/ps stand-in that prints TEXT for -o comm= -p <pid>.
ps_says() {
  local f; f=$(mktemp "$T_ROOT/ps.XXXXXX")
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s.args"\nprintf "%%s   \\n" "%s"\n' "$f" "$1" >"$f"
  chmod +x "$f"; export AIONAS_PS="$f"
}

test_no_pid_means_unavailable() {
  unset CLAUDE_PID
  t_rc 1 aionas_claude_bin_check
  t_eq unavailable:no_pid "$(cat "$(U)/selfcheck")"
  t_eq unavailable:no_pid "$(aionas_claude_selfcheck)"
  t_ok test ! -e "$(U)/binary"
  CLAUDE_PID=12x t_rc 1 aionas_claude_bin >/dev/null
}

test_macos_desktop_binary_with_spaces_passes_in_a_clean_env() {
  os_is darwin
  local b="$HOME/Library/Application Support/Claude/claude-code/2.1.330/4262a1/claude.app/Contents/MacOS/claude"
  fake_claude "$b"
  ps_says "$b"
  export CLAUDE_PID=4242 SECRET_IN_SESSION=leak ANTHROPIC_API_KEY=sk-test
  t_eq "$b" "$(aionas_claude_bin)"
  t_contains "$(cat "$AIONAS_PS.args")" "-o comm= -p 4242"
  t_rc 0 aionas_claude_bin_check
  t_eq ok "$(cat "$(U)/selfcheck")"
  t_eq "$b" "$(cat "$(U)/binary")"
  t_eq 4242 "$(cat "$(U)/pid")"
  t_eq 2.1.330 "$(cat "$(U)/claude_version")"
  local env; env=$(cat "$b.env")
  t_contains "$env" "HOME=$HOME"
  t_lacks "$env" SECRET_IN_SESSION "the session's environment reached --version"
  t_lacks "$env" ANTHROPIC_API_KEY
  t_lacks "$env" CLAUDE_PID
}

test_never_taken_from_path() {
  os_is darwin
  mkdir -p "$HOME/evil"; fake_claude "$HOME/evil/claude"
  ps_says ""
  export CLAUDE_PID=4242
  PATH="$HOME/evil:$PATH" t_rc 1 aionas_claude_bin_check
  t_eq unavailable:not_found "$(cat "$(U)/selfcheck")"
  t_ok test ! -e "$HOME/evil/claude.env"
}

test_relative_or_other_names_are_refused() {
  os_is darwin
  export CLAUDE_PID=4242
  ps_says claude; t_eq bad_path "$(aionas_claude_bin)"
  fake_claude "$HOME/bin/node"; ps_says "$HOME/bin/node"; t_eq not_claude "$(aionas_claude_bin)"
  ps_says "$HOME/missing/claude"; t_eq not_found "$(aionas_claude_bin)"
  mkdir -p "$HOME/ne"; printf 'x' >"$HOME/ne/claude"; chmod 644 "$HOME/ne/claude"
  ps_says "$HOME/ne/claude"; t_eq not_executable "$(aionas_claude_bin)"
  t_rc 1 aionas_claude_bin_check
  t_eq unavailable:not_executable "$(cat "$(U)/selfcheck")"
}

test_symlinks_must_point_at_claude_directly() {
  os_is darwin
  export CLAUDE_PID=4242
  fake_claude "$HOME/x/evil"
  mkdir -p "$HOME/l"; ln -s "$HOME/x/evil" "$HOME/l/claude"
  ps_says "$HOME/l/claude"; t_eq not_claude "$(aionas_claude_bin)" "a link named claude to another program"
  fake_claude "$HOME/.local/share/claude/versions/2.1.330"
  ln -s "$HOME/.local/share/claude/versions/2.1.330" "$HOME/l/claude2"
  mkdir -p "$HOME/m"; ln -s "$HOME/.local/share/claude/versions/2.1.330" "$HOME/m/claude"
  ps_says "$HOME/m/claude"; t_eq "$HOME/m/claude" "$(aionas_claude_bin)" "the native installer's link"
  ps_says "$HOME/.local/share/claude/versions/2.1.330"; t_eq "$HOME/.local/share/claude/versions/2.1.330" "$(aionas_claude_bin)"
  mkdir -p "$HOME/n"; ln -s "$HOME/m/claude" "$HOME/n/claude"
  ps_says "$HOME/n/claude"; t_eq not_claude "$(aionas_claude_bin)" "a link to a link"
}

test_version_failure_and_timeout() {
  os_is darwin
  export CLAUDE_PID=4242
  local b="$HOME/a/claude"
  fake_claude "$b" 'exit 3'; ps_says "$b"
  t_rc 1 aionas_claude_bin_check
  t_eq unavailable:version_failed "$(cat "$(U)/selfcheck")"
  fake_claude "$b" 'echo "not a version"'
  t_rc 1 aionas_claude_bin_check
  t_eq unavailable:version_failed "$(cat "$(U)/selfcheck")"
  fake_claude "$b" 'sleep 5; echo 2.1.330'
  AIONAS_CLAUDE_CHECK_TENTHS=3 t_rc 1 aionas_claude_bin_check
  t_eq unavailable:timeout "$(cat "$(U)/selfcheck")"
}

test_a_failed_check_removes_the_last_good_binary() {
  os_is darwin
  export CLAUDE_PID=4242
  local b="$HOME/a/claude"
  fake_claude "$b"; ps_says "$b"
  t_rc 0 aionas_claude_bin_check
  t_ok test -f "$(U)/binary"
  fake_claude "$b" 'exit 1'
  t_rc 1 aionas_claude_bin_check
  t_ok test ! -e "$(U)/binary"
  t_ok test ! -e "$(U)/claude_version"
}

test_linux_reads_proc_exe() {
  os_is linux
  export CLAUDE_PID=777
  local b="$HOME/.local/share/claude/versions/2.1.330"
  fake_claude "$b"
  export AIONAS_PROC="$T_ROOT/proc.$$"; mkdir -p "$AIONAS_PROC/777"
  ln -sf "$b" "$AIONAS_PROC/777/exe"
  t_eq "$b" "$(aionas_claude_bin)"
  t_rc 0 aionas_claude_bin_check
}

test_windows_uses_fixed_path_powershell_and_converts_the_path() {
  os_is windows
  export CLAUDE_PID=9001
  local f; f=$(mktemp "$T_ROOT/ps1.XXXXXX")
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >"%s.args"\nprintf "C:\\\\Users\\\\me\\\\AppData\\\\Roaming\\\\Claude\\\\claude-code\\\\2.1.334\\\\abc\\\\claude.exe\\r\\n"\n' "$f" >"$f"
  chmod +x "$f"; export AIONAS_POWERSHELL="$f"
  t_eq not_found "$(aionas_claude_bin)" "the converted path does not exist on this test computer"
  t_contains "$(cat "$f.args")" "-NoProfile -NonInteractive -Command (Get-Process -Id 9001).Path"
  t_eq /c/Users/me/AppData/Roaming/Claude/claude-code/2.1.334/abc/claude.exe "$(_aionas_cb_winpath 'C:\Users\me\AppData\Roaming\Claude\claude-code\2.1.334\abc\claude.exe')"
  t_eq /d/x/claude.exe "$(_aionas_cb_winpath 'D:\x\claude.exe')"
  t_eq /already/posix "$(_aionas_cb_winpath /already/posix)"
  grep -q '/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe' "$T_PLUGIN/lib/claude-bin.sh" || t_fail "PowerShell is not taken from its fixed path"
}

test_selfcheck_reader_is_closed() {
  mkdir -p "$(U)"
  printf 'ok\n' >"$(U)/selfcheck"; t_eq ok "$(aionas_claude_selfcheck)"
  printf 'unavailable:timeout\n' >"$(U)/selfcheck"; t_eq unavailable:timeout "$(aionas_claude_selfcheck)"
  printf 'unavailable:/Users/x\n' >"$(U)/selfcheck"; t_eq unavailable:unknown "$(aionas_claude_selfcheck)"
  printf 'yes\n' >"$(U)/selfcheck"; t_eq unavailable:not_checked "$(aionas_claude_selfcheck)"
}

t_main "$@"
