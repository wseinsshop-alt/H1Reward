#!/usr/bin/env bash
set -euo pipefail

[[ $EUID == 0 && -d /opt/h1reward/current ]] || exit 1
systemctl is-active --quiet h1reward || exit 0
[[ ! -e /run/systemd/system/h1reward.service.d/90-test.conf &&
   ! -f /var/lib/h1reward/login.enabled ]] || exit 0

# Do not replace the shared Chromium build while either project is in a manual login session.
exec 9>/run/h1reward-login.lock
flock -n 9 || exit 0
exec 10>/run/rust404promo-login.lock
flock -n 10 || exit 0
exec 8>/run/reward-update.lock
flock -n 8 || exit 0

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
git clone -q --depth=1 --branch main https://github.com/wseinsshop-alt/H1Reward.git "$tmp/src"
cd "$tmp/src"
rev=$(git rev-parse HEAD)
marker=/opt/h1reward/updated-revision
[[ ! -f $marker || $(cat "$marker") != "$rev" ]] || exit 0

for script in install.sh update.sh start.sh vnc-login.sh manual-display.sh; do
  bash -n "$script"
done
for script in index.cjs menu.cjs menu-service.cjs menu-plan.cjs schedule.cjs slot.cjs; do
  /opt/h1reward-node/bin/node --check "$script"
done

bash install.sh --yes
printf '%s\n' "$rev" > "$marker"
