#!/usr/bin/env bash
# Live drive of the finished-worker pane close. Usage: drive-live.sh <body.sh> lifecycle|zsh|bash
# <body.sh> is tests/fm-teardown-close-pane.test.sh minus its test calls: it
# supplies a private tmux server, a throwaway FM_HOME and the real scripts.
# gh is a stub (no network PR). No agent stand-in is used.
. "$1"
set +e
T() { "$REAL_TMUX" -L "$SOCKET" "$@"; }
say() { printf '\n=== %s\n' "$*"; }
windows() { echo "windows: $(T list-windows -t "$SESSION" -F '#{window_name}' | paste -sd' ' -)"; }
state() { PATH="$TMP_ROOT/shim:$PATH" bash -c '. "$1"; fm_backend_agent_state tmux "$2"' _ "$ROOT/bin/fm-backend.sh" "$SESSION:$WNAME"; echo; }
check() { if eval "$2"; then echo "CHECK ok: $1"; else echo "CHECK FAILED: $1"; BAD=1; fi; }
BAD=0

lifecycle() {
  local c; c=$(make_case "live-$$")
  open_shell_window "$c/wt"
  write_ship_meta "$c" harness=claude 'pr=https://github.com/example/repo/pull/7'
  echo 'done: PR opened' > "$c/state/task-x1.status"
  git -C "$c/wt" -c user.email=t@t -c user.name=t commit -q --allow-empty -m 'task work, PR open'
  echo 'not committed yet' > "$c/wt/uncommitted.txt"
  : > "$c/treehouse.log"
  T send-keys -t "$SESSION:$WNAME" 'command claude' Enter
  wait_for_state "$SESSION:$WNAME" alive 400
  sleep 4
  say "real claude running in the worker pane"; T capture-pane -p -t "$SESSION:$WNAME" | grep -v '^ *$' | head -15
  echo "agent state: $(state)"
  say "live agent: --close-pane"; run_teardown "$c" --close-pane; echo "rc=$?"
  say "live agent: real watcher, opt-in on, 5s"; run_watcher "$c" 5; cat "$c/watch.out"; windows
  check "live agent pane kept" window_exists
  say "quit claude"; T send-keys -t "$SESSION:$WNAME" Escape; sleep 2
  [ "$(state)" = dead ] || { T send-keys -t "$SESSION:$WNAME" C-c; sleep 1; T send-keys -t "$SESSION:$WNAME" C-c; }
  wait_for_state "$SESSION:$WNAME" dead 200; sleep 1
  echo "agent state: $(state)"; T capture-pane -p -t "$SESSION:$WNAME" | grep -v '^ *$' | tail -4
  say "exited, PR open: real watcher, opt-in on, nobody runs teardown"
  rm -f "$c/state/.wake-queue"; run_watcher "$c" 8; echo "watcher woke firstmate: $([ $? = 0 ] && echo yes || echo no)"
  echo "watch.out: [$(cat "$c/watch.out")]"; windows; grep pane_closed "$c/state/task-x1.meta"
  check "exited pane closed by the watcher" '! window_exists'
  check "copy retained" '[ -d "$c/wt" ]'
  check "uncommitted file retained" 'grep -q "not committed" "$c/wt/uncommitted.txt"'
  check "copy not returned" '[ ! -s "$c/treehouse.log" ]'
  say "after close: watcher again, 8s"; run_watcher "$c" 8; echo "watch.out: [$(cat "$c/watch.out")]"
  check "no stale alarm after close" '! grep -qi stale "$c/watch.out" "$c/state/.wake-queue" 2>/dev/null'
  say "unlanded: ordinary teardown"; run_teardown "$c"; echo "rc=$?"
  check "unlanded copy not returned" '[ -d "$c/wt" ] && ! grep -q return "$c/treehouse.log"'
  say "landed (branch merged to main): ordinary teardown"
  rm "$c/wt/uncommitted.txt"; git -C "$c/wt" push -q origin HEAD:main; git -C "$c/wt" fetch -q origin
  run_teardown "$c"; echo "rc=$?"; echo "treehouse calls: $(cat "$c/treehouse.log")"
  check "landed teardown returns the copy" 'grep -q "return" "$c/treehouse.log"'
}

# A command far longer than the 20-row capture, whose tail is a lone prompt glyph.
longcmd() {  # <shell argv> <glyph>
  local c long; c=$(make_case "long-$$")
  T new-session -d -s narrow -n "$WNAME" -x 40 -y 50 -c "$c/wt" "$1"; kill_task_window
  SESSION=narrow; T set -t narrow status off
  write_ship_meta "$c" 'pr=https://github.com/example/repo/pull/7'; : > "$c/treehouse.log"
  sleep 1
  long="echo $(printf 'abcdefghi %.0s' $(seq 1 120))"
  long="$long$(printf 'x%.0s' $(seq 1 $(( (40 - (${#long} + 2) % 40) ))))$2"
  T send-keys -t "narrow:$WNAME" -l "$long"; sleep 2
  say "last rows of the pane ($1, unsubmitted)"; T capture-pane -p -t "narrow:$WNAME" | grep -v '^ *$' | tail -4
  say "--close-pane"; run_teardown "$c" --close-pane; echo "rc=$?"
  check "pane with the unsubmitted command kept" window_exists
  T send-keys -t "narrow:$WNAME" C-u; T send-keys -t "narrow:$WNAME" C-c; sleep 1
  T send-keys -t "narrow:$WNAME" -l clear; T send-keys -t "narrow:$WNAME" Enter; sleep 1
  say "same pane, command cleared, idle prompt"; T capture-pane -p -t "narrow:$WNAME" | grep -v '^ *$' | tail -2
  run_teardown "$c" --close-pane; echo "rc=$?"
  check "idle pane closed" '! T list-windows -t narrow 2>/dev/null | grep -q "$WNAME"'
}
optout() {
  local c; c=$(make_case "off-$$"); open_shell_window "$c/wt"; wait_for_state "$SESSION:$WNAME" dead
  write_ship_meta "$c" "pr=https://github.com/example/repo/pull/7"
  say "exited, PR open, no opt-in: real watcher, 8s"
  env -u FM_CLOSE_EXITED_PANES FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$c" FM_STATE_OVERRIDE="$c/state" FM_DATA_OVERRIDE="$c/data" FM_CONFIG_OVERRIDE="$c/config" FM_POLL=1 FM_SIGNAL_GRACE=1 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 PATH="$TMP_ROOT/shim:$c/fakebin:$PATH" gtimeout 8 "$ROOT/bin/fm-watch.sh"; echo "rc=$?"; windows
  check "pane kept without the opt-in" window_exists
}
case "$2" in
  optout) optout ;;
  lifecycle) lifecycle ;;
  zsh) longcmd "env PS1='%% ' zsh -f" '%' ;;
  bash) longcmd "env PS1='\$ ' bash --norc --noprofile" '$' ;;
esac
echo; [ "$BAD" = 0 ] && echo "RESULT: pass" || echo "RESULT: FAIL"
exit "$BAD"
