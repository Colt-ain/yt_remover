#!/usr/local/bin/bash
set -euo pipefail

CLIENT_ID="xxx"
CLIENT_SECRET="xxx"
REDIRECT_URI="https://developers.google.com/oauthplayground"
TOKENS_FILE=".yt_tokens.json"

# === Функция обновления токена ===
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

# === Функция обмена authorization code на токены ===
exchange_auth_code() {
  AUTH_CODE="$1"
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

# === Получаем все лайкнутые видео ===
get_liked_videos() {
  local pageToken=""
  local video_ids=()

  ACCESS_TOKEN=$(jq -r '.access_token' "$TOKENS_FILE")

  while :; do
    local url="https://www.googleapis.com/youtube/v3/playlistItems?part=contentDetails&maxResults=50&playlistId=LL&access_token=$ACCESS_TOKEN"
    [[ -n "$pageToken" ]] && url="$url&pageToken=$pageToken"

    local resp=$(curl -s "$url")
    local ids=$(echo "$resp" | jq -r '.items[].contentDetails.videoId')
    [[ -z "$ids" ]] && break
    video_ids+=($ids)

    pageToken=$(echo "$resp" | jq -r '.nextPageToken // empty')
    [[ -z "$pageToken" ]] && break
  done

  echo "${video_ids[@]}"
}

# === Снимаем лайк ===
unlike_video() {
  local vid="$1"
  ACCESS_TOKEN=$(jq -r '.access_token' "$TOKENS_FILE")

  # Выполняем запрос и сохраняем HTTP код
  local http_code
  http_code=$(curl -s -o /dev/null -w "%{http_code}" \
    -X POST \
    "https://www.googleapis.com/youtube/v3/videos/rate?id=$vid&rating=none&access_token=$ACCESS_TOKEN")

  if [[ "$http_code" == "204" ]]; then
    echo "[✓] Unliked video: $vid"
  else
    echo "[✗] Failed to unlike video: $vid (HTTP $http_code)"
  fi
}

# === Логика запуска ===
if [[ $# -ge 1 ]]; then
  exchange_auth_code "$1"
else
  refresh_access_token
fi

video_ids=($(get_liked_videos))
echo "[*] Found ${#video_ids[@]} liked videos."

for vid in "${video_ids[@]}"; do
  unlike_video "$vid"
done

echo "[✓] All likes removed."
