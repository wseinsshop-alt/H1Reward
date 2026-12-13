#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

service=h1reward
data_dir=/var/lib/h1reward
node_dir=/opt/h1reward-node
app_dir=/opt/h1reward
unit_path="/etc/systemd/system/$service.service"
source_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

rule='────────────────────────────────────────────────────────'
accent='' bold='' green='' red='' reset=''
if [[ -t 1 && -t 2 && ${TERM:-dumb} != dumb && ! -v NO_COLOR ]]; then
  accent=$'\033[1;36m'
  bold=$'\033[1m'
  green=$'\033[1;32m'
  red=$'\033[1;31m'
  reset=$'\033[0m'
fi

fail() {
  printf '\n%sОшибка установки%s\n  %s\n' "$red" "$reset" "$1" >&2
  exit 1
}

section() {
  printf '\n%s%s%s\n  %s%s%s\n%s%s%s\n\n' \
    "$accent" "$rule" "$reset" "$bold" "$1" "$reset" "$accent" "$rule" "$reset"
}

stage() {
  section "$1/4 · $2"
}

done_message() {
  printf '\n  %s[OK]%s %s\n' "$green" "$reset" "$1"
}

banner() {
  printf '\n%s%s\n' "$accent" "$rule"
  cat <<'BANNER'
       _   _   _     ____                         _
      | | | | / |   |  _ \ _____      ____ _ _ __| |
      | |_| | | |   | |_) / _ \ \ /\ / / _' | '__| |
      |  _  | | |   |  _ <  __/\ V  V / (_| | |  | |
      |_| |_| |_|   |_| \_\___| \_/\_/ \__,_|_|  |_|
BANNER
  printf '%s\n  %sH1Reward%s · Установка на VPS\n%s%s%s\n' \
    "$reset" "$bold" "$reset" "$accent" "$rule" "$reset"
}

prompt() {
  local answer
  printf '  %s [%s] > ' "$1" "$2" >&2
  IFS= read -r answer || fail 'Ввод прерван.'
  answer="${answer%$'\r'}"
  answer="${answer:-$2}"
  if [[ ! -t 0 ]]; then
    printf '%s\n' "$answer" >&2
  fi
  printf '%s' "$answer"
}

schedule_summary() {
  printf '  Первый старт    %s\n  Часовой пояс    %s\n  Период          24 ч + %s мин.\n' "$time" "$zone" "$shift_min"
  for i in 0 1 2; do
    TZ="$zone" date -d "@$((anchor+i*(86400+60*shift_min)))" '+    → %d.%m.%Y  %H:%M %Z'
  done
}

case "$#:$*" in
  0:) ;;
  1:--help|1:-h) echo 'sudo bash install.sh — установка или изменение расписания H1Reward'; exit 0 ;;
  *) exit 2 ;;
esac

[[ $EUID == 0 ]] || fail 'Запусти установщик через sudo bash install.sh.'
[[ -f /etc/os-release && -d /run/systemd/system ]] ||
  fail 'Требуется Ubuntu с работающим systemd.'
# shellcheck source=/etc/os-release
. /etc/os-release
case "${ID:-} ${VERSION_ID:-}" in
  'ubuntu 22.04'|'ubuntu 24.04') ;;
  *) fail 'Установщик поддерживает Ubuntu 22.04 и 24.04.' ;;
esac

case "$(uname -m)" in
  x86_64) node_arch=x64 ;;
  aarch64) node_arch=arm64 ;;
  *) fail 'Поддерживаются процессоры x86_64 и aarch64.' ;;
esac

app_files=(index.cjs schedule.cjs package.json package-lock.json vnc-login.sh)
for file in "${app_files[@]}"; do
  [[ -f "$source_dir/$file" ]] || fail "В каталоге проекта нет $file."
done

saved_setting() {
  local value=''
  if [[ -f $unit_path ]]; then
    value="$(sed -n "s/^Environment=$1=//p" "$unit_path" | tail -n 1)"
  fi
  printf '%s' "${value:-$2}"
}

saved_hour="$(saved_setting H1_HOUR 06)"
saved_minute="$(saved_setting H1_MINUTE 00)"
default_time=06:00
if [[ $saved_hour =~ ^([01][0-9]|2[0-3])$ && $saved_minute =~ ^[0-5][0-9]$ ]]; then
  default_time="$saved_hour:$saved_minute"
fi

