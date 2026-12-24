#!/usr/bin/env bash
# Smoke test of a running server: a short answer and a long, repetitive one.
# Usage: ./test900.sh [http://host:port]   (API_KEY is read from the environment)
set -euo pipefail

URL=${1:-http://127.0.0.1:8080}
MODEL=${MODEL_NAME:-qwen3.8-flash-next-iq2_xs}

ask() {  # prompt max_tokens
    local body start out
    body=$(python3 -c 'import json,sys; print(json.dumps({"model":sys.argv[1],"messages":[{"role":"user","content":sys.argv[2]}],"max_tokens":int(sys.argv[3]),"temperature":0}))' "$MODEL" "$1" "$2")
    start=$(date +%s.%N)
    out=$(curl -sS --fail --max-time 600 "$URL/v1/chat/completions" \
        -H 'Content-Type: application/json' \
        ${API_KEY:+-H "Authorization: Bearer $API_KEY"} -d "$body")
    python3 -c '
import json, sys, time
r = json.loads(sys.argv[1]); c = r["choices"][0]
n = r["usage"]["completion_tokens"]; t = time.time() - float(sys.argv[2])
print(f"  tokens={n} time={t:.1f}s speed={n/t:.1f} tok/s finish={c['"'"'finish_reason'"'"']}")
print("  answer:", (c["message"].get("content") or "")[-200:].replace("\n", " "))
' "$out" "$start"
}

echo "== short (expected 391)"
ask "What is 17*23?" 2000
echo "== long, repetitive"
ask "Write a Python class with get and set methods for 10 fields, then repeat it with type hints." 4000
