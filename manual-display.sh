#!/usr/bin/env bash
# Keep one X server for the whole login, including Chromium restarts.
set -euo pipefail
ready=false
for attempt in 1 2 3; do
  "$@" &
  pid=$!
  visible=false
  for ((i=0; i<100; i++)); do
    kill -0 "$pid" 2>/dev/null || break
    if xwininfo -root -tree 2>/dev/null | grep -Ei "Chromium|Google[- ]Chrome" >/dev/null; then
      visible=true
      break
    fi
    sleep 0.2
  done
  if [[ $visible == true ]]; then
    if [[ $ready == false ]]; then
      systemd-notify --ready
      ready=true
    fi
  else
    echo "Не появилось окно Chromium (попытка $attempt)." >&2
    kill "$pid" 2>/dev/null || true
  fi
  code=0
  wait "$pid" || code=$?
  echo "Chromium завершился, код $code, запуск $attempt из 3." >&2
  if (( attempt < 3 )); then sleep 2; fi
done
echo "Не удалось удержать окно Chromium. Проверьте журнал h1reward." >&2
exit 1
