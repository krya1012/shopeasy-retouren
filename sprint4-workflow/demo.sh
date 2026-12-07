#!/usr/bin/env bash
# Presenter script for the Sprint 4 demo video: cases A to F of DEMO-SCRIPT.md, with captions on screen.
#
#   ./demo.sh up       build the stage: RabbitMQ, Camunda cluster, one tmux window with the services and a process view
#   ./demo.sh run      run the demo; press Enter for every step
#   ./demo.sh down     stop everything
#   ./demo.sh window   open a Terminal window attached to the tmux session
#   ./demo.sh record   one command for the whole video: stage, screen recording, demo, trim and compress
#   ./demo.sh state    the live process view (runs by itself in pane 6)
#
# Needs: tmux (brew install tmux), jq, curl, c8ctl, Docker (Colima or Docker Desktop), Java 21 or newer.
# "record" also needs ffmpeg and the macOS Screen Recording permission for the terminal app.
# The steps, the commands and the data are the same as in DEMO-SCRIPT.md. Run it in the folder sprint4-workflow.
#
# Settings (environment variables):
#   DEMO_AUTO=1         no Enter needed: a caption stays 2 to 6 s, a command is visible for 3 s before it runs
#   DEMO_DWELL=<s>      fixed wait for every caption and command instead (0 for a fast test run)
#   DEMO_NO_ATTACH=1    "up" does not attach to the tmux session (for test runs)
#   DEMO_OFFSET=<s>     seconds between the start of the video and the first step (chapter list)
#   DEMO_CHAPTERS=<f>   file for the YouTube chapter list (default ~/Movies/shopeasy-demo-chapters.txt)

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
S2="$HERE/../sprint2-integration"
SESSION="shopeasy"
PROFILE="local"
REST="http://localhost:8081"
API="http://localhost:8080/v2"
LOGDIR="${TMPDIR:-/tmp}"
LOGDIR="${LOGDIR%/}/shopeasy-demo"
CHAPTERS="${DEMO_CHAPTERS:-$HOME/Movies/shopeasy-demo-chapters.txt}"
RAW="$HOME/Movies/shopeasy-sprint4-raw.mp4"
VIDEO="$HOME/Movies/shopeasy-sprint4-demo.mp4"
ERP_NUMBER="MB-2026-000001" # document number of a real test booking on the ERP page

C_RESET=$'\033[0m'
C_CAP=$'\033[1;97;44m'    # caption: bold white on blue
C_TITLE=$'\033[1;30;103m' # chapter title: bold black on yellow
C_HINT=$'\033[33m'        # hint: yellow
C_CMD=$'\033[1;32m'       # command: bold green
C_ERR=$'\033[1;97;41m'    # error: bold white on red
C_DIM=$'\033[2m'

DONE=" "       # keys of the user tasks this script has completed
TASK_KEY=""    # set by find_task
INC_KEY=""     # set by find_incident
JOB_KEY=""     # set by find_failed_job
T0=0
FIRST_CHAPTER=1
CUR_CHAPTER=""
FRESH=0        # 1: the next caption starts on a cleared screen
RUNNING=0

# ---------------------------------------------------------------------------------------------------------------
# small helpers
# ---------------------------------------------------------------------------------------------------------------

die() {
  printf '\n%s %s %s\n' "$C_ERR" "$*" "$C_RESET" >&2
  [ "$RUNNING" = 1 ] && echo "failed" >> "$LOGDIR/run.status"
  exit 1
}

need() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "Missing tool: $c$([ "$c" = tmux ] && echo ' (brew install tmux)')"
  done
}

auto() { [ -n "${DEMO_AUTO:-}" ]; }

