#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

service=h1reward
data_dir=/var/lib/h1reward
auth_file="$data_dir/Xauthority"
web_root=/usr/share/novnc
web_port=6081
vnc_port=15911
accent='' second='' bold='' red='' reset=''
if [[ -t 1 && -t 2 && ${TERM:-dumb} != dumb && ! -v NO_COLOR ]]; then
  accent=$'\033[1;34m' second=$'\033[1;36m'
  if [[ $TERM == *256color* || ${COLORTERM:-} == truecolor ]]; then
    accent=$'\033[38;5;111m' second=$'\033[38;5;87m'
  fi
  bold=$'\033[1m' red=$'\033[1;31m' reset=$'\033[0m'
fi

section() {
  printf '\n  %s◆%s  %s%s%s\n\n' "$accent" "$reset" "$bold" "$1" "$reset"
}

fail() {
  {
    printf '\n  %s×  Ошибка%s\n' "$red" "$reset"
    printf '  %s\n' "$@"
    printf '\n'
  } >&2
  exit 1
}

tiger=false
mode='Ручной вход через SSH'
usage='Использование: sudo bash vnc-login.sh [--manual] [--tiger]'
for arg in "$@"; do
  case "$arg" in
    --manual) ;; # Kept for older instructions.
    --tiger) tiger=true; mode='Ручной вход через TigerVNC' ;;
    --help|-h) printf '%s\n' "$usage"; exit 0 ;;
    *) fail "$usage" ;;
  esac
done

section 'H1Reward · Вход в H1Cloud'
printf '  %s\n' "$mode"

[[ $EUID == 0 ]] || fail 'Запустите помощник через sudo bash.'
command -v x11vnc >/dev/null || fail 'Запустите install.sh, чтобы установить x11vnc.'
if [[ $tiger == false ]] && { ! command -v websockify >/dev/null || [[ ! -r $web_root/vnc.html ]]; }; then
  fail 'Сначала обновите H1Reward и запустите install.sh, чтобы установить noVNC.'
fi

