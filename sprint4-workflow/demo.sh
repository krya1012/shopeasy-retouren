#!/usr/bin/env bash
# Presenter script for the Sprint 4 demo video: cases A to F of DEMO-SCRIPT.md, with captions on screen.
#
#   ./demo.sh up     build the stage: RabbitMQ, Camunda cluster, one tmux window with the Sprint 2 services
#   ./demo.sh run    run the demo; press Enter for every step
#   ./demo.sh down   stop everything
#
# Needs: tmux (brew install tmux), jq, curl, c8ctl, Docker (Colima or Docker Desktop), Java 21 or newer.
# The steps, the commands and the data are the same as in DEMO-SCRIPT.md. Run it in the folder sprint4-workflow.
#
# Settings (environment variables):
#   DEMO_NO_BROWSER=1   do not open Operate, Tasklist, the ERP page or the diagram (for test runs)
#   DEMO_NO_ATTACH=1    "up" does not attach to the tmux session (for test runs)
#   DEMO_OFFSET=<s>     seconds between the start of the screen recording and the first Enter (chapter list)
#   DEMO_CHAPTERS=<f>   file for the YouTube chapter list (default ~/Movies/shopeasy-demo-chapters.txt)

set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
S2="$HERE/../sprint2-integration"
SESSION="shopeasy"
PROFILE="local"
REST="http://localhost:8081"
OPERATE="http://localhost:8080/operate"
TASKLIST="http://localhost:8080/tasklist"
LOGDIR="${TMPDIR:-/tmp}"
LOGDIR="${LOGDIR%/}/shopeasy-demo"
CHAPTERS="${DEMO_CHAPTERS:-$HOME/Movies/shopeasy-demo-chapters.txt}"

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

# ---------------------------------------------------------------------------------------------------------------
# small helpers
# ---------------------------------------------------------------------------------------------------------------

die() {
  printf '\n%s %s %s\n' "$C_ERR" "$*" "$C_RESET" >&2
  exit 1
}

need() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "Missing tool: $c$([ "$c" = tmux ] && echo ' (brew install tmux)')"
  done
}

say()  { printf '\n%s %s %s\n' "$C_CAP" "$1" "$C_RESET"; }
hint() { printf '%s   Watch: %s%s\n' "$C_HINT" "$1" "$C_RESET"; }

# wait for the presenter to press Enter (also works with "yes '' | ./demo.sh run")
pause() {
  IFS= read -r _ || true
  [ -t 0 ] || printf '\n'
}

# chapter "<title>": clear the screen, show the title, add a line "mm:ss title" to the chapter list
chapter() {
  local s=$(( $(date +%s) - T0 + ${DEMO_OFFSET:-0} ))
  if [ "$FIRST_CHAPTER" = 1 ]; then s=0; FIRST_CHAPTER=0; fi
  printf '%02d:%02d %s\n' $((s / 60)) $((s % 60)) "$1" >> "$CHAPTERS"
  clear
  printf '%s  %s  %s\n' "$C_TITLE" "$1" "$C_RESET"
}

# step '<command>': show the command, wait for Enter, run it in this window
step() {
  printf '%s$ %s%s' "$C_CMD" "$1" "$C_RESET"
  pause
  eval "$1" || die "Command failed: $1"
}

# step_pane <pane> '<command>': show the command here, wait for Enter, type it into another tmux pane
step_pane() {
  printf '%s$ %s%s' "$C_CMD" "$2" "$C_RESET"
  pause
  tmux send-keys -t "$1" "$2" Enter
}

# ask "<label>" "<default>": read a line, print the answer (the prompt goes to the screen)
ask() {
  local a=""
  printf '%s%s [%s]: %s' "$C_HINT" "$1" "$2" "$C_RESET" >&2
  IFS= read -r a || true
  [ -t 0 ] || printf '\n' >&2
  echo "${a:-$2}"
}