valid_zone() {
  [[ $1 =~ ^[A-Za-z][A-Za-z0-9_+/-]*$ && $1 != posix/* && $1 != right/* &&
     $1 != localtime && $1 != posixrules ]] &&
    { [[ ! -d /usr/share/zoneinfo ]] ||
      { [[ -f "/usr/share/zoneinfo/$1" ]] && [[ $(head -c 4 "/usr/share/zoneinfo/$1") == TZif ]]; }; }
}

default_zone="$(saved_setting H1_TIME_ZONE Europe/Moscow)"
valid_zone "$default_zone" || default_zone=Europe/Moscow
default_shift="$(saved_setting H1_SHIFT 10)"

banner
section 'Настройка расписания'
printf '  Enter оставляет значение в квадратных скобках.\n\n'
while true; do
  time="$(prompt 'Время старта (ЧЧ:ММ)' "$default_time")" || exit 1
  if [[ $time =~ ^([01][0-9]|2[0-3]):([0-5][0-9])$ ]]; then
    hour="${BASH_REMATCH[1]}"
    minute="${BASH_REMATCH[2]}"
    break
  fi
  printf '    Введи время от 00:00 до 23:59.\n' >&2
done

while true; do
  zone="$(prompt 'Часовой пояс' "$default_zone")" || exit 1
  if valid_zone "$zone"; then
    break
  fi
  printf '    Часовой пояс не найден. Примеры: Europe/Moscow, Etc/UTC.\n' >&2
done

while true; do
  shift_min="$(prompt 'Сдвиг после каждых 24 часов (мин.)' "$default_shift")" || exit 1
  if [[ $shift_min =~ ^(0|[1-9][0-9]{0,3})$ ]] && (( shift_min < 1440 )); then break; fi
  printf '    Введи целое число от 0 до 1439.\n' >&2
done

anchor="$(saved_setting H1_ANCHOR 0)"
now=$(date +%s)
if [[ ! $anchor =~ ^[1-9][0-9]*$ || $time != "$default_time" || $zone != "$default_zone" || $shift_min != "$default_shift" ]]; then
  anchor=$(TZ="$zone" date -d "today $time" +%s) || fail 'Недопустимое местное время.'
  if (( anchor < now )); then anchor=$(TZ="$zone" date -d "tomorrow $time" +%s); fi
else
  period=$((86400+60*shift_min))
  if (( anchor < now )); then anchor=$((anchor+(now-anchor)/period*period)); fi
  if (( now-anchor >= 7200 )); then anchor=$((anchor+period)); fi
fi
section 'Расписание · три ближайших запуска'
schedule_summary
if [[ -f "$unit_path" ]]; then
  printf '\n  Служба перезапустится с текущим профилем браузера.\n'
fi
printf '\n'
answer="$(prompt 'Установить и запустить? (да / yes)' 'нет')" || exit 1
case "${answer,,}" in
  y|yes|д|да) ;;
  *) printf '\n  Установка отменена.\n'; exit 0 ;;
esac

exec 9>/run/h1reward-install.lock
flock -n 9 || fail 'Другой экземпляр установщика уже запущен.'

# Keep package prompts from interrupting an SSH install or restarting sshd.
stage 1 'Установка системных пакетов'
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
apt-get update || fail 'Не удалось обновить список пакетов Ubuntu.'
apt-get install -y util-linux ca-certificates curl xz-utils tzdata xvfb xauth x11vnc novnc websockify ||
  fail 'Не удалось установить системные пакеты. Подробности выше.'
done_message 'Системные пакеты готовы.'

downloads="$(mktemp -d)"
release=''
keep_release=false
cleanup() {
  rm -rf -- "$downloads"
  if [[ -n $release && $keep_release == false ]]; then
    rm -rf -- "$release"
  fi
}
trap cleanup EXIT

stage 2 'Подготовка Node.js 22'
node="$node_dir/bin/node"
if [[ ! -x $node || $("$node" --version) != v22.* ]]; then
  node_url=https://nodejs.org/dist/latest-v22.x
  curl -fsSLo "$downloads/SHASUMS256.txt" "$node_url/SHASUMS256.txt"
  archive="$(awk -v arch="$node_arch" '
    $2 ~ ("^node-v22[.][0-9]+[.][0-9]+-linux-" arch "[.]tar[.]xz$") { print $2; exit }
  ' "$downloads/SHASUMS256.txt")"
  [[ -n $archive ]] || fail 'Не удалось найти архив Node.js 22.'
  curl -fsSLo "$downloads/$archive" "$node_url/$archive"
  (
    cd -- "$downloads"
    awk -v file="$archive" '$2 == file' SHASUMS256.txt | sha256sum -c -
  )
  install -d -m 0755 "$node_dir"
  tar -xJf "$downloads/$archive" --strip-components=1 -C "$node_dir"
fi
export PATH="$node_dir/bin:$PATH"

"$node" -e 'new Intl.DateTimeFormat("en", { timeZone: process.argv[1] })' "$zone" ||
  fail 'Node.js не распознал выбранный часовой пояс.'

if ! id "$service" >/dev/null 2>&1; then
  useradd --system --create-home --home-dir "$data_dir" --shell /usr/sbin/nologin "$service"
fi
install -d -m 0700 -o "$service" -g "$(id -gn "$service")" "$data_dir"
done_message "Node.js $("$node" --version) готов."

stage 3 'Установка приложения и Chromium'
install -d -m 0755 "$app_dir/releases"
release="$(mktemp -d "$app_dir/releases/release.XXXXXXXX")"
chmod 0755 "$release"
for file in "${app_files[@]}"; do
  install -m 0644 "$source_dir/$file" "$release/$file"
done
(
  cd -- "$release" && npm ci --ignore-scripts --no-audit --no-fund
) || fail 'Не удалось установить зависимости приложения.'
playwright_cli="$release/node_modules/playwright/cli.js"
"$node" "$playwright_cli" install-deps chromium || fail 'Не удалось установить пакеты для Chromium.'
runuser -u "$service" -- env HOME="$data_dir" "$node" "$playwright_cli" install --no-shell chromium ||
  fail 'Не удалось установить Chromium. Подробности выше.'
done_message 'Приложение и Chromium готовы.'

cat > "$downloads/new.service" <<UNIT
[Unit]
Description=H1Cloud daily rewards
Wants=network-online.target
After=network-online.target

[Service]
Type=notify
NotifyAccess=all
TimeoutStartSec=90s
User=$service
WorkingDirectory=$data_dir
Environment=HOME=$data_dir
Environment=LANG=C.UTF-8
Environment=H1_HOUR=$hour
Environment=H1_MINUTE=$minute
Environment=H1_TIME_ZONE=$zone
Environment=H1_ANCHOR=$anchor
Environment=H1_SHIFT=$shift_min
UMask=0077
ExecStart=/usr/bin/xvfb-run -n 109 -f $data_dir/Xauthority -s "-screen 0 1280x900x24 -nolisten tcp" $node $app_dir/current/index.cjs
Restart=always
RestartSec=15

[Install]
WantedBy=multi-user.target
UNIT

touch "$data_dir/Xauthority"
chown "$service" "$data_dir/Xauthority"
chmod 600 "$data_dir/Xauthority"
stage 4 'Запуск службы systemd'
# Keep the old program and settings available if systemd cannot start the update.
previous_release="$(readlink "$app_dir/current" || true)"
if [[ -f "$unit_path" ]]; then
  cp -- "$unit_path" "$downloads/previous.service"
fi
switch_release() {
  local target="$1"
  local link_dir
  link_dir="$(mktemp -d "$app_dir/.switch.XXXXXXXX")"
  ln -s -- "$target" "$link_dir/current"
  mv -Tf -- "$link_dir/current" "$app_dir/current"
  rmdir -- "$link_dir"
}

switch_release "$release"
keep_release=true
start_service() {
  install -m 0644 "$downloads/new.service" "$unit_path" &&
    systemctl daemon-reload &&
    systemctl restart "$service.service" &&
    systemctl is-active --quiet "$service.service" &&
    systemctl enable "$service.service"
}

if ! start_service; then
  systemctl stop "$service.service" || true
  if [[ -n $previous_release ]]; then
    switch_release "$previous_release"
  else
    rm -f -- "$app_dir/current"
  fi
  keep_release=false
  if [[ -f "$downloads/previous.service" ]]; then
    install -m 0644 "$downloads/previous.service" "$unit_path"
    systemctl daemon-reload
    systemctl start "$service.service" || true
  else
    systemctl disable "$service.service" || true
    rm -f -- "$unit_path"
    systemctl daemon-reload
  fi
  fail "Не удалось запустить службу. Журнал: journalctl -u $service -n 30 --no-pager"
fi

section 'H1Reward запущен'
printf '  %s[OK]%s Служба %s работает и включена в автозагрузку.\n\n' "$green" "$reset" "$service"
schedule_summary
section 'Первый вход в H1Cloud'
printf '  На своём компьютере открой PowerShell или терминал.\n  Замени SERVER_IP публичным IP своего VPS.\n'
printf '\n  %sTigerVNC%s\n\n' "$bold" "$reset"
printf '  ssh -t -o ExitOnForwardFailure=yes -L 127.0.0.1:15910:127.0.0.1:15911 root@SERVER_IP bash %s/current/vnc-login.sh --tiger\n' "$app_dir"
printf '\n  %sБраузер%s\n\n' "$bold" "$reset"
printf '  ssh -t -o ExitOnForwardFailure=yes -L 127.0.0.1:16081:127.0.0.1:6081 root@SERVER_IP bash %s/current/vnc-login.sh\n' "$app_dir"
printf '\n  Задай временный пароль и дождись «Подключение готово».\n  Открой показанный адрес и оставь SSH открытым.\n'
printf '\n  Для другого SSH-пользователя замени root и добавь sudo перед bash.\n'
section 'Журнал службы'
printf '  sudo journalctl -u %s -n 30 --no-pager\n\n' "$service"
