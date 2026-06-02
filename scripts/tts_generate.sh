#!/usr/bin/env bash
# kais-TTS-agent: Generate TTS audio via kais-gold-team API
# Usage: tts_generate.sh --text "你好世界" [--voice VOICE] [--speed SPEED] [--backend BACKEND] [--output FILE]
#
# Environment:
#   TTS_SSH_HOST   - SSH host (default: kai@192.168.71.166)
#   TTS_API_PORT   - API port on remote (default: 8002)
#   TTS_OUTPUT_DIR - Local output directory (default: /tmp/tts-output)

set -euo pipefail

SSH_HOST="${TTS_SSH_HOST:-kai@192.168.71.166}"
API_PORT="${TTS_API_PORT:-8002}"
OUTPUT_DIR="${TTS_OUTPUT_DIR:-/tmp/tts-output}"

# Defaults
TEXT=""
VOICE="zh-CN-XiaoxiaoNeural"
SPEED="1.0"
LANGUAGE="zh"
BACKEND="edge-tts"
PRIORITY="normal"
OUTPUT_FILE=""
MAX_POLL=60
POLL_INTERVAL=3

usage() {
    cat <<EOF
Usage: $(basename "$0") --text "TEXT" [OPTIONS]

Required:
  --text TEXT          Text to synthesize

Options:
  --voice VOICE        Voice name (default: zh-CN-XiaoxiaoNeural)
  --speed SPEED        Speech speed (default: 1.0)
  --language LANG      Language code (default: zh)
  --backend BACKEND    TTS backend: auto|cosyvoice|edge-tts (default: edge-tts)
  --priority PRI       Priority: normal|high|critical (default: normal)
  --output FILE        Output file path (default: auto in OUTPUT_DIR)
  --max-poll SECS      Max polling time in seconds (default: 180)
  -h, --help           Show this help

Examples:
  # Quick Chinese speech
  $(basename "$0") --text "你好世界"

  # English with different voice
  $(basename "$0") --text "Hello world" --voice en-US-JennyNeural --language en

  # Save to specific file
  $(basename "$0") --text "测试音频" --output /tmp/my_audio.ogg
EOF
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --text)     TEXT="$2"; shift 2 ;;
        --voice)    VOICE="$2"; shift 2 ;;
        --speed)    SPEED="$2"; shift 2 ;;
        --language) LANGUAGE="$2"; shift 2 ;;
        --backend)  BACKEND="$2"; shift 2 ;;
        --priority) PRIORITY="$2"; shift 2 ;;
        --output)   OUTPUT_FILE="$2"; shift 2 ;;
        --max-poll) MAX_POLL="$2"; shift 2 ;;
        -h|--help)  usage ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

if [[ -z "$TEXT" ]]; then
    echo "Error: --text is required" >&2
    exit 1
fi

TASK_ID="tts-$(date +%s)-$RANDOM"
mkdir -p "$OUTPUT_DIR"

# Step 1: Submit TTS task via SSH
PAYLOAD=$(cat <<EOF
{"task_id":"$TASK_ID","type":"tts","params":{"text":$(echo "$TEXT" | jq -Rs .),"voice":"$VOICE","speed":$SPEED,"language":"$LANGUAGE","backend":"$BACKEND"},"priority":"$PRIORITY"}
EOF
)

echo "[$TASK_ID] Submitting TTS task..."
echo "  Text: ${TEXT:0:50}$( [ ${#TEXT} -gt 50 ] && echo '...' )"
echo "  Voice: $VOICE | Backend: $BACKEND"

RESULT=$(ssh "$SSH_HOST" "curl -s -X POST http://127.0.0.1:$API_PORT/api/v1/tasks -H 'Content-Type: application/json' -d '$PAYLOAD'")

STATUS=$(echo "$RESULT" | jq -r '.status')
if [[ "$STATUS" == "null" || -z "$STATUS" ]]; then
    echo "Error: API request failed" >&2
    echo "$RESULT" >&2
    exit 1
fi

