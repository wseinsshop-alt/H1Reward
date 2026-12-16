#!/usr/bin/env bash
# Run with bash from any directory. The preview must not contact a server.
set -euo pipefail
cd "$(dirname "$0")/.."
export NO_COLOR=1 LC_ALL=C.UTF-8
bash -n install.sh
grep -Fq 'flock -w 900 7' install.sh
grep -Fq 'web_port=6081' vnc-login.sh
grep -Fq 'vnc_port=15911' vnc-login.sh
grep -Fq 'xvfb-run -n 109' start.sh
help=$(bash install.sh --help)
[[ $help == *--preview* ]]
preview=$(COLUMNS=80 bash install.sh --preview)
[[ $preview == *'ПРЕДПРОСМОТР'* && $preview == *'H1Reward'* ]]
[[ $preview == *'04/04'* && $preview == *'journalctl -u h1reward '* ]]
[[ $preview != *$'\033'* ]]
bash -n vnc-login.sh
bash -n start.sh
launcher="$PWD/start.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
(
  cd "$tmp"
  unset PROMO_TEST_MODE
  cat > xvfb-run <<'MOCK'
#!/bin/bash
echo "display=$REWARD_ECO"
MOCK
  chmod +x xvfb-run
  export PATH="$tmp:$PATH"
  [[ $(bash "$launcher" false) == display=0 ]]
  touch eco.enabled
  [[ $(bash "$launcher" bash -c 'echo "$REWARD_ECO"') == 1 ]]
)
[[ $preview == *'06:00  →  06:10  →  06:20'* && $preview == *'16081:127.0.0.1:6081'* ]]
compact=$(COLUMNS=28 bash install.sh --preview)
[[ $compact != *'█'* && $compact == *'H1Reward'* ]]
if bash install.sh --preview --invalid >/dev/null 2>&1; then exit 1; fi
[[ $preview == *'План установки'* && $preview == *'│'* && $preview != *'запущен'* ]]
[[ $compact == *'04/04'* && $compact != *'│'* ]]
# Keep copyable shell commands on one line even when the terminal wraps them.
while IFS= read -r line; do
  [[ $line == '  sudo '* || $line == '  ssh '* || ${#line} -le 28 ]]
done <<<"$compact"
echo 'H1Reward · проверка установщика пройдена'