umask 077
exec 9>/run/h1reward-login.lock
flock -n 9 || fail 'Сеанс входа уже запущен.'
systemctl is-active --quiet h1reward || fail 'Сначала запустите службу.'
manual_started=false
session_dir="$(mktemp -d)"
vnc_pid=''
web_pid=''
# Called indirectly by the EXIT trap.
# shellcheck disable=SC2329
cleanup() {
  local pid
  for pid in "$web_pid" "$vnc_pid"; do
    if [[ -n $pid ]]; then
      kill "$pid" 2>/dev/null || true
    fi
  done
  for pid in "$web_pid" "$vnc_pid"; do
    if [[ -n $pid ]]; then
      wait "$pid" 2>/dev/null || true
    fi
  done
  if [[ $manual_started == true ]]; then
    rm -f /run/h1reward-manual
    systemctl restart h1reward || printf '%s\n' 'Проверьте журнал h1reward.' >&2
  fi
  rm -rf -- "$session_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

chmod 0711 "$session_dir"
install -d -m 0700 -o "$service" "$session_dir/auth"
password_file="$session_dir/auth/passwd"
vnc_log="$session_dir/x11vnc.log"
web_log="$session_dir/websockify.log"

section '1/3 · Временный пароль'
printf '  %s\n' 'Придумайте пароль из 8 латинских букв и цифр.' \
  'Введите его дважды. На вопрос Write password нажмите Enter.'
runuser -u "$service" -- x11vnc -storepasswd "$password_file" || fail 'Временный пароль не создан.'
[[ -s $password_file ]] || fail 'Временный пароль не создан.'

section '2/3 · Запуск подключения'
printf '  %s\n' 'Дождитесь сообщения «Подключение готово».'
# Only pause the scheduler once the temporary password is ready.
manual_started=true
printf '%s\n' "$$" > /run/h1reward-manual
chmod 0644 /run/h1reward-manual
systemctl restart h1reward || fail 'Не удалось запустить Chromium. Проверьте journalctl -u h1reward.'
[[ -s $auth_file ]] || fail 'Xvfb не подготовил экран. Проверьте journalctl -u h1reward.'
start_vnc() {
  : >"$vnc_log"
  runuser -u "$service" -- x11vnc -norc -display :109 -auth "$auth_file" \
    -localhost -listen 127.0.0.1 -no6 -rfbport "$vnc_port" -rfbauth "$password_file" \
    -forever -noshm >"$vnc_log" 2>&1 9>&- &
  vnc_pid=$!
  pids=("$vnc_pid")
  if [[ -n $web_pid ]]; then pids+=("$web_pid"); fi
}

logs=("$vnc_log")
if [[ $tiger == false ]]; then
  runuser -u "$service" -- websockify --web="$web_root" \
    "127.0.0.1:$web_port" "127.0.0.1:$vnc_port" >"$web_log" 2>&1 9>&- &
  web_pid=$!
  logs+=("$web_log")
fi

start_vnc
ready=false
for ((i = 0; i < 50; i++)); do
  for pid in "${pids[@]}"; do
    kill -0 "$pid" 2>/dev/null || break 2
  done
  if grep -Fqx "PORT=$vnc_port" "$vnc_log" &&
     { [[ $tiger == true ]] ||
       curl --noproxy '*' -fsS --max-time 1 -o /dev/null "http://127.0.0.1:$web_port/vnc.html" 2>/dev/null; }; then
    ready=true
    break
  fi
  sleep 0.1
done
if [[ $ready == false ]]; then
  tail -n 8 "${logs[@]}" >&2
  fail 'Не удалось открыть сеанс входа. Проверьте сообщения выше.'
fi

section '3/3 · Подключение готово'
if [[ $tiger == true ]]; then
  printf '  В TigerVNC на своём компьютере введите адрес с двумя двоеточиями\n\n'
  printf '    %s127.0.0.1::15910%s\n' "$second" "$reset"
else
  printf '  Откройте адрес в браузере на своём компьютере\n\n'
  printf '    %shttp://127.0.0.1:16081/vnc.html?autoconnect=1&resize=scale%s\n' "$second" "$reset"
fi
printf '\n  %s\n' 'Для подключения используйте временный пароль. Оставьте окно SSH открытым.' \
  'После входа в H1Cloud закройте просмотр и нажмите здесь Ctrl+C.'
printf '\n'

# x11vnc exits on a broken X connection. Keep SSH and the loopback proxy
# alive while systemd recreates the display. Never reuse an old X cookie.
for retry in 1 2 3; do
  wait -n "${pids[@]}" || true
  if [[ -n $web_pid ]] && ! kill -0 "$web_pid" 2>/dev/null; then break; fi
  if (( retry == 3 )) || ! grep -qi 'XIO error' "$vnc_log"; then break; fi
  echo 'Пропала связь с экраном. Восстанавливаю подключение…'
  restored=false
  for ((i=0; i<45; i++)); do
    if systemctl is-active --quiet h1reward &&
       timeout 2 runuser -u "$service" -- env DISPLAY=:109 XAUTHORITY="$auth_file" \
         xwininfo -root >/dev/null 2>&1; then
      start_vnc
      for ((step=0; step<50; step++)); do
        kill -0 "$vnc_pid" 2>/dev/null || break
        if grep -Fqx "PORT=$vnc_port" "$vnc_log"; then
          restored=true
          break
        fi
        sleep 0.1
      done
      if [[ $restored == true ]]; then break; fi
      # Retry if X disappeared between the probe and x11vnc startup.
      if kill -0 "$vnc_pid" 2>/dev/null; then break; fi
      wait "$vnc_pid" 2>/dev/null || true
    fi
    sleep 1
  done
  if [[ $restored != true ]]; then break; fi
  echo 'Экран восстановлен. Подключитесь по тому же адресу с тем же временным паролем.'
done
tail -n 8 "${logs[@]}" >&2
fail 'Сеанс прерван. Для диагностики на VPS выполните sudo journalctl -u h1reward -n 60 --no-pager.'