if [[ "$STATUS" == "failed" ]]; then
    echo "Error: Task failed immediately" >&2
    echo "$RESULT" | jq -r '.error' >&2
    exit 1
fi

echo "[$TASK_ID] Queued (position: $(echo "$RESULT" | jq -r '.queue_position'))"

# Step 2: Poll for completion
ELAPSED=0
while [[ $ELAPSED -lt $MAX_POLL ]]; do
    sleep "$POLL_INTERVAL"
    ELAPSED=$((ELAPSED + POLL_INTERVAL))

    RESULT=$(ssh "$SSH_HOST" "curl -s http://127.0.0.1:$API_PORT/api/v1/tasks/$TASK_ID")
    STATUS=$(echo "$RESULT" | jq -r '.status')
    PROGRESS=$(echo "$RESULT" | jq -r '.progress // 0')

    echo "[$TASK_ID] Status: $STATUS (${PROGRESS}%) [${ELAPSED}s]"

    case "$STATUS" in
        completed)
            break
            ;;
        failed)
            echo "Error: Task failed" >&2
            echo "$RESULT" | jq -r '.error' >&2
            exit 1
            ;;
        queued|running)
            # Check if stalled (running but no progress for too long)
            if [[ "$STATUS" == "running" && $ELAPSED -gt $((MAX_POLL / 2)) && "$PROGRESS" == "0.0" ]]; then
                echo "Warning: Task may be stalled" >&2
            fi
            ;;
    esac
done

if [[ "$STATUS" != "completed" ]]; then
    echo "Error: Timed out after ${MAX_POLL}s" >&2
    exit 1
fi

# Step 3: Extract remote file path and download
AUDIO_PATH=$(echo "$RESULT" | jq -r '.outputs.audio')
if [[ -z "$AUDIO_PATH" || "$AUDIO_PATH" == "null" ]]; then
    echo "Error: No audio output in response" >&2
    echo "$RESULT" >&2
    exit 1
fi

# Convert file:///mnt/agents/output/TASK_ID/voice.wav to remote path
REMOTE_PATH="${AUDIO_PATH#file://}"

# Determine output file
if [[ -z "$OUTPUT_FILE" ]]; then
    OUTPUT_FILE="$OUTPUT_DIR/${TASK_ID}.ogg"
fi

# Download wav first, then convert
WAV_FILE="$OUTPUT_DIR/${TASK_ID}.wav"
echo "[$TASK_ID] Downloading audio..."
scp -q "$SSH_HOST:$REMOTE_PATH" "$WAV_FILE"

# Step 4: Convert to ogg (Telegram voice message format)
EXT="${OUTPUT_FILE##*.}"
if [[ "$EXT" == "ogg" ]]; then
    ffmpeg -i "$WAV_FILE" -c:a libopus -b:a 64k -y "$OUTPUT_FILE" -loglevel error
    rm -f "$WAV_FILE"
elif [[ "$EXT" == "mp3" ]]; then
    ffmpeg -i "$WAV_FILE" -c:a libmp3lame -b:a 128k -y "$OUTPUT_FILE" -loglevel error
    rm -f "$WAV_FILE"
else
    # Keep wav as-is
    mv "$WAV_FILE" "$OUTPUT_FILE"
fi

FILE_SIZE=$(stat -c%s "$OUTPUT_FILE" 2>/dev/null || stat -f%z "$OUTPUT_FILE")
echo "[$TASK_ID] Done: $OUTPUT_FILE ($(numfmt --to=iec $FILE_SIZE))"

# Output result as JSON for programmatic use
jq -n \
    --arg task_id "$TASK_ID" \
    --arg output "$OUTPUT_FILE" \
    --arg size "$FILE_SIZE" \
    --arg backend "$BACKEND" \
    --arg voice "$VOICE" \
    --argjson inference_time "$(echo "$RESULT" | jq -r '.metadata.inference_time_sec // 0')" \
    '{task_id: $task_id, output: $output, size_bytes: ($size|tonumber), backend: $backend, voice: $voice, inference_time_sec: $inference_time}'