# dwell [text]: seconds to wait in automatic mode
dwell() {
  if [ -n "${DEMO_DWELL:-}" ]; then echo "$DEMO_DWELL"; return; fi
  local d=$((4 + ${#1} / 50))
  [ "$d" -gt 10 ] && d=10
  echo "$d"
}

# wait for the presenter to press Enter; in automatic mode the command stays visible for 3 s
# (DEMO_CMD_WAIT; DEMO_DWELL replaces it in test runs)
pause() {
  if auto; then sleep "${DEMO_CMD_WAIT:-${DEMO_DWELL:-3}}"; printf '\n'; return 0; fi
  IFS= read -r _ || true
  [ -t 0 ] || printf '\n'
}

# hold <seconds>: show something for a while (automatic mode), or wait for Enter
hold() {
  if auto; then sleep "${DEMO_DWELL:-$1}"; return 0; fi
  pause
}

# settle: in automatic mode, leave the output of a command on the screen for a moment
settle() { auto && sleep "${DEMO_SETTLE:-${DEMO_DWELL:-3}}"; return 0; }

banner() { printf '%s  %s  %s\n' "$C_TITLE" "$CUR_CHAPTER" "$C_RESET"; }

# say "<caption>": starts on a cleared screen after a command ran
say() {
  if [ "$FRESH" = 1 ]; then clear; banner; FRESH=0; fi
  printf '\n%s %s %s\n' "$C_CAP" "$1" "$C_RESET"
  # automatic mode: time to read the caption before the next line appears
  if auto; then
    local d=$((2 + ${#1} / 40))
    [ "$d" -gt 6 ] && d=6
    sleep "${DEMO_DWELL:-$d}"
  fi
}
hint()   { printf '%s   Watch: %s%s\n' "$C_HINT" "$1" "$C_RESET"; }
expect() { printf '%s   Expected: %s%s\n' "$C_HINT" "$1" "$C_RESET"; }

# chapter "<title>": clear the screen, show the title, add a line "mm:ss title" to the chapter list
chapter() {
  local s=$(( $(date +%s) - T0 + ${DEMO_OFFSET:-0} ))
  if [ "$FIRST_CHAPTER" = 1 ]; then s=0; FIRST_CHAPTER=0; fi
  printf '%02d:%02d %s\n' $((s / 60)) $((s % 60)) "$1" >> "$CHAPTERS"
  CUR_CHAPTER="$1"
  clear
  banner
  FRESH=0
}

# step '<command>': show the command, wait, run it in this window
step() {
  printf '%s$ %s%s' "$C_CMD" "$1" "$C_RESET"
  pause "$1"
  eval "$1" || die "Command failed: $1"
  settle
  FRESH=1
}

# step_pane <pane> '<command>': show the command here, wait, type it into another tmux pane
step_pane() {
  printf '%s$ %s%s' "$C_CMD" "$2" "$C_RESET"
  pause "$2"
  tmux send-keys -t "$1" "$2" Enter
}

# look_at_state "<caption>": point to the process view in pane 6
look_at_state() {
  say "$1"
  hint "pane 6 (the process view) shows where each return is now."
  pause "$1"
}

# wait_log <name> '<regex>' [seconds] [from-line]: wait until the pane log has a line that matches
wait_log() {
  local f="$LOGDIR/$1.log" re="$2" t="${3:-60}" from="${4:-0}" i=0
  while [ "$i" -lt "$t" ]; do
    if tail -n "+$((from + 1))" "$f" 2>/dev/null | grep -aEq -- "$re"; then return 0; fi
    sleep 1
    i=$((i + 1))
  done
  die "Timeout after ${t}s: '$re' not seen in the log of pane '$1'"
}

log_lines() { wc -l < "$LOGDIR/$1.log" 2>/dev/null | tr -d ' '; }

# find_task "<name prefix>": wait for an open user task of that name that this script has not completed yet.
# c8ctl ignores the --elementId filter, so the tasks are selected by name here. Sets TASK_KEY.
find_task() {
  local prefix="$1" i=0 out
  TASK_KEY=""
  while [ "$i" -lt 90 ]; do
    out=$(c8ctl list ut --json --profile="$PROFILE" 2>/dev/null | jq -r --arg p "$prefix" --arg done "$DONE" '
        [ .[] | select(.State == "CREATED" and (.Name | startswith($p)) and (.Key as $k | ($done | contains(" " + $k + " ")) | not)) ]
        | sort_by(.Created) | last | .Key // empty' 2>/dev/null)
    if [ -n "$out" ]; then TASK_KEY="$out"; return 0; fi
    sleep 1
    i=$((i + 1))
  done
  die "The task '$prefix' did not appear within 90 s"
}

# show_form <taskKey>: what the clerk sees in the form of the task (from the deployed form)
show_form() {
  local out
  out=$(c8ctl get form "$1" --ut --json --profile="$PROFILE" 2>/dev/null | jq -r '
    def opts: if .values then " [" + ([.values[].label] | join(", ")) + "]" else "" end;
    def one: (.label // .key) + opts + (if .readonly then " (read-only)" else "" end);
    (.schema | fromjson) as $f
    | "Form \"\(.formId)\": the clerk fills in",
      ($f.components[] | select(.type != "text")
        | if .type == "dynamiclist" then "  \(.label), one row per item: " + ([.components[] | one] | join(" | "))
          else "  " + one end)' 2>/dev/null)
  [ -n "$out" ] && printf '%s%s%s\n' "$C_DIM" "$out" "$C_RESET"
  return 0
}

# complete_task "<name prefix>" '<variables as JSON>': wait for the task, show its form, run "c8ctl complete ut"
complete_task() {
  find_task "$1"
  show_form "$TASK_KEY"
  step "c8ctl complete ut $TASK_KEY --variables '$2' --profile=$PROFILE"
  DONE="$DONE$TASK_KEY "
}

# pi_of_return <returnId>: key of the newest process instance of a return (from the process variable returnId)
pi_of_return() {
  c8ctl search vars --name returnId --json --profile="$PROFILE" 2>/dev/null \
    | jq -r --arg v "\"$1\"" '[.[] | select(.Value == $v)] | max_by(."Process Instance" | tonumber) | ."Process Instance" // empty' 2>/dev/null
}

# erp_url <returnId>: the prefilled ERP link of the open task "Book stock in ERP" (variable erpUrl)
erp_url() {
  local pi url="" i=0
  while [ -z "$url" ] && [ "$i" -lt 30 ]; do
    pi=$(pi_of_return "$1")
    if [ -n "$pi" ]; then
      url=$(c8ctl search vars --name erpUrl --fullValue --json --profile="$PROFILE" 2>/dev/null \
        | jq -r --arg pi "$pi" '[.[] | select(."Process Instance" == $pi) | .Value | fromjson] | last // empty' 2>/dev/null)
    fi
    [ -n "$url" ] || { sleep 1; i=$((i + 1)); }
  done
  [ -n "$url" ] || die "The variable erpUrl of $1 was not found"
  echo "$url"
}

# find_incident <processInstanceKey>: wait for an incident of that process instance. Sets INC_KEY.
find_incident() {
  local pi="$1" i=0
  INC_KEY=""
  while [ "$i" -lt 90 ]; do
    INC_KEY=$(c8ctl list inc --json --profile="$PROFILE" 2>/dev/null \
      | jq -r --arg pi "$pi" '[.[] | select(."Process Instance" == $pi)] | first | .Key // empty' 2>/dev/null)
    [ -n "$INC_KEY" ] && return 0
    sleep 1
    i=$((i + 1))
  done
  die "No incident appeared within 90 s"
}

# find_failed_job <processInstanceKey>: the job of that instance that has no retries left. Sets JOB_KEY.
find_failed_job() {
  local pi="$1" i=0
  JOB_KEY=""
  while [ "$i" -lt 30 ]; do
    JOB_KEY=$(c8ctl list jobs --json --profile="$PROFILE" 2>/dev/null \
      | jq -r --arg pi "$pi" '[.[] | select(."Process Instance" == $pi and .Retries == 0)] | first | .Key // empty' 2>/dev/null)
    [ -n "$JOB_KEY" ] && return 0
    sleep 1
    i=$((i + 1))
  done
  die "No job without retries found for process instance $pi"
}

# ---------------------------------------------------------------------------------------------------------------
# state: the live process view (pane 6)
# ---------------------------------------------------------------------------------------------------------------

render_state() {
  local H='Content-Type: application/json' P A E V rows cols
  rows=${ROWS:-20}
  cols=${COLS:-80}
  P=$(curl -s -m 3 -X POST "$API/process-instances/search" -H "$H" \
    -d '{"filter":{"processDefinitionId":"shopeasy-returns"},"sort":[{"field":"startDate","order":"ASC"}],"page":{"limit":100}}')
  if ! printf '%s' "$P" | jq -e '.items' >/dev/null 2>&1; then
    printf 'Camunda is not reachable at %s\033[K\n' "$API"
    return 0
  fi
  A=$(curl -s -m 3 -X POST "$API/element-instances/search" -H "$H" -d '{"filter":{"state":"ACTIVE"},"page":{"limit":300}}')
  E=$(curl -s -m 3 -X POST "$API/element-instances/search" -H "$H" -d '{"filter":{"type":"END_EVENT"},"page":{"limit":300}}')
  V=$(curl -s -m 3 -X POST "$API/variables/search" -H "$H" -d '{"filter":{"name":"returnId"},"page":{"limit":300}}')
  A=${A:-'{"items":[]}'}; E=${E:-'{"items":[]}'}; V=${V:-'{"items":[]}'}
  jq -rn --argjson p "$P" --argjson a "$A" --argjson e "$E" --argjson v "$V" --argjson rows "$rows" --argjson cols "$cols" '
    def pad($n): if $n > length then . + (" " * ($n - length)) else . end;
    "\u001b[1mRETURN          STATE      WHERE THE RETURN IS NOW\u001b[0m\u001b[K",
    ( ($v.items | map({key: .processInstanceKey, value: (.value | fromjson)}) | from_entries) as $rid
    | ($a.items | map(select((.type | test("GATEWAY") | not) or (.type == "EVENT_BASED_GATEWAY")))
        | group_by(.processInstanceKey) | map({key: .[0].processInstanceKey, value: .}) | from_entries) as $act
    | ($e.items | map({key: .processInstanceKey, value: .elementName}) | from_entries) as $end
    | ($p.items | .[-([$rows - 3, 1] | max):])[]
    | . as $i
    | ($act[$i.processInstanceKey] // []) as $els
    | (($i.hasIncident) or ($els | any(.hasIncident))) as $inc
    | (if $inc then "INCIDENT" elif $i.state == "COMPLETED" then "COMPLETED" elif $i.state == "ACTIVE" then "ACTIVE" else "CANCELED" end) as $st
    | (if $i.state == "COMPLETED" then ($end[$i.processInstanceKey] // "")
       else ($els | map(if .type == "EVENT_BASED_GATEWAY" then "Waiting for the parcel (or the 21-day timer)"
                        else (.elementName | split("\n")[0]) end) | unique | join(" + ")) end) as $where
    | (if $st == "INCIDENT" then "\u001b[1;31m" elif $st == "COMPLETED" then "\u001b[32m" elif $st == "ACTIVE" then "\u001b[33m" else "\u001b[2m" end) as $c
    | ($rid[$i.processInstanceKey] // "(starting)") as $r
    | "\($c)\($r | pad(16))\($st | pad(11))\($where | .[0:([$cols - 28, 10] | max)])\u001b[0m\u001b[K")' 2>/dev/null
}

cmd_state() {
  printf '\033[?25l'
  trap 'printf "\033[?25h"' EXIT
  clear
  while :; do
    # the size of the pane (tput would not see it inside $(...))
    read -r ROWS COLS < <(stty size 2>/dev/null || echo "20 80")
    printf '\033[H%s\033[J' "$(render_state)"
    sleep 2
  done
}

# ---------------------------------------------------------------------------------------------------------------
# up: build the stage
# ---------------------------------------------------------------------------------------------------------------

start_server() { # <pane> <name> '<command>' '<wait for this log line>'
  tmux pipe-pane -t "$1" -o "cat >> '$LOGDIR/$2.log'"
  tmux send-keys -t "$1" "$3" Enter
  printf 'Starting %s ...\n' "$2"
  wait_log "$2" "$4" 300
}

cmd_up() {
  need tmux jq curl c8ctl docker
  docker info >/dev/null 2>&1 || die "Docker is not running (Colima: colima start)"
  mkdir -p "$LOGDIR"
  local n
  for n in rest grpc consumer workers; do : > "$LOGDIR/$n.log"; done
  rm -f "$LOGDIR/run.status"
  tmux kill-session -t "$SESSION" 2>/dev/null

  echo "RabbitMQ ..."
  (cd "$S2" && docker compose up -d --wait) || die "RabbitMQ did not start"

  if c8ctl get topology --profile="$PROFILE" >/dev/null 2>&1; then
    echo "Camunda cluster: running"
  else
    echo "Camunda cluster: starting ..."
    c8ctl cluster start || die "The Camunda cluster did not start"
  fi

  # layout: presenter and process view on the left; workers, gRPC, consumer and REST mock stacked on the right
  local p_pres p_state p_work p_grpc p_cons p_rest
  tmux new-session -d -s "$SESSION" -x "${DEMO_COLS:-230}" -y "${DEMO_ROWS:-56}" -c "$HERE"
  tmux set-option -w -t "$SESSION" window-size latest
  tmux set-option -t "$SESSION" status off
  tmux set-option -t "$SESSION" mouse on
  tmux set-option -w -t "$SESSION" pane-border-status top
  tmux set-option -w -t "$SESSION" pane-border-format ' #{pane_title} '
  tmux set-option -w -t "$SESSION" pane-border-style fg=colour244
  tmux set-option -w -t "$SESSION" pane-active-border-style fg=colour244
  p_pres=$(tmux display-message -p -t "$SESSION" '#{pane_id}')
  p_work=$(tmux split-window -h -l 45% -t "$p_pres" -c "$HERE" -P -F '#{pane_id}')
  p_state=$(tmux split-window -v -l 36% -t "$p_pres" -c "$HERE" -P -F '#{pane_id}')
  p_grpc=$(tmux split-window -v -l 50% -t "$p_work" -c "$S2" -P -F '#{pane_id}')
  p_cons=$(tmux split-window -v -l 66% -t "$p_grpc" -c "$S2" -P -F '#{pane_id}')
  p_rest=$(tmux split-window -v -l 50% -t "$p_cons" -c "$S2" -P -F '#{pane_id}')
  tmux select-pane -t "$p_pres" -T "1  Presenter"
  tmux select-pane -t "$p_state" -T "6  Camunda process view: where is each return now (what Operate shows)"
  tmux select-pane -t "$p_work" -T "5  Camunda workers (Sprint 4)"
  tmux select-pane -t "$p_grpc" -T "3  gRPC condition service :9090 (Sprint 2)"
  tmux select-pane -t "$p_cons" -T "4  Java consumer: customer info from RabbitMQ (Sprint 2)"
  tmux select-pane -t "$p_rest" -T "2  REST mock :8081 (Sprint 2)"
  printf 'P_PRES=%s\nP_STATE=%s\nP_WORK=%s\nP_GRPC=%s\nP_CONS=%s\nP_REST=%s\n' \
    "$p_pres" "$p_state" "$p_work" "$p_grpc" "$p_cons" "$p_rest" > "$LOGDIR/panes.env"

  # short prompt in every pane, so the video shows no user or host name
  local p
  for p in "$p_pres" "$p_state" "$p_work" "$p_grpc" "$p_cons" "$p_rest"; do
    tmux send-keys -t "$p" "export PS1='\$ '; clear" Enter
  done
  sleep 1

  # one build after the other: Gradle locks the build folder of sprint2-integration
  tmux pipe-pane -t "$p_work" -o "cat >> '$LOGDIR/workers.log'"
  start_server "$p_rest" rest "./gradlew :rest-mock:bootRun --args='--server.port=8081' --console=plain" 'Started RestMockApplication'
  start_server "$p_grpc" grpc "./gradlew :grpc-service:run --console=plain" 'is running on port 9090'
  start_server "$p_cons" consumer "./gradlew :messaging-consumer:bootRun --console=plain" 'Started ConsumerApplication'
  tmux send-keys -t "$p_state" "./demo.sh state" Enter

  tmux send-keys -t "$p_pres" "./demo.sh run"
  echo "Stage is ready. Session: tmux attach -t $SESSION"
  [ -n "${DEMO_NO_ATTACH:-}" ] && return 0
  if [ -n "${TMUX:-}" ]; then tmux switch-client -t "$SESSION"; else tmux attach -t "$SESSION"; fi
}

# ---------------------------------------------------------------------------------------------------------------
# down
# ---------------------------------------------------------------------------------------------------------------

cmd_down() {
  if [ -f "$LOGDIR/panes.env" ] && tmux has-session -t "$SESSION" 2>/dev/null; then
    # shellcheck disable=SC1090,SC1091
    . "$LOGDIR/panes.env"
    local p
    for p in "$P_WORK" "$P_GRPC" "$P_CONS" "$P_REST"; do tmux send-keys -t "$p" C-c; done
    sleep 5
  fi
  tmux kill-session -t "$SESSION" 2>/dev/null
  # a server that did not stop would keep the old data of the REST mock
  local port pid
  for port in 8081 9090; do
    pid=$(lsof -ti "tcp:$port" -sTCP:LISTEN 2>/dev/null)
    [ -n "$pid" ] && { echo "Port $port still in use: stopping process $pid"; kill $pid 2>/dev/null; }
  done
  (cd "$S2" && docker compose down)
  echo "Stopped. The Camunda cluster keeps running (c8ctl cluster stop --purge to stop it and empty Operate)."
}

# ---------------------------------------------------------------------------------------------------------------
# window: a Terminal window attached to the tmux session, fixed size, opaque, neutral title
# ---------------------------------------------------------------------------------------------------------------

# window_open: a Terminal window with fixed size, opaque, neutral title; writes window.bounds and window.size
window_open() {
  local b w h
  b=$(osascript -e 'tell application "Finder" to get bounds of window of desktop')
  w=$(echo "$b" | awk -F', ' '{print $3}')
  h=$((  $(echo "$b" | awk -F', ' '{print $4}') - 80 )) # keep the Dock free
  mkdir -p "$LOGDIR"
  osascript >/dev/null 2>&1 <<EOT
tell application "Terminal"
  close (every window whose name contains "tmux attach")
end tell
EOT
  osascript > "$LOGDIR/window.info" <<EOT
tell application "Terminal"
  activate
  do script "clear; printf 'Preparing the demo ...'"
  set w to front window
  set wid to id of w
  set bounds of w to {0, 25, $w, $h}
  set background color of current settings of w to {0, 0, 0, 65535}
  set normal text color of current settings of w to {60000, 60000, 60000, 65535}
  set font size of current settings of w to 14
  set custom title of selected tab of w to "ShopEasy Sprint 4: workflow demo"
  set b to bounds of w
  return (wid as string) & " " & ((item 1 of b) as string) & ", " & ((item 2 of b) as string) & ", " & ((item 3 of b) as string) & ", " & ((item 4 of b) as string) & " " & ((number of columns of selected tab of w) as string) & " " & ((number of rows of selected tab of w) as string)
end tell
EOT
  # "x, y, x2, y2 cols rows"
  awk '{print $1}' "$LOGDIR/window.info" > "$LOGDIR/window.id"
  sed -e 's/ [0-9]* [0-9]*$//' -e 's/^[0-9]* //' "$LOGDIR/window.info" > "$LOGDIR/window.bounds"
  awk '{print $(NF-1), $NF}' "$LOGDIR/window.info" > "$LOGDIR/window.size"
}

# window_attach: attach the tmux session in that window (and adapt tmux to the size of the window)
window_attach() {
  osascript >/dev/null <<EOT
tell application "Terminal"
  set w to window id $(cat "$LOGDIR/window.id")
  do script "clear; tmux attach -t $SESSION" in selected tab of w
  set index of w to 1
  activate
end tell
EOT
  sleep 2
  tmux set-option -w -t "$SESSION" window-size latest 2>/dev/null
  tmux resize-window -A -t "$SESSION" 2>/dev/null
}

cmd_window() {
  window_open
  window_attach
}

# ---------------------------------------------------------------------------------------------------------------
# run: the demo
# ---------------------------------------------------------------------------------------------------------------

preflight() {
  [ -f "$LOGDIR/panes.env" ] || die "The stage is not built. Run ./demo.sh up first."
  # shellcheck disable=SC1090,SC1091
  . "$LOGDIR/panes.env"
  tmux has-session -t "$SESSION" 2>/dev/null || die "The tmux session '$SESSION' is gone. Run ./demo.sh up again."
  c8ctl get topology --profile="$PROFILE" >/dev/null 2>&1 || die "The Camunda cluster is not reachable (c8ctl cluster start)."
  grep -aq 'Started RestMockApplication' "$LOGDIR/rest.log" || die "The REST mock is not running (./demo.sh up)."
  lsof -ti tcp:9090 -sTCP:LISTEN >/dev/null 2>&1 || die "The gRPC service is not running (./demo.sh up)."
  grep -aq 'Started ConsumerApplication' "$LOGDIR/consumer.log" || die "The consumer is not running (./demo.sh up)."
  curl -s "$REST/api/v1/returns/RET-2026-00457" | grep -q '"status":"NEW"' \
    || die "The REST mock is not fresh (RET-2026-00457 is not NEW). Run ./demo.sh down, then ./demo.sh up."
  [ "$(curl -s -o /dev/null -w '%{http_code}' "$REST/api/v1/returns/RET-2026-00463")" = 404 ] \
    || die "The REST mock is not fresh (RET-2026-00463 exists). Run ./demo.sh down, then ./demo.sh up."
  ! grep -aq 'Started WorkflowApplication' "$LOGDIR/workers.log" || die "The workers ran before. Run ./demo.sh down, then ./demo.sh up."
  local active
  active=$(c8ctl list pi --json --profile="$PROFILE" 2>/dev/null | jq '[.[] | select(.State == "ACTIVE")] | length' 2>/dev/null)
  [ "${active:-0}" = 0 ] || die "$active process instances are still active in Camunda. Reset: c8ctl cluster stop --purge, then c8ctl cluster start."
}

slide_intro() {
  chapter "Intro: ShopEasy returns workflow"
  say "Sprint 4: the returns process of Sprint 1 as an executable Camunda 8 workflow"
  cat <<'EOF'

  start: marketplace (REST poller) | web shop message | e-mail message
                              |
              Camunda 8 engine: BPMN process + DMN rules
                |                           |
          jobs: Java workers          human tasks with forms
          (pane 5), they call:        (clerk, warehouse)
           |         |         |
       REST mock    gRPC     RabbitMQ -> consumer
       (pane 2)   (pane 3)     (pane 4)

  Pane 6 shows where each return is in the process (the view of Operate).
  Pane 1 (this one): what happens and the commands. No voice: read the captions.
EOF
  hold 12
}

slide_end() {
  chapter "End: result"
  say "Result of the demo: final status of the returns in the REST mock"
  printf '\n'
  local row id label st
  for row in "A|RET-2026-00457|marketplace return, accepted" "B|RET-2026-00463|web shop, period over, rejected" \
             "C|RET-2026-00464|e-mail, two manual reviews, accepted" "D|RET-2026-00465|gRPC service down: incident, retry" \
             "E1|RET-2026-00466|shipping API down: manual label (now waits for its parcel)" \
             "E2|RET-2026-00467|payment provider down: manual refund" "F|RET-2026-00458|rejected after the inspection"; do
    IFS='|' read -r label id desc <<< "$row"
    st=$(curl -s "$REST/api/v1/returns/$id" | jq -r '.status // "?"' 2>/dev/null)
    printf '  %-3s %-16s %-8s %s\n' "$label" "$id" "$st" "$desc"
  done
  printf '\n  Errors handled: gRPC down (incident, retry), shipping API down (manual label), payment down (manual refund).\n'
  hold 10
}

case_setup() {
  chapter "Setup: deploy the model, start the workers"
  say "Deploy the process, the two rule tables (DMN) and the eight forms to the local Camunda cluster."
  expect "shopeasy-returns (Process), two Decisions, eight Forms."
  step "c8ctl deploy process/returns-process.bpmn process/registration-check.dmn process/acceptance-decision.dmn process/forms/*.form --profile=$PROFILE"

  say "Start the workers. They poll the REST mock and start the marketplace returns by themselves."
  hint "pane 5: six job workers start; then RET-2026-00457 and RET-2026-00458 go NEW -> APPROVED -> LABEL_SENT."
  step_pane "$P_WORK" './gradlew bootRun --console=plain'
  wait_log workers 'Started WorkflowApplication' 240
  wait_log workers 'Event sent: RET-2026-00457 APPROVED -> LABEL_SENT' 90
  wait_log workers 'Event sent: RET-2026-00458 APPROVED -> LABEL_SENT' 90
  FRESH=1
  look_at_state "Two process instances run now. Both wait for their parcel (event-based gateway with a 21-day timer)."
}

case_a() {
  chapter "A: marketplace return (REST), accepted"
  say "Case A: Zalando return RET-2026-00457 from the REST mock. The registration rule said OK, the label was created."
  expect "goods received, inspection AS_NEW, rule ACCEPT, stock booked, refund, return CLOSED."
  say "The warehouse scans the parcel: the message 'parcel arrived'."
  hint "pane 5: LABEL_SENT -> RECEIVED."
  step "c8ctl publish msg parcel-arrived --correlationKey RET-2026-00457 --profile=$PROFILE"
  wait_log workers 'RET-2026-00457 LABEL_SENT -> RECEIVED'

  say "The open human tasks: the warehouse task 'Inspect and record condition'."
  find_task "Inspect and record condition"
  step "c8ctl list ut --profile=$PROFILE"

  say "The warehouse records the condition AS_NEW. The gRPC service and the rule acceptance-decision say ACCEPT."
  hint "pane 3: Check ... ACCEPT. pane 5: RECEIVED -> INSPECTED. Refund and stock booking start in parallel."
  complete_task "Inspect and record condition" '{"inspections":[{"sku":"SH-BLZ-042-M","quantity":1,"condition":"AS_NEW","tagsPresent":true,"originalPackaging":true,"inspectorNote":""}]}'
  wait_log grpc 'Check RET-2026-00457 / SH-BLZ-042-M: ACCEPT'
  wait_log workers 'RET-2026-00457 RECEIVED -> INSPECTED'

  say "The stock booking is a human task (RPA in Sprint 5): the clerk books in the ERP system."
  find_task "Book stock in ERP"
  step "c8ctl list ut --profile=$PROFILE"
  local url
  url=$(erp_url RET-2026-00457)
  say "The task form links to the ERP booking page. The process builds the link with the data of the return:"
  printf '%s%s%s\n' "$C_DIM" "$url" "$C_RESET"
  say "The ERP page (simulated by the lecturer's page) is not shown in this video: the clerk opens the link, books the stock and copies the document number."
  pause "ERP"
  say "The clerk enters the document number in the task: $ERP_NUMBER (sample value from a test booking)."
  hint "pane 5: ACCEPTED, REFUNDED, CLOSED. pane 4: the customer is informed."
  complete_task "Book stock in ERP" "{\"erpDocumentNumber\":\"$ERP_NUMBER\"}"
  wait_log workers 'RET-2026-00457 REFUNDED -> CLOSED'
  wait_log consumer 'return RET-2026-00457 is now REFUNDED'

  say "The return in the store (REST mock) is closed."
  step "curl -s $REST/api/v1/returns/RET-2026-00457 | grep -o '\"status\":\"[A-Z_]*\"'"
  look_at_state "Case A is completed: Return completed."
}

case_b() {
  chapter "B: web shop return after the period, rejected"
  say "Case B: order ORD-2026-119002 was delivered 40 days ago. The return period is 14 days."
  expect "the rule registration-check says NOT_ELIGIBLE, the customer is informed, return REJECTED and CLOSED."
  hint "pane 5: NEW -> REJECTED -> CLOSED. pane 4: the customer is informed."
  step "c8ctl publish msg webshop-return-registered --variables '{\"orderId\":\"ORD-2026-119002\",\"customerEmail\":\"k.hoffmann@example.com\",\"items\":[{\"sku\":\"SH-JKT-088-L\",\"quantity\":1}],\"reason\":\"CHANGED_MIND\"}' --profile=$PROFILE"
  wait_log workers 'RET-2026-00463 REJECTED -> CLOSED'
  wait_log consumer 'return RET-2026-00463 is now REJECTED'
  look_at_state "Case B ended at 'Return rejected'."
}

case_c() {
  chapter "C: e-mail return, unclear data, two manual reviews"
  say "Case C: an e-mail arrives (simulated: the start message carries the mail text)."
  expect "a clerk captures the data, a manual registration review, goods, a borderline case with a second review, accepted."
  step "c8ctl publish msg email-return-received --variables '{\"emailFrom\":\"l.neumann@example.com\",\"emailSubject\":\"Retoure Bestellung ORD-2026-119003\",\"emailBody\":\"Hallo, ich moechte beide Artikel zuruecksenden. Gruss L. Neumann\"}' --profile=$PROFILE"
  find_task "Capture return from e-mail"

  say "The clerk reads the mail and types in order, e-mail and items (the step the AI agent takes over in Sprint 5). The mail names no reason: the field stays empty."
  hint "pane 5: NEW -> IN_REVIEW (the rule registration-check says UNCLEAR)."
  complete_task "Capture return from e-mail" '{"orderId":"ORD-2026-119003","customerEmail":"l.neumann@example.com","items":[{"sku":"SH-SNK-120-42","quantity":1},{"sku":"SH-PNT-031-32","quantity":1}]}'
  wait_log workers 'RET-2026-00464 NEW -> IN_REVIEW'

  say "First manual review: the clerk phones the customer and lets the return continue."
  hint "pane 5: IN_REVIEW -> APPROVED -> LABEL_SENT."
  complete_task "Review registration" '{"rejectRegistration":false,"reviewNote":"Customer confirmed by phone"}'
  wait_log workers 'RET-2026-00464 APPROVED -> LABEL_SENT'

  say "The parcel arrives."
  step "c8ctl publish msg parcel-arrived --correlationKey RET-2026-00464 --profile=$PROFILE"
  wait_log workers 'RET-2026-00464 LABEL_SENT -> RECEIVED'

  say "The warehouse finds minor wear at one item."
  hint "pane 3: ACCEPT and MANUAL_REVIEW. pane 5: INSPECTED -> MANUAL_REVIEW."
  complete_task "Inspect and record condition" '{"inspections":[{"sku":"SH-SNK-120-42","quantity":1,"condition":"AS_NEW","tagsPresent":true,"originalPackaging":true,"inspectorNote":""},{"sku":"SH-PNT-031-32","quantity":1,"condition":"MINOR_WEAR","tagsPresent":true,"originalPackaging":true,"inspectorNote":"Slight wear at the hem"}]}'
  wait_log grpc 'RET-2026-00464 / SH-PNT-031-32: MANUAL_REVIEW'
  wait_log workers 'RET-2026-00464 INSPECTED -> MANUAL_REVIEW'

  say "Second manual review: the clerk accepts the borderline case and documents the reason."
  hint "the task 'Book stock in ERP' appears; the events ACCEPTED, REFUNDED, CLOSED follow after it."
  complete_task "Review borderline case" '{"accepted":true,"justification":"Wear is minimal, accept"}'

  say "Book the stock (as in case A) and finish."
  complete_task "Book stock in ERP" '{"erpDocumentNumber":"MB-2026-000002"}'
  wait_log workers 'RET-2026-00464 REFUNDED -> CLOSED'
}

case_d() {
  chapter "D: gRPC service not reachable, incident, retry"
  say "Case D: a normal web shop return. Before the inspection the gRPC condition service goes down."
  expect "the job 'Check condition (gRPC)' fails, an incident appears; after the restart a retry continues the case."
  step "c8ctl publish msg webshop-return-registered --variables '{\"orderId\":\"ORD-2026-119001\",\"customerEmail\":\"j.mueller@example.com\",\"items\":[{\"sku\":\"SH-BLZ-042-M\",\"quantity\":1}],\"reason\":\"SIZE_TOO_SMALL\"}' --profile=$PROFILE"
  wait_log workers 'RET-2026-00465 APPROVED -> LABEL_SENT'
  step "c8ctl publish msg parcel-arrived --correlationKey RET-2026-00465 --profile=$PROFILE"
  wait_log workers 'RET-2026-00465 LABEL_SENT -> RECEIVED'

  say "Stop the gRPC service (Ctrl+C in pane 3)."
  printf '%s$ Ctrl+C in pane 3%s' "$C_CMD" "$C_RESET"
  pause "Ctrl+C in pane 3"
  tmux send-keys -t "$P_GRPC" C-c
  local i=0
  while lsof -ti tcp:9090 -sTCP:LISTEN >/dev/null 2>&1 && [ "$i" -lt 30 ]; do sleep 1; i=$((i + 1)); done
  FRESH=1

  say "The warehouse records the condition. The check of the gRPC service fails."
  hint "pane 5: 'Service unavailable, attempt 2 of 3', 'attempt 3 of 3', then the engine repeats the job twice (every 5 s)."
  complete_task "Inspect and record condition" '{"inspections":[{"sku":"SH-BLZ-042-M","quantity":1,"condition":"AS_NEW","tagsPresent":true,"originalPackaging":true,"inspectorNote":""}]}'
  wait_log workers 'Service unavailable, attempt 3 of 3' 90

  local pi
  pi=$(pi_of_return RET-2026-00465)
  say "After about 15 seconds the job has no retries left: an incident is raised."
  find_incident "$pi"
  step "c8ctl list inc --profile=$PROFILE"
  look_at_state "The process view shows the incident at 'Check condition (gRPC)' (red)."

  say "Start the gRPC service again (pane 3)."
  local mark
  mark=$(log_lines grpc)
  step_pane "$P_GRPC" './gradlew :grpc-service:run --console=plain'
  wait_log grpc 'is running on port 9090' 240 "$mark"
  FRESH=1

  say "Give the job new retries and resolve the incident (in Operate: the button Retry)."
  hint "pane 5: RECEIVED -> INSPECTED. The case continues."
  find_failed_job "$pi"
  step "c8ctl update job $JOB_KEY --retries 3 --profile=$PROFILE && c8ctl resolve inc $INC_KEY --profile=$PROFILE"
  wait_log workers 'RET-2026-00465 RECEIVED -> INSPECTED' 90

  say "Finish the case: book the stock."
  complete_task "Book stock in ERP" '{"erpDocumentNumber":"MB-2026-000003"}'
  wait_log workers 'RET-2026-00465 REFUNDED -> CLOSED'
}

case_e() {
  chapter "E1: shipping API not reachable, manual label"
  say "Case E1: the label is simulated. The customer address label-down@example.com switches the shipping API off."
  expect "three attempts fail, the error LABEL_SERVICE_UNAVAILABLE ends in the boundary event: a clerk creates the label."
  step "c8ctl publish msg webshop-return-registered --variables '{\"orderId\":\"ORD-2026-119001\",\"customerEmail\":\"label-down@example.com\",\"items\":[{\"sku\":\"SH-BLZ-042-M\",\"quantity\":1}],\"reason\":\"SIZE_TOO_SMALL\"}' --profile=$PROFILE"
  find_task "Create label manually"
  say "A clerk takes over and enters the label URL."
  hint "pane 5: NEW -> APPROVED -> LABEL_SENT. The case continues as normal."
  complete_task "Create label manually" '{"labelUrl":"https://labels.example.com/manual-RET-2026-00466.pdf"}'
  wait_log workers 'RET-2026-00466 APPROVED -> LABEL_SENT'

  chapter "E2: payment provider does not answer, manual refund"
  say "Case E2: the address psp-timeout@example.com makes the payment provider time out."
  expect "the refund fails after three attempts, a clerk resolves it; the stock booking runs in parallel; the join waits for both."
  step "c8ctl publish msg webshop-return-registered --variables '{\"orderId\":\"ORD-2026-119001\",\"customerEmail\":\"psp-timeout@example.com\",\"items\":[{\"sku\":\"SH-BLZ-042-M\",\"quantity\":1}],\"reason\":\"DEFECTIVE\"}' --profile=$PROFILE"
  wait_log workers 'RET-2026-00467 APPROVED -> LABEL_SENT'
  step "c8ctl publish msg parcel-arrived --correlationKey RET-2026-00467 --profile=$PROFILE"
  wait_log workers 'RET-2026-00467 LABEL_SENT -> RECEIVED'

  say "The warehouse records AS_NEW. The rule says ACCEPT: stock booking and refund start in parallel."
  hint "after about 10 s (three attempts of the refund) 'Resolve refund manually' appears next to 'Book stock in ERP'."
  complete_task "Inspect and record condition" '{"inspections":[{"sku":"SH-BLZ-042-M","quantity":1,"condition":"AS_NEW","tagsPresent":true,"originalPackaging":true,"inspectorNote":""}]}'
  find_task "Resolve refund manually"
  FRESH=1
  look_at_state "Two steps run in parallel: 'Book stock in ERP' and 'Resolve refund manually' (the refund error ran into the boundary event)."

  say "The clerk clarifies with the payment provider and enters the reference."
  complete_task "Resolve refund manually" '{"refundReference":"MANUAL-7"}'
  say "Book the stock. The parallel join waits for both branches."
  hint "pane 5: INSPECTED -> ACCEPTED -> REFUNDED -> CLOSED."
  complete_task "Book stock in ERP" '{"erpDocumentNumber":"MB-2026-000004"}'
  wait_log workers 'RET-2026-00467 REFUNDED -> CLOSED'
}

case_f() {
  chapter "F: marketplace return rejected after the inspection"
  say "Case F: RET-2026-00458 (Zalando, dress and belt) is still waiting for its parcel from the start of the demo."
  expect "the dress is damaged: rule REJECT; the warehouse decides what to do with the goods; no refund, no stock booking."
  step "c8ctl publish msg parcel-arrived --correlationKey RET-2026-00458 --profile=$PROFILE"
  wait_log workers 'RET-2026-00458 LABEL_SENT -> RECEIVED'

  say "The dress is damaged."
  hint "pane 3: REJECT for the dress."
  complete_task "Inspect and record condition" '{"inspections":[{"sku":"SH-DRS-017-S","quantity":1,"condition":"DAMAGED","tagsPresent":true,"originalPackaging":true,"inspectorNote":"Tear at the seam"},{"sku":"SH-BLT-003-U","quantity":1,"condition":"AS_NEW","tagsPresent":true,"originalPackaging":true,"inspectorNote":""}]}'
  wait_log grpc 'RET-2026-00458 / SH-DRS-017-S: REJECT'

  say "The warehouse decides what happens with the goods."
  hint "pane 5: INSPECTED -> REJECTED -> CLOSED. No refund, no stock booking."
  complete_task "Decide further use" '{"disposition":"DONATE"}'
  wait_log workers 'RET-2026-00458 REJECTED -> CLOSED'
}

cmd_run() {
  need tmux jq curl c8ctl
  mkdir -p "$(dirname "$CHAPTERS")" "$LOGDIR"
  preflight
  clear
  say "Demo of Sprint 4: workflow with Camunda 8."
  auto || printf '%sStart the screen recording, then press Enter.%s' "$C_HINT" "$C_RESET"
  auto && sleep 2
  auto || pause
  T0=$(date +%s)
  RUNNING=1
  echo "start $T0" > "$LOGDIR/run.status"
  : > "$CHAPTERS"
  slide_intro
  case_setup
  case_a
  case_b
  case_c
  case_d
  case_e
  case_f
  slide_end
  say "End of the demo."
  echo "end $(date +%s)" >> "$LOGDIR/run.status"
  RUNNING=0
  printf '\nChapter list for YouTube (%s):\n' "$CHAPTERS"
  cat "$CHAPTERS"
}

# ---------------------------------------------------------------------------------------------------------------
# record: stage, screen recording, demo, trim and compress
# ---------------------------------------------------------------------------------------------------------------

cmd_record() {
  need tmux jq curl c8ctl ffmpeg ffprobe osascript
  mkdir -p "$HOME/Movies" "$LOGDIR"
  echo "Opening the window ..."
  window_open
  echo "Building the stage ..."
  cmd_down > /dev/null 2>&1
  local cols rows
  read -r cols rows < "$LOGDIR/window.size"
  DEMO_COLS="$cols" DEMO_ROWS="$rows" DEMO_NO_ATTACH=1 cmd_up || die "The stage did not start"
  preflight
  window_attach
  sleep 4
  rm -f "$RAW" "$LOGDIR/run.status"

  # ffmpeg records the screen and finishes the file when it gets SIGINT (screencapture would lose it)
  local t_rec rp dev
  dev=$(ffmpeg -hide_banner -f avfoundation -list_devices true -i "" 2>&1 | sed -n 's/.*\[\([0-9]*\)\] Capture screen 0.*/\1/p' | head -1)
  [ -n "$dev" ] || die "No screen capture device found (Screen Recording permission for the terminal app?)"
  t_rec=$(date +%s)
  ffmpeg -hide_banner -loglevel error -f avfoundation -framerate 30 -capture_cursor 0 -pixel_format uyvy422 -i "$dev:none" \
    -c:v libx264 -preset ultrafast -crf 20 -pix_fmt yuv420p "$RAW" < /dev/null 2> "$LOGDIR/ffmpeg-capture.log" &
  rp=$!
  sleep 3
  tmux send-keys -t "$P_PRES" C-u
  tmux send-keys -t "$P_PRES" "DEMO_AUTO=1 DEMO_OFFSET=2${DEMO_DWELL:+ DEMO_DWELL=$DEMO_DWELL} ./demo.sh run" Enter
  echo "Recording. Hands off keyboard and mouse."

  local i=0 st=""
  while [ "$i" -lt 1500 ]; do
    st=$(cat "$LOGDIR/run.status" 2>/dev/null)
    case "$st" in *failed*|*end*) break ;; esac
    sleep 2
    i=$((i + 2))
  done
  sleep 4
  kill -INT "$rp" 2>/dev/null
  wait "$rp" 2>/dev/null
  case "$st" in *failed*) die "The demo failed. See the presenter pane: tmux attach -t $SESSION" ;; esac
  case "$st" in *end*) ;; *) die "The demo did not finish within 25 minutes" ;; esac
  [ -s "$RAW" ] || die "The recording was not saved: $RAW"

  local t0 t1 ss to vw vh b x y x2 y2 lw s cw ch cx cy
  t0=$(awk '/^start/ {print $2}' "$LOGDIR/run.status")
  t1=$(awk '/^end/ {print $2}' "$LOGDIR/run.status")
  ss=$((t0 - t_rec - ${DEMO_LAG:-1} - 2))
  [ "$ss" -lt 0 ] && ss=0
  to=$((t1 - t_rec - ${DEMO_LAG:-1} + 4))
  read -r vw vh < <(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$RAW" | tr ',' ' ')
  b=$(cat "$LOGDIR/window.bounds")
  IFS=', ' read -r x y x2 y2 <<< "$b"
  lw=$(osascript -e 'tell application "Finder" to get bounds of window of desktop' | awk -F', ' '{print $3}')
  s=$((vw / lw))
  y=$((y + ${DEMO_TITLEBAR:-32})) # the title bar shows the user name: crop it away
  cw=$(( (x2 - x) * s / 2 * 2 )); ch=$(( (y2 - y) * s / 2 * 2 )); cx=$((x * s)); cy=$((y * s))
  echo "Trim ${ss}s to ${to}s, crop ${cw}x${ch} at ${cx},${cy}, compress ..."
  ffmpeg -y -loglevel error -ss "$ss" -to "$to" -i "$RAW" \
    -vf "crop=${cw}:${ch}:${cx}:${cy},scale=1920:-2,fps=30" -c:v libx264 -crf 22 -preset slow -pix_fmt yuv420p -an \
    -movflags +faststart "$VIDEO" || die "ffmpeg failed"
  echo
  echo "Video:    $VIDEO ($(ffprobe -v error -show_entries format=duration -of csv=p=0 "$VIDEO" | cut -d. -f1) s)"
  echo "Chapters: $CHAPTERS"
  cat "$CHAPTERS"
}

usage() {
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
  exit 1
}

cd "$HERE" || exit 1
case "${1:-}" in
  up) cmd_up ;;
  run) cmd_run ;;
  down) cmd_down ;;
  window) cmd_window ;;
  record) cmd_record ;;
  state) cmd_state ;;
  *) usage ;;
esac
