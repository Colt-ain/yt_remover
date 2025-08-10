#!/usr/bin/env bash
set -euo pipefail

REDIRECT_URI_DEFAULT="https://developers.google.com/oauthplayground"
TOKENS_FILE="${TOKENS_FILE:-.yt_tokens.json}"
ID_OUTPUT_FILE="${ID_OUTPUT_FILE:-my_comment_ids.txt}"
SLEEP_BETWEEN_REQ="${SLEEP_BETWEEN_REQ:-0.1}"

print_usage() {
  cat <<'EOF'
Usage:
  ./yt_nuke_my_comments.sh --takeout <ZIP_or_DIR> \
    [--auth-code AUTH_CODE --client-id CLIENT_ID --client-secret CLIENT_SECRET (--redirect-uri URI)] \
    [--dry-run] [--keep-ids] [--refresh-only]
EOF
}

err(){ echo "ERROR: $*" >&2; exit 1; }
info(){ echo "[*] $*"; }
ok(){ echo "[✓] $*"; }
warn(){ echo "[!] $*"; }

need_bin(){ command -v "$1" >/dev/null 2>&1 || err "missing dependency: $1"; }

# ---- args ----
TAKEOUT_SRC=""; AUTH_CODE=""; CLIENT_ID=""; CLIENT_SECRET="";
REDIRECT_URI="$REDIRECT_URI_DEFAULT"; DRY_RUN="false"; KEEP_IDS="false"; REFRESH_ONLY="false"

while [ $# -gt 0 ]; do
  case "$1" in
    --takeout) TAKEOUT_SRC="$2"; shift 2;;
    --auth-code) AUTH_CODE="$2"; shift 2;;
    --client-id) CLIENT_ID="$2"; shift 2;;
    --client-secret) CLIENT_SECRET="$2"; shift 2;;
    --redirect-uri) REDIRECT_URI="$2"; shift 2;;
    --dry-run) DRY_RUN="true"; shift;;
    --keep-ids) KEEP_IDS="true"; shift;;
    --refresh-only) REFRESH_ONLY="true"; shift;;
    -h|--help) print_usage; exit 0;;
    *) err "unknown arg: $1";;
  esac
done

[ -z "$TAKEOUT_SRC" ] && err "provide --takeout path to ZIP or directory"

# ---- deps ----
for b in curl jq grep sed sort mktemp; do need_bin "$b"; done
if [ -f "$TAKEOUT_SRC" ]; then
  command -v unzip >/dev/null 2>&1 || need_bin ditto
fi

# ---- tokens ----
tokens_load() {
  if [ -f "$TOKENS_FILE" ]; then
    ACCESS_TOKEN=$(jq -r '.access_token // empty' "$TOKENS_FILE")
    REFRESH_TOKEN=$(jq -r '.refresh_token // empty' "$TOKENS_FILE")
    ci=$(jq -r '.client_id // empty' "$TOKENS_FILE")
    cs=$(jq -r '.client_secret // empty' "$TOKENS_FILE")
    [ -z "${CLIENT_ID:-}" ] && CLIENT_ID="$ci"
    [ -z "${CLIENT_SECRET:-}" ] && CLIENT_SECRET="$cs"
  else
    ACCESS_TOKEN="${ACCESS_TOKEN:-}"
    REFRESH_TOKEN="${REFRESH_TOKEN:-}"
  fi
}

tokens_save() {
  jq -n --arg at "${ACCESS_TOKEN:-}" --arg rt "${REFRESH_TOKEN:-}" \
        --arg ci "${CLIENT_ID:-}"   --arg cs "${CLIENT_SECRET:-}" \
        '{access_token:$at, refresh_token:$rt, client_id:$ci, client_secret:$cs}' > "$TOKENS_FILE"
  ok "tokens saved to $TOKENS_FILE"
}

tokeninfo_scope_ok() {
  t="$1"
  s=$(curl -s "https://www.googleapis.com/oauth2/v3/tokeninfo?access_token=${t}" | jq -r '.scope // empty')
  case "$s" in
    *youtube.force-ssl*) return 0;;
    *) return 1;;
  esac
}

exchange_code_for_tokens() {
  [ -z "$AUTH_CODE" ] && err "no --auth-code"
  [ -z "$CLIENT_ID" ] || [ -z "$CLIENT_SECRET" ] && err "need --client-id/--client-secret"

  info "exchanging auth code -> tokens"
  RESP=$(curl -s -X POST "https://oauth2.googleapis.com/token" \
    -d code="$AUTH_CODE" \
    -d client_id="$CLIENT_ID" \
    -d client_secret="$CLIENT_SECRET" \
    -d redirect_uri="$REDIRECT_URI" \
    -d grant_type="authorization_code")

  ACCESS_TOKEN=$(echo "$RESP" | jq -r '.access_token // empty')
  REFRESH_TOKEN=$(echo "$RESP" | jq -r '.refresh_token // empty')
  [ -z "$ACCESS_TOKEN" ] && echo "$RESP" | jq . >&2 && err "failed to obtain access_token"
  ok "got access_token"
  [ -n "$REFRESH_TOKEN" ] && ok "got refresh_token" || warn "no refresh_token"
  tokens_save
}

