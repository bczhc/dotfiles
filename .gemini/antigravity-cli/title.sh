#!/usr/bin/env bash
set -euo pipefail

DATA=$(cat)

mapfile -t FIELDS < <(printf '%s' "$DATA" | jq -rs '
  (.[0] // {}) |
  (.agent_state // "idle") as $state |
  (if (.tool_confirmation_pending // false) then "1" else "0" end) as $confirm |
  (.workspace.current_dir // .cwd // "") as $cwd |
  (if ($cwd | length) == 0 then "unknown"
   else ($cwd | sub("/+$"; "") | if . == "" then "/" else (split("/") | last) end)
   end) as $ws |
  ((.conversation_title // "") | gsub("[\\r\\n\\t]+"; " ") | gsub("  +"; " ") | sub("^ +"; "") | sub(" +$"; "")) as $conv |
  (.transcript_path // "") as $transcript |
  (.conversation_id // .session_id // "") as $cid |
  [$state, $confirm, $ws, $conv, $transcript, $cid] | .[]
' 2>/dev/null) || { echo "🤖 agy"; exit 0; }

STATE="${FIELDS[0]:-idle}"
CONFIRM="${FIELDS[1]:-0}"
WS="${FIELDS[2]:-unknown}"
CONV="${FIELDS[3]:-}"
TRANSCRIPT="${FIELDS[4]:-}"
CID="${FIELDS[5]:-}"

if [[ ( -z "$TRANSCRIPT" || ! -r "$TRANSCRIPT" ) && -n "$CID" ]]; then
  TRANSCRIPT="$HOME/.gemini/antigravity-cli/brain/$CID/.system_generated/logs/transcript.jsonl"
fi

get_transcript_prompt() {
  local mode="${1:-last}"
  [[ -n "$TRANSCRIPT" && -r "$TRANSCRIPT" ]] || return 0
  if [[ "$mode" == "first" ]]; then
    head -n 10 "$TRANSCRIPT" 2>/dev/null || true
  else
    grep -F '"USER_INPUT"' "$TRANSCRIPT" 2>/dev/null || true
  fi | jq -Rs -r --arg mode "$mode" '
    split("\n") |
    map(
      fromjson? |
      select(type == "object" and .type == "USER_INPUT") |
      (.content // "") |
      (try (capture("<USER_REQUEST>(?<req>(?:.|\\n)*?)</USER_REQUEST>").req) catch .) |
      gsub("[\\r\\n\\t]+"; " ") |
      gsub("  +"; " ") |
      sub("^ +"; "") |
      sub(" +$"; "") |
      select(length > 0)
    ) |
    (if $mode == "first" then first else last end) // empty |
    if length > 100 then (.[0:99] | sub(" +$"; "")) + "…" else . end
  ' 2>/dev/null || true
}

get_history_prompt() {
  local max_age_ms="${1:-0}"
  local hist="$HOME/.gemini/antigravity-cli/history.jsonl"
  [[ -n "$CID" && -r "$hist" ]] || return 0
  local now_ms=0
  if (( max_age_ms > 0 )); then
    now_ms=$(date +%s%3N 2>/dev/null || echo 0)
  fi
  (grep -F "\"$CID\"" "$hist" 2>/dev/null || true) | jq -Rs -r \
    --arg cid "$CID" \
    --argjson now_ms "$now_ms" \
    --argjson max_age "$max_age_ms" '
    split("\n") |
    map(fromjson? | select(type == "object" and .conversationId == $cid)) |
    if $max_age > 0 then
      (last // empty) |
      select((.type // "") != "slash_command") |
      select($now_ms > 0 and (.timestamp // 0) > 0 and ($now_ms - .timestamp) <= $max_age and ($now_ms - .timestamp) >= -5000)
    else
      map(select((.type // "") != "slash_command")) |
      last // empty
    end |
    (.display // "") |
    gsub("[\\r\\n\\t]+"; " ") |
    gsub("  +"; " ") |
    sub("^ +"; "") |
    sub(" +$"; "") |
    select(length > 0) |
    if length > 100 then (.[0:99] | sub(" +$"; "")) + "…" else . end
  ' 2>/dev/null || true
}

get_summary_title() {
  local db="$HOME/.gemini/antigravity-cli/conversation_summaries.db"
  [[ -n "$CID" && -r "$db" && "$CID" =~ ^[a-zA-Z0-9_-]+$ ]] || return 0
  command -v sqlite3 >/dev/null 2>&1 || return 0
  sqlite3 -init /dev/null -readonly -batch -noheader -cmd ".timeout 200" "$db" \
    "SELECT COALESCE(NULLIF(title, ''), preview) FROM conversation_summaries WHERE conversation_id = '$CID' LIMIT 1;" 2>/dev/null | \
    jq -Rs -r '
      gsub("[\\r\\n\\t]+"; " ") |
      gsub("  +"; " ") |
      sub("^ +"; "") |
      sub(" +$"; "") |
      select(length > 0) |
      if length > 100 then (.[0:99] | sub(" +$"; "")) + "…" else . end
    ' 2>/dev/null || true
}

DISPLAY_TEXT=""
if [[ "$CONFIRM" == "1" || ( "$STATE" != "idle" && "$STATE" != "initializing" && "$STATE" != "authenticating" ) ]]; then
  DISPLAY_TEXT=$(get_history_prompt 3000)
  if [[ -z "$DISPLAY_TEXT" ]]; then
    DISPLAY_TEXT=$(get_transcript_prompt last)
  fi
  if [[ -z "$DISPLAY_TEXT" ]]; then
    DISPLAY_TEXT=$(get_history_prompt 0)
  fi
fi

if [[ -z "$DISPLAY_TEXT" ]]; then
  DISPLAY_TEXT="$CONV"
fi

if [[ -z "$DISPLAY_TEXT" ]]; then
  DISPLAY_TEXT=$(get_summary_title)
fi

if [[ -z "$DISPLAY_TEXT" ]]; then
  DISPLAY_TEXT=$(get_transcript_prompt first)
fi

if [[ "$CONFIRM" == "1" ]]; then
  EMOJI="🔔"
  LABEL="confirm"
else
  LABEL="$STATE"
  case "$STATE" in
    initializing)   EMOJI="🚀" ;;
    authenticating) EMOJI="🔑" ;;
    idle)           EMOJI="😴" ;;
    thinking)       EMOJI="🤔" ;;
    working)        EMOJI="🤔" ;;
    tool_use)       EMOJI="🛠️" ;;
    reviewing)      EMOJI="👀" ;;
    error)          EMOJI="❌" ;;
    *)              EMOJI="🤖" ;;
  esac
fi

if [[ -n "$DISPLAY_TEXT" ]]; then
  printf '%s agy: %s | %s\n' "$EMOJI" "$DISPLAY_TEXT" "$WS"
else
  printf '%s agy: %s | %s\n' "$EMOJI" "$LABEL" "$WS"
fi
