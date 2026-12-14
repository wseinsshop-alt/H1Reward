#!/usr/bin/env bash
set -euo pipefail
[[ $EUID == 0 && -d /opt/h1reward/current ]] || exit 1
systemctl is-active --quiet h1reward || exit 0
[[ ! -e /run/systemd/system/h1reward.service.d/90-test.conf && ! -e /var/lib/h1reward/login.enabled ]] || exit 0
exec 9>/run/h1reward-login.lock
flock -n 9 || exit 0
exec 8>/run/reward-update.lock
flock 8
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
git clone -q --depth=1 --branch main https://github.com/wseinsshop-alt/H1Reward.git "$tmp/src"
cd "$tmp/src"
rev=$(git rev-parse HEAD)
marker=/opt/h1reward/updated-revision
[[ ! -f $marker || $(cat "$marker") != "$rev" ]] || exit 0
bash -n install.sh
/opt/h1reward-node/bin/node --check index.cjs
printf '\n\n\nyes\n' | bash install.sh
echo "$rev" > "$marker"
