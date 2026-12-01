#!/bin/bash
cd "$(dirname "$0")" || exit 1

while true; do
  node server.js
  CODE=$?
  if [ "$CODE" -eq 42 ]; then
    echo ""
    echo "[AUTO-UPDATE] 🔄 Merestart gateway ke versi terbaru..."
    sleep 2
  else
    echo ""
    echo "[GATEWAY] Berhenti (exit code: $CODE)."
    break
  fi
done
