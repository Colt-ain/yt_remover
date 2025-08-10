#!/usr/local/bin/bash
set -euo pipefail

CLIENT_ID="xxx"
CLIENT_SECRET="xxx"
REDIRECT_URI="https://developers.google.com/oauthplayground"
TOKENS_FILE=".yt_tokens.json"

# === Обмен authorization code на токены ===
exchange_auth_code() {
  local AUTH_CODE="$1"
  echo "[*] Exchanging authorization code for tokens..."
  TOKENS_JSON=$(curl -s \
    -d client_id="$CLIENT_ID" \
    -d client_secret="$CLIENT_SECRET" \
    -d code="$AUTH_CODE" \
    -d grant_type=authorization_code \
    -d redirect_uri="$REDIRECT_URI" \
    https://oauth2.googleapis.com/token)

  ACCESS_TOKEN=$(echo "$TOKENS_JSON" | jq -r '.access_token')
  REFRESH_TOKEN=$(echo "$TOKENS_JSON" | jq -r '.refresh_token')

  if [[ "$ACCESS_TOKEN" == "null" || "$REFRESH_TOKEN" == "null" ]]; then
    echo "[!] Failed to get tokens"
    echo "$TOKENS_JSON"
    exit 1
  fi

  echo "$TOKENS_JSON" > "$TOKENS_FILE"
  echo "[✓] Tokens saved to $TOKENS_FILE"
}

# === Обновление access_token через refresh_token ===
refresh_access_token() {
  REFRESH_TOKEN=$(jq -r '.refresh_token' "$TOKENS_FILE")
  if [[ -z "$REFRESH_TOKEN" || "$REFRESH_TOKEN" == "null" ]]; then
    echo "[!] No refresh_token found. Run script with authorization code first."
    exit 1
  fi

  echo "[*] Refreshing access token..."
  ACCESS_TOKEN=$(curl -s \
    -d client_id="$CLIENT_ID" \
    -d client_secret="$CLIENT_SECRET" \
    -d refresh_token="$REFRESH_TOKEN" \
    -d grant_type=refresh_token \
    https://oauth2.googleapis.com/token | jq -r '.access_token')

  if [[ "$ACCESS_TOKEN" == "null" || -z "$ACCESS_TOKEN" ]]; then
    echo "[!] Failed to refresh access token"
    exit 1
  fi

  jq --arg at "$ACCESS_TOKEN" '.access_token = $at' "$TOKENS_FILE" > "$TOKENS_FILE.tmp" && mv "$TOKENS_FILE.tmp" "$TOKENS_FILE"
  echo "[✓] Access token refreshed"
}

# === Получение ID элементов в плейлисте LL ===
get_playlist_items() {
  local pageToken=""
  local ids=()
  ACCESS_TOKEN=$(jq -r '.access_token' "$TOKENS_FILE")

  while :; do
    local url="https://www.googleapis.com/youtube/v3/playlistItems?part=id&maxResults=50&playlistId=LL&access_token=$ACCESS_TOKEN"
    [[ -n "$pageToken" ]] && url="$url&pageToken=$pageToken"

    local resp=$(curl -s "$url")
    local pids=$(echo "$resp" | jq -r '.items[].id')
    [[ -z "$pids" ]] && break
    ids+=($pids)

    pageToken=$(echo "$resp" | jq -r '.nextPageToken // empty')
    [[ -z "$pageToken" ]] && break
  done

  echo "${ids[@]}"
}

# === Удаление элемента из плейлиста ===
delete_playlist_item() {
  local pid="$1"
  ACCESS_TOKEN=$(jq -r '.access_token' "$TOKENS_FILE")
  curl -s -o /dev/null \
    -X DELETE \
    "https://www.googleapis.com/youtube/v3/playlistItems?id=$pid&access_token=$ACCESS_TOKEN"
  echo "Deleted from playlist: $pid"
}

# === Основная логика ===
if [[ $# -ge 1 ]]; then
  exchange_auth_code "$1"
else
  refresh_access_token
fi

playlist_ids=($(get_playlist_items))
echo "[*] Found ${#playlist_ids[@]} items in 'Liked videos' playlist."

for pid in "${playlist_ids[@]}"; do
  delete_playlist_item "$pid"
done

echo "[✓] Liked videos playlist cleared."
