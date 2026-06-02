#!/usr/bin/env bash
set -euo pipefail

APP_NAME="Codex Remote Control Repair"
STATE_FILE="${HOME}/.codex/.codex-global-state.json"
SQLITE_FILE="${HOME}/.codex/state_5.sqlite"
CONTROL_DIR="${HOME}/.codex/app-server-control"
DAEMON_DIR="${HOME}/.codex/app-server-daemon"

usage() {
  cat <<'EOF'
Codex Remote Control Repair

Usage:
  bash codex-remote-control-repair.sh doctor
  bash codex-remote-control-repair.sh repair

Commands:
  doctor   Read-only diagnostics for Codex Remote Control local state.
  repair   Backup and clear stale Remote Control client/device state, then restart daemon.

Run this on each Mac that participates in Remote Control.
EOF
}

log() {
  printf '\n== %s ==\n' "$1"
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

require_cmd() {
  if ! have_cmd "$1"; then
    printf 'Missing required command: %s\n' "$1" >&2
    exit 1
  fi
}

codex_version() {
  if have_cmd codex; then
    codex --version 2>&1 || true
  else
    printf 'codex not found in PATH\n'
  fi
}

daemon_version() {
  if have_cmd codex; then
    codex app-server daemon version 2>&1 || true
  else
    printf 'codex not found in PATH\n'
  fi
}

state_summary() {
  python3 - "$STATE_FILE" <<'PY'
import json
import sys
from pathlib import Path

p = Path(sys.argv[1])
if not p.exists():
    print(f"state file: missing ({p})")
    raise SystemExit(0)

try:
    data = json.loads(p.read_text())
except Exception as exc:
    print(f"state file: unreadable JSON ({exc})")
    raise SystemExit(0)

def get_nested_state(root):
    nested = root.get("electron-persisted-atom-state")
    return nested if isinstance(nested, dict) else {}

def count_remote_autoconnect(root):
    auto = root.get("remote-connection-auto-connect-by-host-id")
    if not isinstance(auto, dict):
        return 0
    return sum(1 for k in auto if str(k).startswith("remote-control:"))

def count_remote_projects(root):
    projects = root.get("remote-projects")
    if not isinstance(projects, list):
        return 0
    return sum(1 for item in projects if str(item.get("hostId", "")).startswith("remote-control:"))

for label, obj in [("top", data), ("nested", get_nested_state(data))]:
    enrollments = obj.get("electron-remote-control-client-enrollments")
    env_ids = obj.get("added-remote-control-env-ids")
    selected = obj.get("selected-remote-host-id")
    local_env = obj.get("electron-local-remote-control-environment-id")

    print(f"{label}: has remote-control client enrollment: {isinstance(enrollments, dict) and bool(enrollments)}")
    if isinstance(enrollments, dict):
        for value in enrollments.values():
            if isinstance(value, dict) and value.get("clientId"):
                print(f"{label}: clientId: {value.get('clientId')}")
    print(f"{label}: remote auto-connect entries: {count_remote_autoconnect(obj)}")
    print(f"{label}: remote projects: {count_remote_projects(obj)}")
    print(f"{label}: added remote-control env ids: {len(env_ids) if isinstance(env_ids, list) else 0}")
    print(f"{label}: selected remote host: {selected if str(selected).startswith('remote-control:') else ''}")
    print(f"{label}: local remote-control environment id: {local_env or ''}")
PY
}

sqlite_summary() {
  if ! have_cmd sqlite3; then
    printf 'sqlite3 not found\n'
    return
  fi
  if [[ ! -f "$SQLITE_FILE" ]]; then
    printf 'sqlite state: missing (%s)\n' "$SQLITE_FILE"
    return
  fi
  sqlite3 -header -column "$SQLITE_FILE" \
    "select server_id, environment_id, server_name, updated_at from remote_control_enrollments;" 2>&1 || true
}

doctor() {
  log "$APP_NAME doctor"
  printf 'time: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')"
  printf 'host: '
  hostname || true
  if have_cmd scutil; then
    printf 'computer name: '
    scutil --get ComputerName 2>/dev/null || true
  fi

  log "codex version"
  printf 'which codex: '
  command -v codex || true
  codex_version

  log "daemon version"
  daemon_version

  log "processes"
  ps -axo pid,lstart,command | grep -E 'Codex.app|codex app-server' | grep -v grep || true

  log "global state"
  require_cmd python3
  state_summary

  log "sqlite remote_control_enrollments"
  sqlite_summary

  log "recent remote-control errors"
  local log_dir="${HOME}/Library/Logs/com.openai.codex"
  if [[ -d "$log_dir" ]]; then
    find "$log_dir" -type f -name '*.log' -mtime -2 -print0 2>/dev/null \
      | xargs -0 grep -nE 'Remote-control client has been revoked|remote_control_client_refresh_start_request|localEnrollmentClientId|responseClientId|token_invalidated|HTTP 401|HTTP 403|transport_connect_failed|connect_toggle_failed' 2>/dev/null \
      | tail -n 80 || true
  else
    printf 'log directory missing: %s\n' "$log_dir"
  fi
}

