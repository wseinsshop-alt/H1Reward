#!/usr/bin/env bash
# Only simulated processes and temporary files. No privileges or network needed.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
supervisor="$PWD/manual-display.sh"
trap 'rm -rf -- "$tmp"' EXIT
export root="$tmp" PATH="$tmp:$PATH"
sed -e 's/\$EUID == 0/0 == 0/' -e 's@/run/h1reward-@$root/h1reward-@g' \
    -e 's@/var/lib/h1reward@$root@g' -e 's@/usr/share/novnc@$root@g' \
    -e 's@^  sleep 0.1@  :@' vnc-login.sh > "$tmp/login"
cd "$tmp"
touch vnc.html
echo screen > Xauthority
for tool in systemctl runuser x11vnc websockify flock install curl timeout; do
  cat > "$tool" <<'MOCK'
#!/usr/bin/env bash
case "${0##*/}" in
  install) mkdir -p "${!#}" ;;
  timeout|curl) [[ $fixture_case == xio ]] || exit 1 ;;
  systemctl)
    if [[ $1 == restart ]]; then
      if [[ -s $root/h1reward-manual ]]; then
        echo manual >> "$root/events"
        [[ $fixture_case != badstart ]] || exit 1
      else
        echo resumed >> "$root/events"
      fi
    fi ;;
  runuser)
    if [[ $* == *-storepasswd* ]]; then
      [[ $fixture_case != cancel ]] || exit 1
      echo dummy > "${!#}"
    elif [[ $fixture_case == xio && $* == *websockify* ]]; then
      exec sleep 15
    elif [[ $fixture_case == xio ]]; then
      if [[ -e $root/retry && ! -e $root/race ]]; then
        touch "$root/race"
        exit 1
      fi
      echo PORT=15911
      if [[ ! -e $root/retry ]]; then
        touch "$root/retry"
        sleep 1
        echo 'caught XIO error:'
      else
        sleep 1
      fi
      exit 1
    else
      exit 1
    fi ;;
esac
exit 0
MOCK
  chmod +x "$tool"
done
for fixture_case in cancel badstart badvnc; do
  export fixture_case
  for option in '' --manual --tiger; do
    : > events
    if bash login $option >output 2>&1; then exit 1; fi
    [[ ! -e h1reward-manual ]]
    if [[ $fixture_case == cancel ]]; then
      [[ ! -s events ]]
    else
      [[ $(cat events) == $'manual\nresumed' ]] || { cat output; exit 1; }
    fi
  done
done
echo 'Login lifecycle checks passed'
for option in '' --tiger; do
  rm -f retry race
  : > events
  if fixture_case=xio bash login $option >output 2>&1; then exit 1; fi
  [[ -e race ]] || exit 1
  grep -q 'Экран восстановлен' output || { cat output; exit 1; }
  [[ $(cat events) == $'manual\nresumed' ]]
done
echo 'XIO recovery checks passed'

cat > xwininfo <<'MOCK'
#!/bin/bash
echo Chromium
MOCK
cat > systemd-notify <<'MOCK'
#!/bin/bash
echo ready >> "$root/events"
MOCK
cat > browser <<'MOCK'
#!/bin/bash
echo browser >> "$root/events"
sleep 0.3
exit 19
MOCK
chmod +x browser xwininfo systemd-notify
: > events
if bash "$supervisor" "$tmp/browser" >output 2>&1; then exit 1; fi
[[ $(grep -c '^browser$' events) == 3 && $(grep -c '^ready$' events) == 1 ]]
[[ $(grep -c 'код 19' output) == 3 ]]
echo 'Browser restart checks passed'
