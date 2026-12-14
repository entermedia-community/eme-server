#!/usr/bin/env bash
#
# opencodeglobal.sh — manage the OpenCode web interface
#
#   opencodeglobal.sh [start]   configure + start the service, open the browser
#   opencodeglobal.sh restart   configure + restart the service
#   opencodeglobal.sh stop      stop the service
#   opencodeglobal.sh status    show service status
#   opencodeglobal.sh setkeys [--llama-key KEY] [--opencode-password PW]
#                               headless setup, never prompts. A parameter replaces the value in ../.env
#                               (OPENCODE_PASSWORD / LOCAL_LLAMA_API_KEY). Without one, .env is used;
#                               a missing password is generated at random, a missing llama key is an error.
#                               It then sets the password in opencode, starts the service and
#                               stores the keys in mediadb (auth via refreshtoken.sh): serverapikey
#                               base64("opencode:<password>") on aiserver/opencode and the raw
#                               LOCAL_LLAMA_API_KEY on aiserver/llamat. No browser.
#
# hostname, port and password come from the "server" block in opencodeglobal.json
# (one folder up from this script). The password is fixed (never rotates),
# so sign-in is always:
#   username: opencode
#   password: $OPENCODE_PASSWORD if set, else server.password from opencodeglobal.json
#
# Idempotent: if the background service is already listening at the target
# address with the right config, it is left alone.
#
set -euo pipefail

set -a
SCRIPT_DIR=$(dirname "$0")
source "$SCRIPT_DIR/../.env"
set +a