# browser <url-or-file> "<what to look at>": open it, wait until the presenter is back
browser() {
  say "$2"
  [ -n "${DEMO_NO_BROWSER:-}" ] && return 0
  printf '%sOpening %s%s\n' "$C_DIM" "$1" "$C_RESET"
  open "$1"
  printf '%sLook at it, then come back to this window (Cmd+Tab) and press Enter.%s' "$C_HINT" "$C_RESET"
  pause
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

# complete_task "<name prefix>" '<variables as JSON>': wait for the task, show and run "c8ctl complete ut"
complete_task() {
  find_task "$1"
  step "c8ctl complete ut $TASK_KEY --variables '$2' --profile=$PROFILE"
  DONE="$DONE$TASK_KEY "
}

# pi_of_return <returnId>: key of the process instance of a return (from the process variable returnId)
pi_of_return() {
  c8ctl search vars --name returnId --json --profile="$PROFILE" 2>/dev/null \
    | jq -r --arg v "\"$1\"" '[.[] | select(.Value == $v)] | first | ."Process Instance" // empty' 2>/dev/null
}

# operate_instance <returnId> "<caption>": open the instance of that return in Operate
operate_instance() {
  local pi="" i=0 url="$OPERATE"
  while [ -z "$pi" ] && [ "$i" -lt 20 ]; do
    pi=$(pi_of_return "$1")
    [ -n "$pi" ] || { sleep 1; i=$((i + 1)); }
  done
  [ -n "$pi" ] && url="$OPERATE/processes/$pi"
  browser "$url" "$2"
}

# erp_page <returnId>: open the ERP booking page with the data of the open task "Book stock in ERP" (variable erpUrl)
erp_page() {
  local pi url="" i=0
  pi=$(pi_of_return "$1")
  while [ -z "$url" ] && [ "$i" -lt 20 ] && [ -n "$pi" ]; do
    url=$(c8ctl search vars --name erpUrl --fullValue --json --profile="$PROFILE" 2>/dev/null \
      | jq -r --arg pi "$pi" '[.[] | select(."Process Instance" == $pi) | .Value | fromjson] | last // empty' 2>/dev/null)
    [ -n "$url" ] || { sleep 1; i=$((i + 1)); }
  done
  if [ -n "$url" ]; then
    browser "$url" "ERP page (simulated): the data is prefilled. Press 'Buchen', then come back and type the document number."
  else
    browser "$TASKLIST" "Tasklist: open the task 'Book stock in ERP' and use the link in its form."
  fi
}

# find_incident: wait for an active incident of a process instance. Sets INC_KEY.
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
  tmux kill-session -t "$SESSION" 2>/dev/null

  echo "RabbitMQ ..."
  (cd "$S2" && docker compose up -d --wait) || die "RabbitMQ did not start"

  if c8ctl get topology --profile="$PROFILE" >/dev/null 2>&1; then
    echo "Camunda cluster: running"
  else
    echo "Camunda cluster: starting ..."
    c8ctl cluster start || die "The Camunda cluster did not start"
  fi

  # layout: presenter on the left; workers, gRPC, consumer and REST mock stacked on the right
  local p_pres p_work p_grpc p_cons p_rest
  tmux new-session -d -s "$SESSION" -x "${DEMO_COLS:-230}" -y "${DEMO_ROWS:-56}" -c "$HERE"
  tmux set-option -t "$SESSION" status off
  tmux set-option -t "$SESSION" mouse on
  tmux set-option -w -t "$SESSION" pane-border-status top
  tmux set-option -w -t "$SESSION" pane-border-format ' #{pane_title} '
  tmux set-option -w -t "$SESSION" pane-border-style fg=colour244
  tmux set-option -w -t "$SESSION" pane-active-border-style fg=colour244
  p_pres=$(tmux display-message -p -t "$SESSION" '#{pane_id}')
  p_work=$(tmux split-window -h -l 45% -t "$p_pres" -c "$HERE" -P -F '#{pane_id}')
  p_grpc=$(tmux split-window -v -l 50% -t "$p_work" -c "$S2" -P -F '#{pane_id}')
  p_cons=$(tmux split-window -v -l 66% -t "$p_grpc" -c "$S2" -P -F '#{pane_id}')
  p_rest=$(tmux split-window -v -l 50% -t "$p_cons" -c "$S2" -P -F '#{pane_id}')
  tmux select-pane -t "$p_pres" -T "1  Presenter"
  tmux select-pane -t "$p_work" -T "5  Camunda workers (Sprint 4)"
  tmux select-pane -t "$p_grpc" -T "3  gRPC condition service :9090 (Sprint 2)"
  tmux select-pane -t "$p_cons" -T "4  Java consumer: customer info from RabbitMQ (Sprint 2)"
  tmux select-pane -t "$p_rest" -T "2  REST mock :8081 (Sprint 2)"
  printf 'P_PRES=%s\nP_WORK=%s\nP_GRPC=%s\nP_CONS=%s\nP_REST=%s\n' \
    "$p_pres" "$p_work" "$p_grpc" "$p_cons" "$p_rest" > "$LOGDIR/panes.env"

  # short prompt in every pane, so the video shows no user or host name
  local p
  for p in "$p_pres" "$p_work" "$p_grpc" "$p_cons" "$p_rest"; do
    tmux send-keys -t "$p" "export PS1='\$ '; clear" Enter
  done
  sleep 1

  # one build after the other: Gradle locks the build folder of sprint2-integration
  tmux pipe-pane -t "$p_work" -o "cat >> '$LOGDIR/workers.log'"
  start_server "$p_rest" rest "./gradlew :rest-mock:bootRun --args='--server.port=8081' --console=plain" 'Started RestMockApplication'
  start_server "$p_grpc" grpc "./gradlew :grpc-service:run --console=plain" 'is running on port 9090'
  start_server "$p_cons" consumer "./gradlew :messaging-consumer:bootRun --console=plain" 'Started ConsumerApplication'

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

case_intro() {
  chapter "Intro: the process model"
  say "Sprint 4: the target process of Sprint 1 runs as an executable Camunda 8 workflow."
  [ -n "${DEMO_NO_BROWSER:-}" ] || open "$HERE/process/returns-process.png"
  printf '%sThe diagram is open: gateways, DMN rules, human tasks, error events. Cmd+Tab back, press Enter.%s' "$C_HINT" "$C_RESET"
  pause
}

case_setup() {
  chapter "Setup: deploy the model, start the workers"
  say "Deploy the process, the two rule tables (DMN) and the eight forms to the local Camunda cluster."
  hint "a table with shopeasy-returns (Process), two Decisions, eight Forms."
  step "c8ctl deploy process/returns-process.bpmn process/registration-check.dmn process/acceptance-decision.dmn process/forms/*.form --profile=$PROFILE"

  say "Start the workers. They poll the REST mock and start the marketplace returns by themselves."
  hint "pane 5: six job workers, then RET-2026-00457 and RET-2026-00458 go NEW -> APPROVED -> LABEL_SENT."
  step_pane "$P_WORK" './gradlew bootRun --console=plain'
  wait_log workers 'Started WorkflowApplication' 240
  wait_log workers 'Event sent: RET-2026-00457 APPROVED -> LABEL_SENT' 90
  wait_log workers 'Event sent: RET-2026-00458 APPROVED -> LABEL_SENT' 90
  browser "$OPERATE" "Operate: two process instances run now. Both wait for their parcel."
}

case_a() {
  chapter "A: marketplace return (REST), accepted"
  say "Case A: Zalando return RET-2026-00457 from the REST mock. The registration rule said OK, the label was created."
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
  erp_page RET-2026-00457
  local doc
  doc=$(ask "ERP document number from the page" 4900001234)
  say "The clerk enters the document number in the task."
  hint "pane 5: ACCEPTED, REFUNDED, CLOSED. pane 4: the customer is informed."
  complete_task "Book stock in ERP" "{\"erpDocumentNumber\":\"$doc\"}"
  wait_log workers 'RET-2026-00457 REFUNDED -> CLOSED'
  wait_log consumer 'return RET-2026-00457 is now REFUNDED'

  say "The return in the store (REST mock) is closed."
  step "curl -s $REST/api/v1/returns/RET-2026-00457 | grep -o '\"status\":\"[A-Z_]*\"'"
  operate_instance RET-2026-00457 "Operate: the instance of case A is completed."
}

case_b() {
  chapter "B: web shop return after the period, rejected"
  say "Case B: order ORD-2026-119002 was delivered 40 days ago. The return period is 14 days."
  hint "pane 5: NEW -> REJECTED -> CLOSED. pane 4: the customer is informed."
  step "c8ctl publish msg webshop-return-registered --variables '{\"orderId\":\"ORD-2026-119002\",\"customerEmail\":\"k.hoffmann@example.com\",\"items\":[{\"sku\":\"SH-JKT-088-L\",\"quantity\":1}],\"reason\":\"CHANGED_MIND\"}' --profile=$PROFILE"
  wait_log workers 'RET-2026-00463 REJECTED -> CLOSED'
  wait_log consumer 'return RET-2026-00463 is now REJECTED'
}

case_c() {
  chapter "C: e-mail return, unclear data, two manual reviews"
  say "Case C: an e-mail arrives (simulated: the start message carries the mail text)."
  step "c8ctl publish msg email-return-received --variables '{\"emailFrom\":\"l.neumann@example.com\",\"emailSubject\":\"Retoure Bestellung ORD-2026-119003\",\"emailBody\":\"Hallo, ich moechte beide Artikel zuruecksenden. Gruss L. Neumann\"}' --profile=$PROFILE"
  find_task "Capture return from e-mail"
  browser "$TASKLIST" "Tasklist: the task 'Capture return from e-mail' (the step the AI agent takes over in Sprint 5). Login demo / demo."

  say "The clerk reads the mail and types in order, e-mail and items. The mail names no reason: the field stays empty."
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
  complete_task "Book stock in ERP" '{"erpDocumentNumber":"4900001235"}'
  wait_log workers 'RET-2026-00464 REFUNDED -> CLOSED'
}

case_d() {
  chapter "D: gRPC service not reachable, incident, retry"
  say "Case D: a normal web shop return. Before the inspection the gRPC condition service goes down."
  step "c8ctl publish msg webshop-return-registered --variables '{\"orderId\":\"ORD-2026-119001\",\"customerEmail\":\"j.mueller@example.com\",\"items\":[{\"sku\":\"SH-BLZ-042-M\",\"quantity\":1}],\"reason\":\"SIZE_TOO_SMALL\"}' --profile=$PROFILE"
  wait_log workers 'RET-2026-00465 APPROVED -> LABEL_SENT'
  step "c8ctl publish msg parcel-arrived --correlationKey RET-2026-00465 --profile=$PROFILE"
  wait_log workers 'RET-2026-00465 LABEL_SENT -> RECEIVED'

  say "Stop the gRPC service (Ctrl+C in pane 3)."
  printf '%sPress Enter: Ctrl+C is sent to pane 3.%s' "$C_HINT" "$C_RESET"
  pause
  tmux send-keys -t "$P_GRPC" C-c
  local i=0
  while lsof -ti tcp:9090 -sTCP:LISTEN >/dev/null 2>&1 && [ "$i" -lt 30 ]; do sleep 1; i=$((i + 1)); done

  say "The warehouse records the condition. The check of the gRPC service fails."
  hint "pane 5: 'Service unavailable, attempt 2 of 3', 'attempt 3 of 3', then the engine repeats the job twice (every 5 s)."
  complete_task "Inspect and record condition" '{"inspections":[{"sku":"SH-BLZ-042-M","quantity":1,"condition":"AS_NEW","tagsPresent":true,"originalPackaging":true,"inspectorNote":""}]}'
  wait_log workers 'Service unavailable, attempt 3 of 3' 90

  local pi
  pi=$(pi_of_return RET-2026-00465)
  say "After about 15 seconds the job has no retries left: an incident is raised."
  find_incident "$pi"
  step "c8ctl list inc --profile=$PROFILE"
  browser "$OPERATE/processes/$pi" "Operate: the instance has an incident at 'Check condition (gRPC)'."

  say "Start the gRPC service again (pane 3)."
  local mark
  mark=$(log_lines grpc)
  step_pane "$P_GRPC" './gradlew :grpc-service:run --console=plain'
  wait_log grpc 'is running on port 9090' 240 "$mark"

  say "Give the job new retries and resolve the incident (in Operate: the button Retry)."
  hint "pane 5: RECEIVED -> INSPECTED. The case continues."
  find_failed_job "$pi"
  step "c8ctl update job $JOB_KEY --retries 3 --profile=$PROFILE && c8ctl resolve inc $INC_KEY --profile=$PROFILE"
  wait_log workers 'RET-2026-00465 RECEIVED -> INSPECTED' 90

  say "Finish the case: book the stock."
  complete_task "Book stock in ERP" '{"erpDocumentNumber":"4900001236"}'
  wait_log workers 'RET-2026-00465 REFUNDED -> CLOSED'
}

case_e() {
  chapter "E1: shipping API not reachable, manual label"
  say "Case E1: the label is simulated. The customer address label-down@example.com switches the shipping API off."
  hint "after about 10 s (three attempts) the task 'Create label manually' appears: the error ran into the boundary event."
  step "c8ctl publish msg webshop-return-registered --variables '{\"orderId\":\"ORD-2026-119001\",\"customerEmail\":\"label-down@example.com\",\"items\":[{\"sku\":\"SH-BLZ-042-M\",\"quantity\":1}],\"reason\":\"SIZE_TOO_SMALL\"}' --profile=$PROFILE"
  find_task "Create label manually"
  say "A clerk takes over and enters the label URL."
  hint "pane 5: NEW -> APPROVED -> LABEL_SENT. The case continues as normal."
  complete_task "Create label manually" '{"labelUrl":"https://labels.example.com/manual-RET-2026-00466.pdf"}'
  wait_log workers 'RET-2026-00466 APPROVED -> LABEL_SENT'

  chapter "E2: payment provider does not answer, manual refund"
  say "Case E2: the address psp-timeout@example.com makes the payment provider time out."
  step "c8ctl publish msg webshop-return-registered --variables '{\"orderId\":\"ORD-2026-119001\",\"customerEmail\":\"psp-timeout@example.com\",\"items\":[{\"sku\":\"SH-BLZ-042-M\",\"quantity\":1}],\"reason\":\"DEFECTIVE\"}' --profile=$PROFILE"
  wait_log workers 'RET-2026-00467 APPROVED -> LABEL_SENT'
  step "c8ctl publish msg parcel-arrived --correlationKey RET-2026-00467 --profile=$PROFILE"
  wait_log workers 'RET-2026-00467 LABEL_SENT -> RECEIVED'

  say "The warehouse records AS_NEW. The rule says ACCEPT: stock booking and refund start in parallel."
  hint "after about 10 s (three attempts of the refund) 'Resolve refund manually' appears next to 'Book stock in ERP'."
  complete_task "Inspect and record condition" '{"inspections":[{"sku":"SH-BLZ-042-M","quantity":1,"condition":"AS_NEW","tagsPresent":true,"originalPackaging":true,"inspectorNote":""}]}'
  find_task "Resolve refund manually"
  operate_instance RET-2026-00467 "Operate: two branches run in parallel. The refund error ran into the boundary event and a clerk takes over."

  say "The clerk clarifies with the payment provider and enters the reference."
  complete_task "Resolve refund manually" '{"refundReference":"MANUAL-7"}'
  say "Book the stock. The parallel join waits for both branches."
  hint "pane 5: INSPECTED -> ACCEPTED -> REFUNDED -> CLOSED."
  complete_task "Book stock in ERP" '{"erpDocumentNumber":"4900001237"}'
  wait_log workers 'RET-2026-00467 REFUNDED -> CLOSED'
}

case_f() {
  chapter "F: marketplace return rejected after the inspection"
  say "Case F: RET-2026-00458 (Zalando, dress and belt) is still waiting for its parcel from the start of the demo."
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

case_end() {
  chapter "End: overview"
  browser "$OPERATE" "Operate: all instances of the demo. RET-2026-00466 waits for its parcel; the others are completed."
  say "End of the demo. Stop the screen recording now."
  printf '\nChapter list for YouTube (%s):\n' "$CHAPTERS"
  cat "$CHAPTERS"
}

cmd_run() {
  need tmux jq curl c8ctl
  mkdir -p "$(dirname "$CHAPTERS")"
  preflight
  clear
  say "Demo of Sprint 4: workflow with Camunda 8. Start the screen recording, then press Enter."
  pause
  T0=$(date +%s)
  : > "$CHAPTERS"
  case_intro
  case_setup
  case_a
  case_b
  case_c
  case_d
  case_e
  case_f
  case_end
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
  *) usage ;;
esac
