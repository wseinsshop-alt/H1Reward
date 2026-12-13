#!/usr/bin/env bash
# Run with bash from any directory. The preview must not contact a server.
set -euo pipefail
cd "$(dirname "$0")/.."
export NO_COLOR=1
bash -n install.sh
help=$(bash install.sh --help)
[[ $help == *--preview* ]]
preview=$(COLUMNS=80 bash install.sh --preview)
[[ $preview == *'ПРЕДПРОСМОТР'* && $preview == *'H1Reward'* ]]
[[ $preview == *'04/04'* && $preview == *'journalctl -u h1reward '* ]]
[[ $preview != *$'\033'* ]]
bash -n vnc-login.sh
[[ $preview == *'06:00  →  06:10  →  06:20'* && $preview == *'16081:127.0.0.1:6081'* ]]
compact=$(COLUMNS=28 bash install.sh --preview)
[[ $compact != *'█'* && $compact == *'H1Reward'* ]]
if bash install.sh --preview --invalid >/dev/null 2>&1; then exit 1; fi
echo 'H1Reward · проверка установщика пройдена'