refresh_access_token() {
  [ -z "${REFRESH_TOKEN:-}" ] && err "no refresh_token; run with --auth-code first"
  [ -z "$CLIENT_ID" ] || [ -z "$CLIENT_SECRET" ] && err "missing client creds"

  info "refreshing access_token"
  RESP=$(curl -s -X POST "https://oauth2.googleapis.com/token" \
    -d client_id="$CLIENT_ID" \
    -d client_secret="$CLIENT_SECRET" \
    -d refresh_token="$REFRESH_TOKEN" \
    -d grant_type="refresh_token")

  NEW_AT=$(echo "$RESP" | jq -r '.access_token // empty')
  [ -z "$NEW_AT" ] && echo "$RESP" | jq . >&2 && err "failed to refresh access_token"
  ACCESS_TOKEN="$NEW_AT"
  ok "access_token refreshed"
  tokens_save
}

ensure_access_token() {
  tokens_load
  if [ "$REFRESH_ONLY" = "true" ]; then refresh_access_token; return; fi
  if [ -n "${ACCESS_TOKEN:-}" ] && tokeninfo_scope_ok "$ACCESS_TOKEN"; then ok "existing access_token is valid with youtube.force-ssl"; return; fi
  if [ -n "${REFRESH_TOKEN:-}" ]; then refresh_access_token; return; fi
  exchange_code_for_tokens
}

# ---- takeout parse (JSON + CSV + любые файлы с lc=) ----
extract_comment_ids() {
  src="$1"
  workdir="$(mktemp -d)"
  cleanup(){ rm -rf "$workdir"; }
  trap cleanup EXIT

  if [ -d "$src" ]; then
    src_dir="$src"
  else
    info "unpacking ZIP → $workdir"
    if command -v unzip >/dev/null 2>&1; then
      unzip -qq "$src" -d "$workdir" || true
    fi
    if [ ! -d "$workdir/Takeout" ] && command -v ditto >/dev/null 2>&1; then
      ditto -x -k "$src" "$workdir" || true
    fi
    if [ -d "$workdir/Takeout" ]; then src_dir="$workdir/Takeout"; else src_dir="$workdir"; fi
  fi

  info "searching JSON/CSV/URLs under: $src_dir"
  tmp_ids="$(mktemp)"; : > "$tmp_ids"

  # 1) JSON: собрать все пути и пройтись циклом (без process substitution)
  json_list="$(mktemp)"; : > "$json_list"
  find "$src_dir" -type f -name '*.json' 2>/dev/null > "$json_list" || true
  if [ -s "$json_list" ]; then
    info "JSON found; extracting .commentId"
    while IFS= read -r f; do
      jq -r '..|.commentId? // empty' "$f" 2>/dev/null || true
    done < "$json_list" | grep -E '^[A-Za-z0-9_-]+$' >> "$tmp_ids" || true
  fi

  # 2) Любые lc=... из файлов
  grep -hoR --binary-files=text -E '[?&]lc=([A-Za-z0-9_-]{6,})' "$src_dir" 2>/dev/null \
    | sed -E 's/.*[?&]lc=([A-Za-z0-9_-]{6,}).*/\1/' >> "$tmp_ids" || true

  # 3) Эвристика Ug...
  grep -hoR --binary-files=text -E '\bUg[0-9A-Za-z_-]+' "$src_dir" 2>/dev/null >> "$tmp_ids" || true

  # 4) CSV: явная колонка comment_id
  csv_list="$(mktemp)"; : > "$csv_list"
  find "$src_dir" -type f -name '*.csv' 2>/dev/null > "$csv_list" || true
  if [ -s "$csv_list" ]; then
    while IFS= read -r f; do
      awk -F'[;,]' '
        BEGIN{IGNORECASE=1}
        NR==1{
          for(i=1;i<=NF;i++){
            gsub(/^[[:space:]]+|[[:space:]]+$/,"",$i);
            if(tolower($i)=="comment_id" || tolower($i)=="comment id") col=i
          }
          next
        }
        col>0 && $col!="" {print $col}
      ' "$f"
    done < "$csv_list" | grep -E '^[A-Za-z0-9_-]+$' >> "$tmp_ids" || true
  fi

  sort -u "$tmp_ids" -o "$ID_OUTPUT_FILE"
  total=$(wc -l < "$ID_OUTPUT_FILE" | tr -d ' ')
  [ "$total" -eq 0 ] && err "no comment IDs extracted (export may lack lc= links/IDs)"
  ok "extracted $total comment IDs → $ID_OUTPUT_FILE"
}

# ---- delete ----
delete_comments() {
  ids_file="$1"
  total=$(wc -l < "$ids_file" | tr -d ' ')
  info "deleting $total comments via YouTube Data API..."
  okc=0; failc=0
  while IFS= read -r CID; do
    [ -z "$CID" ] && continue
    if [ "$DRY_RUN" = "true" ]; then
      echo "DRY-RUN: would delete $CID"
      continue
    fi
    code=$(curl -s -o /dev/null -w "%{http_code}" \
      -X DELETE -H "Authorization: Bearer $ACCESS_TOKEN" \
      "https://www.googleapis.com/youtube/v3/comments?id=$CID")
    if [ "$code" = "204" ] || [ "$code" = "200" ]; then
      echo "✓ $CID"; okc=$((okc+1))
    else
      echo "✗ $CID  (HTTP $code)" >&2; failc=$((failc+1))
    fi
    sleep "$SLEEP_BETWEEN_REQ"
  done < "$ids_file"
  echo; ok "done. success: $okc, errors: $failc"
}

# ---- main ----
ensure_access_token
extract_comment_ids "$TAKEOUT_SRC"

if [ "$DRY_RUN" = "true" ]; then
  warn "dry-run mode: no deletions performed"
  exit 0
fi

delete_comments "$ID_OUTPUT_FILE"
[ "$KEEP_IDS" = "true" ] && info "kept IDs file: $ID_OUTPUT_FILE" || rm -f "$ID_OUTPUT_FILE"