ACTION="${1:-start}"
[[ $# -gt 0 ]] && shift
ARG_LLAMA_KEY=""
ARG_PASSWORD=""
usage() {
  echo "usage: $(basename "$0") [start|restart|stop|status]" >&2
  echo "       $(basename "$0") setkeys [--llama-key KEY] [--opencode-password PASSWORD]" >&2
  exit 1
}
case "$ACTION" in
  start|restart|stop|status) [[ $# -eq 0 ]] || usage ;;
  setkeys)
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --llama-key) [[ $# -ge 2 ]] || usage; ARG_LLAMA_KEY="$2"; shift 2 ;;
        --opencode-password)  [[ $# -ge 2 ]] || usage; ARG_PASSWORD="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    ;;
  *) usage ;;
esac

# opencodeglobal.json lives one folder up from this script (the repo root)
CONFIG="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/opencodeglobal.json"

if [[ ! -f "$CONFIG" ]]; then
  echo "error: config not found: $CONFIG" >&2
  exit 1
fi

# Read the service binding from the "server" block in opencodeglobal.json.
# The OPENCODE_PASSWORD env var still overrides the configured password.
if command -v jq >/dev/null 2>&1; then
  HOST="$(jq -r '.server.hostname // empty' "$CONFIG")"
  PORT="$(jq -r '.server.port // empty' "$CONFIG")"
  #CONFIG_USER="$(jq -r '.server.username // empty' "$CONFIG")"
  CONFIG_PW="$(jq -r '.server.password // empty' "$CONFIG")"
elif command -v python3 >/dev/null 2>&1; then
  read -r HOST PORT CONFIG_USER CONFIG_PW < <(python3 -c '
import json,sys
c=json.load(open(sys.argv[1]))
s=c.get("server",{})
print(s.get("hostname",""), s.get("port",""), s.get("username",""), s.get("password",""))' "$CONFIG")
else
  echo "error: need jq or python3 to read $CONFIG" >&2
  exit 1
fi

#USER="${OPENCODE_USER:-$CONFIG_USER}"
USER="opencode"
PASSWORD="${OPENCODE_PASSWORD:-$CONFIG_PW}"
# HOST is the bind address (0.0.0.0 so Docker can reach it); clients on this machine use localhost
CLIENT_HOST="$HOST"; [[ "$HOST" == 0.0.0.0 ]] && CLIENT_HOST=localhost
URL="http://${CLIENT_HOST}:${PORT}"

# save_env KEY VALUE — set KEY=VALUE in .env (replace the line or append), keeping mode 600
save_env() {
  local f="$SCRIPT_DIR/../.env" q
  q="'${2//\'/\'\\\'\'}'"        # single-quote the value so `source .env` is safe with & | $ \ spaces
  touch "$f"; chmod 600 "$f"
  if grep -q "^$1=" "$f"; then
    SE_K="$1" SE_V="$q" awk 'index($0, ENVIRON["SE_K"] "=") == 1 { print ENVIRON["SE_K"] "=" ENVIRON["SE_V"]; next } { print }' "$f" > "$f.tmp" \
      && cat "$f.tmp" > "$f" && rm -f "$f.tmp"
  else
    printf '%s=%s\n' "$1" "$q" >> "$f"
  fi
}

# setkeys: secrets live in .env only and the script never prompts. A parameter always wins and replaces the
# value in .env. Without one, .env is used; a missing OPENCODE_PASSWORD is generated at random and a missing
# LOCAL_LLAMA_API_KEY is an error.
# The llama key reaches opencode through the rendered config ({env:LOCAL_LLAMA_API_KEY} in the template).
if [[ "$ACTION" == setkeys ]]; then
  PASSWORD="${OPENCODE_PASSWORD:-}"
  if [[ -n "$ARG_PASSWORD" ]]; then
    # an explicit --opencode-password is a new password: it replaces the one in .env
    if [[ "$ARG_PASSWORD" != "$PASSWORD" ]]; then
      PASSWORD="$ARG_PASSWORD"
      save_env OPENCODE_PASSWORD "$PASSWORD"
      echo "saved new OPENCODE_PASSWORD in .env (from --opencode-password)"
    fi
  elif [[ -z "$PASSWORD" ]]; then
    PASSWORD="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | cut -c1-40)"
    save_env OPENCODE_PASSWORD "$PASSWORD"
    echo "saved OPENCODE_PASSWORD in .env (randomly generated)"
  fi
  if [[ -n "$ARG_LLAMA_KEY" ]]; then
    # an explicit --llama-key is a new key: it replaces the one in .env
    if [[ "$ARG_LLAMA_KEY" != "${LOCAL_LLAMA_API_KEY:-}" ]]; then
      LOCAL_LLAMA_API_KEY="$ARG_LLAMA_KEY"
      save_env LOCAL_LLAMA_API_KEY "$LOCAL_LLAMA_API_KEY"
      echo "saved new LOCAL_LLAMA_API_KEY in .env (from --llama-key)"
    fi
  elif [[ -z "${LOCAL_LLAMA_API_KEY:-}" ]]; then
    echo "error: LOCAL_LLAMA_API_KEY is not set in .env and --llama-key was not given" >&2
    exit 1
  fi
  export LOCAL_LLAMA_API_KEY
fi

if [[ -z "$HOST" || -z "$PORT" || -z "$USER" || -z "$PASSWORD" ]]; then
  echo "error: server.hostname / server.port / server.username / server.password missing in $CONFIG or .env" >&2
  exit 1
fi

# Locate the opencode binary
if command -v opencode >/dev/null 2>&1; then
  OPENCODE="opencode"
elif [[ -x "$HOME/.opencode/bin/opencode" ]]; then
  OPENCODE="$HOME/.opencode/bin/opencode"
else
  echo "error: opencode not found in PATH or ~/.opencode/bin" >&2
  echo "  curl -fsSL https://opencode.ai/v2/install | bash"
  #echo "  curl -fsSL https://opencode.ai/install | bash"
  exit 1
fi

# exits 0 when the port answers any HTTP response
alive() {
  curl -s -o /dev/null --max-time 3 "$URL/"
}

case "$ACTION" in
  stop)
    "$OPENCODE" service stop
    exit 0
    ;;
  status)
    "$OPENCODE" service status || true
    if alive; then
      echo "web interface: $URL (up)"
    else
      echo "web interface: $URL (down)"
      exit 3
    fi
    exit 0
    ;;
esac

# The global config is rendered from the project config (opencodeglobal.json is a template):
# every string of the form "{env:NAME}" is replaced with $NAME from .env, because opencode v2
# does not expand env variables itself. The rendered file holds secrets, so it is mode 600
# and never lives in the repo.
GLOBAL_DIR="${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}"
GLOBAL_CONFIG="$GLOBAL_DIR/opencode.jsonc"
config_changed=0
command -v jq >/dev/null 2>&1 || { echo "error: jq is required to render $CONFIG" >&2; exit 1; }
mkdir -p "$GLOBAL_DIR"
RENDERED="$(mktemp)"
trap 'rm -f "$RENDERED"' EXIT
jq 'walk(if type == "string" and test("^\\{env:[A-Za-z0-9_]+\\}$")
         then (capture("^\\{env:(?<n>[A-Za-z0-9_]+)\\}$").n) as $n
              | ($ENV[$n] // error("missing \($n) in .env"))
         else . end)' "$CONFIG" > "$RENDERED" \
  || { echo "error: could not render $CONFIG (is every {env:NAME} variable set in .env?)" >&2; exit 1; }
if [[ -L "$GLOBAL_CONFIG" || ! -f "$GLOBAL_CONFIG" ]] || ! cmp -s "$RENDERED" "$GLOBAL_CONFIG"; then
  rm -f "$GLOBAL_DIR/opencode.json"          # a stale opencode.json would shadow the rendered file
  rm -f "$GLOBAL_CONFIG"                     # also removes the old symlink without touching its target
  ( umask 077; cp "$RENDERED" "$GLOBAL_CONFIG" )
  echo "rendered $GLOBAL_CONFIG from $CONFIG"
  config_changed=1
fi

# Only change config when it differs — changing a setting stops the server
current_host=$("$OPENCODE" service get hostname 2>/dev/null | tr -d '[:space:]' || true)
current_port=$("$OPENCODE" service get port 2>/dev/null | tr -d '[:space:]' || true)
current_pw=$("$OPENCODE" service get password 2>/dev/null | tr -d '[:space:]' || true)

if [[ "$current_host" != "$HOST" ]]; then
  echo "setting hostname: ${current_host:-<default>} -> $HOST (stops the service)"
  "$OPENCODE" service set hostname "$HOST"
fi
if [[ "$current_port" != "$PORT" ]]; then
  echo "setting port: ${current_port:-<default>} -> $PORT (stops the service)"
  "$OPENCODE" service set port "$PORT"
fi
if [[ "$current_pw" != "$PASSWORD" ]]; then
  echo "setting fixed password (stops the service)"
  "$OPENCODE" service set password "$PASSWORD"
fi

# Start the service if it is not already listening
if [[ "$ACTION" == restart || "$ACTION" == setkeys || "$config_changed" == 1 ]] && alive; then
  echo "restarting OpenCode background service..."
  "$OPENCODE" service restart
fi
if ! alive; then
  echo "starting OpenCode background service..."
  "$OPENCODE" service start
  for _ in $(seq 1 30); do
    alive && break
    sleep 1
  done
fi

if ! alive; then
  echo "error: service did not come up at $URL (see 'opencode service status')" >&2
  exit 1
fi

# URL-encode the password so special characters don't break the link
ENC_PW=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$PASSWORD")
LOGIN_URL="http://${USER}:${ENC_PW}@${CLIENT_HOST}:${PORT}/"

echo "OpenCode web interface: $URL"
echo "one-click login: $LOGIN_URL"
echo ""

if [[ "$ACTION" == setkeys ]]; then
  # Save the API keys on their aiserver rows in mediadb
  MEDIADB="${EME_SERVER:-http://localhost:8080/site}/mediadb"
  TT="X-Tokentype: signature"
  AUTH="X-Token: $("$SCRIPT_DIR/refreshtoken.sh" --signature)"

  # save_serverapikey <aiserver id> <key>
  save_serverapikey() {
    local id="$1" key="$2" status
    # PUT to an unknown id would create a row with a generated id, so confirm it exists first
    status="$(curl -sS -H "$TT" -H "$AUTH" "$MEDIADB/services/lists/data/aiserver/$id" | jq -r '.response.status // "error"')"
    if [[ "$status" != ok ]]; then
      echo "error: aiserver/$id not found in mediadb (status: $status); reset the aiserver data first" >&2
      exit 1
    fi
    status="$(curl -sS -H "$TT" -H "$AUTH" -H 'Content-Type: application/json' -X PUT \
      "$MEDIADB/services/lists/data/aiserver/$id" \
      -d "$(jq -cn --arg k "$key" '{serverapikey:$k}')" | jq -r '.response.status // "error"')"
    if [[ "$status" != ok ]]; then
      echo "error: saving serverapikey on aiserver/$id failed (status: $status)" >&2
      exit 1
    fi
    echo "saved serverapikey on aiserver/$id"
  }

  # opencode: Basic-auth key, base64 of user:password
  save_serverapikey opencode "$(printf '%s:%s' "$USER" "$PASSWORD" | base64 -w0)"
  # llamat: the raw llama server key (the same LOCAL_LLAMA_API_KEY opencode uses)
  save_serverapikey llamat "$LOCAL_LLAMA_API_KEY"
fi

[[ "$ACTION" == start ]] || exit 0

# Open the local browser (best effort — headless environments just get a warning)
if command -v xdg-open >/dev/null 2>&1; then
  xdg-open "$LOGIN_URL" >/dev/null 2>&1 || echo "warning: xdg-open failed, open $URL manually" >&2
elif command -v google-chrome >/dev/null 2>&1; then
  google-chrome "$LOGIN_URL" >/dev/null 2>&1 || echo "warning: google-chrome failed, open $URL manually" >&2
elif command -v firefox >/dev/null 2>&1; then
  firefox "$LOGIN_URL" >/dev/null 2>&1 || echo "warning: firefox failed, open $URL manually" >&2
else
  echo "no browser launcher found (xdg-open/chrome/firefox); open $URL manually" >&2
fi