# YouTube Automation Scripts

A collection of shell scripts for managing your YouTube account data, including removing likes, clearing playlists, and deleting comments in bulk.

## Prerequisites

- **Bash** (preferably version 4.0+)
- **curl** - for making HTTP requests
- **jq** - for JSON parsing
- **Google OAuth2 credentials** - You'll need to create a project in Google Cloud Console

### Setting up Google OAuth2

1. Go to [Google Cloud Console](https://console.cloud.google.com/)
2. Create a new project or select an existing one
3. Enable the YouTube Data API v3
4. Create OAuth2 credentials (Client ID and Client Secret)
5. Add `https://developers.google.com/oauthplayground` as a redirect URI
6. Get an authorization code from [OAuth2 Playground](https://developers.google.com/oauthplayground)

## Scripts Overview

### 1. `yt_unlike_all.sh` - Remove All Video Likes

Removes likes from all videos in your "Liked videos" playlist.

**Usage:**
```bash
# First time setup (with authorization code)
./yt_unlike_all.sh YOUR_AUTH_CODE

# Subsequent runs (will refresh token automatically)
./yt_unlike_all.sh
```

Edit the script to set your OAuth2 credentials: **Configuration:**
``` bash
CLIENT_ID="your_client_id_here"
CLIENT_SECRET="your_client_secret_here"
```
### 2. `unlike_all` - Clear Liked Videos Playlist
Alternative script that removes items from the "Liked videos" playlist rather than unliking them.
**Usage:**
# First time setup
./unlike_all YOUR_AUTH_CODE

# Subsequent runs
./unlike_all

Same as above - edit CLIENT_ID and CLIENT_SECRET in the script. **Configuration:**
### 3. - Delete All Your Comments `yt_nuke_my_comments.sh`
Deletes all your YouTube comments using data from Google Takeout.
**Usage:**
# Basic usage with ZIP file
./yt_nuke_my_comments.sh --takeout takeout.zip \
--auth-code YOUR_AUTH_CODE \
--client-id YOUR_CLIENT_ID \
--client-secret YOUR_CLIENT_SECRET

# With extracted directory
./yt_nuke_my_comments.sh --takeout ./Takeout \
--auth-code YOUR_AUTH_CODE \
--client-id YOUR_CLIENT_ID \
--client-secret YOUR_CLIENT_SECRET

# Dry run (test without deleting)
./yt_nuke_my_comments.sh --takeout takeout.zip \
--auth-code YOUR_AUTH_CODE \
--client-id YOUR_CLIENT_ID \
--client-secret YOUR_CLIENT_SECRET \
--dry-run

# Refresh token only
./yt_nuke_my_comments.sh --takeout takeout.zip --refresh-only

**Options:**
- `--takeout` - Path to Google Takeout ZIP file or extracted directory
- `--auth-code` - OAuth2 authorization code (required for first run)
- `--client-id` - Your Google OAuth2 client ID
- `--client-secret` - Your Google OAuth2 client secret
- `--redirect-uri` - Custom redirect URI (optional, defaults to OAuth2 Playground)
- `--dry-run` - Show what would be deleted without actually deleting
- `--keep-ids` - Keep the extracted comment IDs file after completion
- `--refresh-only` - Only refresh the access token, don't process comments

## Getting Google Takeout Data
For the comment deletion script, you need to export your YouTube data:
1. Go to [Google Takeout](https://takeout.google.com/)
2. Select "YouTube and YouTube Music"
3. Choose "Comments" in the data options
4. Export and download the archive
5. Use the downloaded ZIP file with `yt_nuke_my_comments.sh`

## Security Notes
- **Never commit your actual CLIENT_ID and CLIENT_SECRET to version control**
- The scripts save access tokens in - keep this file secure `.yt_tokens.json`
- Consider using environment variables for sensitive data:
``` bash
  export YT_CLIENT_ID="your_client_id"
  export YT_CLIENT_SECRET="your_client_secret"
```
## File Descriptions
- **`.yt_tokens.json`** - Automatically created file storing OAuth2 tokens
- **`my_comment_ids.txt`** - Temporary file with extracted comment IDs (deleted after use unless `--keep-ids` is used)

## Rate Limiting
The scripts include built-in delays to respect YouTube API rate limits:
- Default sleep between requests: 0.1 seconds
- You can adjust this by setting the `SLEEP_BETWEEN_REQ` environment variable

## Troubleshooting
### Common Issues
1. **"Failed to get tokens"**
    - Verify your CLIENT_ID and CLIENT_SECRET are correct
    - Make sure you've added the correct redirect URI in Google Cloud Console
    - Check that your authorization code hasn't expired

2. **"No refresh_token found"**
    - Run the script with an authorization code first
    - Delete and start over with a fresh auth code `.yt_tokens.json`

3. **"HTTP 403" or rate limit errors**
    - Increase the sleep time between requests
    - Check your API quotas in Google Cloud Console

4. **"No comment IDs extracted"**
    - Ensure your Takeout export includes comment data
    - Try extracting the ZIP file manually and using the directory path

## License
These scripts are provided as-is for educational and personal use. Use at your own risk and ensure compliance with YouTube's Terms of Service.
