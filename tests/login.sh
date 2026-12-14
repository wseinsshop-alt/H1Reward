#!/usr/bin/env bash
# Only simulated processes and temporary files. No privileges or network needed.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export root="$tmp" PATH="$tmp:$PATH"
sed -e 's/\$EUID == 0/0 == 0/' -e 's@/run/h1reward-@$root/h1reward-@g' \
    -e 's@/var/lib/h1reward@$root@g' -e 's@/usr/share/novnc@$root@g' \
    -e 's@^  sleep 0.1@  :@' vnc-login.sh > "$tmp/login"
cd "$tmp"
touch vnc.html
echo screen > Xauthority
for tool in systemctl runuser x11vnc websockify flock install curl; do
  cat > "$tool" <<'MOCK'
#!/usr/bin/env bash
case "${0##*/}" in
  install) mkdir -p "${!#}" ;;
  curl) exit 1 ;;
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
