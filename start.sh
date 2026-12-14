#!/usr/bin/env bash
# WorkingDirectory is the service's private data directory.
set -euo pipefail
if [[ -f /run/h1reward-manual ]]; then
  app=$(dirname "$2")
  chrome=$("$1" -p 'require(process.argv[1]).chromium.executablePath()' "$app/node_modules/playwright")
  [[ -x "$chrome" ]] || exit 1
  exec xvfb-run -n 109 -f "$PWD/Xauthority" -s "-screen 0 1280x900x24 -nolisten tcp" \
    bash -ec 'systemd-notify --ready; exec "$@"' manual "$chrome" \
    --user-data-dir="$PWD/browser-profile" --start-maximized https://my.h1cloud.pro/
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