clean_state_json() {
  require_cmd python3
  python3 - "$STATE_FILE" <<'PY'
import json
import shutil
import sys
import time
from pathlib import Path

p = Path(sys.argv[1])
if not p.exists():
    print(f"state file missing, skip: {p}")
    raise SystemExit(0)

backup = p.with_name(f".codex-global-state.json.bak-remote-control-{time.strftime('%Y%m%d-%H%M%S')}")
shutil.copy2(p, backup)

data = json.loads(p.read_text())

def clean(obj):
    if not isinstance(obj, dict):
        return

    for key in [
        "electron-remote-control-client-enrollments",
        "added-remote-control-env-ids",
        "selected-remote-host-id",
        "electron-local-remote-control-environment-id",
    ]:
        obj.pop(key, None)

    auto = obj.get("remote-connection-auto-connect-by-host-id")
    if isinstance(auto, dict):
        for k in list(auto.keys()):
            if str(k).startswith("remote-control:"):
                auto.pop(k, None)

    projects = obj.get("remote-projects")
    if isinstance(projects, list):
        obj["remote-projects"] = [
            item for item in projects
            if not str(item.get("hostId", "")).startswith("remote-control:")
        ]

clean(data)
clean(data.get("electron-persisted-atom-state"))

p.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")))
print(f"backed up: {backup}")
PY
}

clear_sqlite_enrollments() {
  if have_cmd sqlite3 && [[ -f "$SQLITE_FILE" ]]; then
    sqlite3 "$SQLITE_FILE" "delete from remote_control_enrollments;" 2>/dev/null || true
  fi
}

stop_codex() {
  if have_cmd osascript; then
    osascript -e 'quit app "Codex"' >/dev/null 2>&1 || true
  fi
  sleep 2
  pkill -f 'Codex.app' 2>/dev/null || true
  pkill -f 'codex app-server' 2>/dev/null || true
}

restart_daemon() {
  rm -f "${CONTROL_DIR}/app-server-control.sock" "${DAEMON_DIR}/app-server-updater.pid" 2>/dev/null || true
  if have_cmd codex; then
    codex app-server daemon start
    codex app-server daemon enable-remote-control
    codex app-server daemon version
  else
    printf 'codex not found; install or fix Codex CLI, then run doctor again.\n' >&2
    return 1
  fi
}

repair() {
  log "$APP_NAME repair"
  require_cmd python3

  log "stopping Codex"
  stop_codex

  log "backing up and cleaning global state"
  clean_state_json

  log "clearing sqlite remote_control_enrollments"
  clear_sqlite_enrollments

  log "restarting daemon"
  restart_daemon

  log "verification"
  state_summary
  sqlite_summary

  log "next steps"
  cat <<'EOF'
Run this repair command on every Mac involved in Remote Control.
Then open Codex on both Macs, sign in if prompted, refresh/add the Remote Control devices, and connect to the newly listed device.

If it still fails, run:
  bash codex-remote-control-repair.sh doctor
and check whether localEnrollmentClientId is still the revoked client id in recent logs.
EOF

  if have_cmd open; then
    open -a Codex >/dev/null 2>&1 || true
  fi
}

main() {
  local cmd="${1:-}"
  case "$cmd" in
    doctor) doctor ;;
    repair) repair ;;
    -h|--help|help|"") usage ;;
    *)
      printf 'Unknown command: %s\n\n' "$cmd" >&2
      usage >&2
      exit 2
      ;;
  esac
}

main "$@"
