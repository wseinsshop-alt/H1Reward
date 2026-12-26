#!/usr/bin/env bash
# WorkingDirectory is the service's private data directory.
set -euo pipefail
umask 077
if [[ -L Xauthority || ( -e Xauthority && ! -O Xauthority ) ]]; then
  rm -f -- Xauthority
fi
# Ignore a stale marker after an interrupted SSH session.
if [[ -r /run/h1reward-manual ]] && read -r owner < /run/h1reward-manual &&
   [[ $owner =~ ^[1-9][0-9]*$ && -d /proc/$owner ]]; then
  app=$(dirname "$2")
  chrome=$("$1" -p 'require(process.argv[1]).chromium.executablePath()' "$app/node_modules/playwright")
  [[ -x "$chrome" ]] || { echo 'Chromium не найден. Повторите установку.' >&2; exit 1; }
  exec xvfb-run -n 109 -f "$PWD/Xauthority" -s "-screen 0 1280x900x24 -nolisten tcp -noreset" \
    bash "$app/manual-display.sh" "$chrome" --user-data-dir="$PWD/browser-profile" \
    --disable-gpu --disable-dev-shm-usage --disk-cache-size=8388608 --start-maximized https://my.h1cloud.pro/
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
