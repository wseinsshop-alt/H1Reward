#!/usr/bin/env bash
# WorkingDirectory is the service's private data directory.
set -euo pipefail
# Ignore a stale marker after an interrupted SSH session.
if [[ -r /run/h1reward-manual ]] && read -r owner < /run/h1reward-manual &&
   [[ $owner =~ ^[1-9][0-9]*$ && -d /proc/$owner ]]; then
  app=$(dirname "$2")
  chrome=$("$1" -p 'require(process.argv[1]).chromium.executablePath()' "$app/node_modules/playwright")
  [[ -x "$chrome" ]] || { echo 'Chromium не найден. Повторите установку.' >&2; exit 1; }
  exec xvfb-run -n 109 -f "$PWD/Xauthority" -s "-screen 0 1280x900x24 -nolisten tcp" \
    bash -ec '
      "$@" &
      pid=$!
      for ((i=0; i<100; i++)); do
        kill -0 "$pid" 2>/dev/null || { wait "$pid" || true; exit 1; }
        if xwininfo -root -tree 2>/dev/null | grep -Ei "Chromium|Google[- ]Chrome" >/dev/null; then
          systemd-notify --ready
          wait "$pid"
          exit
        fi
        sleep 0.2
      done
      echo "Не появилось окно Chromium. Проверьте журнал службы." >&2
      kill "$pid" 2>/dev/null || true
      exit 1
    ' manual "$chrome" --user-data-dir="$PWD/browser-profile" --start-maximized https://my.h1cloud.pro/
fi
paired=false
if [[ -f /opt/rust404-promo/current/slot.cjs && -f browser-profile/Default/Preferences && ! -f login.enabled ]]; then
  paired=true
fi
if [[ ( -f eco.enabled || $paired == true ) ]]; then
  export REWARD_ECO=1
  exec "$@"
fi
export REWARD_ECO=0
exec xvfb-run -n 109 -f "$PWD/Xauthority" -s "-screen 0 1280x900x24 -nolisten tcp" "$@"
