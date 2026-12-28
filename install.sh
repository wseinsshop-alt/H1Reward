#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

service=h1reward
data_dir=/var/lib/h1reward
node_dir=/opt/h1reward-node
app_dir=/opt/h1reward
unit_path="/etc/systemd/system/$service.service"
source_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

accent='' second='' bold='' green='' red='' reset=''
if [[ -t 1 && -t 2 && ${TERM:-dumb} != dumb && ! -v NO_COLOR ]]; then
  accent=$'\033[1;34m' second=$'\033[1;36m'
  if [[ $TERM == *256color* || ${COLORTERM:-} == truecolor ]]; then
    accent=$'\033[38;5;111m' second=$'\033[38;5;87m'
  fi
  bold=$'\033[1m' green=$'\033[1;32m' red=$'\033[1;31m' reset=$'\033[0m'
fi

phases=(
  'Подготовка VPS'
  'Установка Node.js'
  'Установка браузера'
  'Запуск службы'
)
hints=(
  'Пакеты и виртуальный экран'
  'Версия 22 и npm'
  'Playwright и Chromium'
  'Расписание и systemd'
)

# Keep the installer self-contained for downloads and SSH sessions.
ui_width=${COLUMNS:-}
if [[ -z $ui_width && -t 1 ]] && ui_size=$(stty size 2>/dev/null <&1); then
  ui_width=${ui_size##* }
fi
if [[ $ui_width =~ ^[0-9]{1,4}$ ]] && (( 10#$ui_width > 0 )); then
  ui_width=$((10#$ui_width))
else
  ui_width=80
fi

banner() {
  printf '\n'
  if (( ui_width >= 60 )); then
    printf '  %s%s %s%s%s\n' "$accent" '█  █ ▄█ ' "$second" '█▀▀▄ █▀▀▀ █   █ ▄▀▀▄ █▀▀▄ █▀▀▄' "$reset"
    printf '  %s%s %s%s%s\n' "$accent" '█▀▀█  █ ' "$second" '█▄▄▀ █▀▀  █ █ █ █▄▄█ █▄▄▀ █  █' "$reset"
    printf '  %s%s %s%s%s\n' "$accent" '█  █ ▄█▄' "$second" '█ ▀▄ █▄▄▄ ▀▄▀▄▀ █  █ █ ▀▄ █▄▄▀' "$reset"
    printf '  %s%s%s   /   %s\n' "$bold" 'H1Reward' "$reset" 'Бонус H1Cloud'
    printf '  %s%s%s   ·   %s\n' "$second" "$1" "$reset" 'Ubuntu 22.04 / 24.04  ·  Node.js 22'
  else
    printf '  %s%s%s' "$accent" 'H1Reward' "$reset"
    if (( ui_width < 32 )); then printf '\n  '; else printf '  ·  '; fi
    printf '%s%s%s\n' "$second" "$1" "$reset"
  fi
}

section() {
  printf '\n  %s◆%s  %s%s%s\n' "$accent" "$reset" "$bold" "$1" "$reset"
}

# The preview is a plan. The progress bar is for the running installer only.
preview_plan() {
  local LC_ALL=C.UTF-8 i total=${#phases[@]}
  section 'План установки'
  for ((i=0; i<total; i++)); do
    printf '  %s%02d/%02d%s  %s' "$accent" "$((i+1))" "$total" "$reset" "${phases[i]}"
    if (( ui_width >= 60 )); then
      printf '%*s%s│%s  %s' "$((22-${#phases[i]}))" '' "$second" "$reset" "${hints[i]}"
    fi
    printf '\n'
  done
}

stage() {
  local LC_ALL=C.UTF-8 i total=${#phases[@]}
  printf '\n  %s%02d/%02d%s  %s%s%s' "$accent" "$1" "$total" "$reset" "$bold" "${phases[$1-1]}" "$reset"
  if (( ui_width >= 48 )); then
    printf '%*s%s' "$((22-${#phases[$1-1]}))" '' "$second"
    for ((i=1; i<=total; i++)); do
      if (( i <= $1 )); then printf '━━'; else printf '┄┄'; fi
    done
    printf '%s' "$reset"
  fi
  printf '\n'
}

fail() {
  printf '\n  %s×%s  %s\n\n' "$red" "$reset" "$1" >&2
  exit 1
}

# Only package managers use this helper. Keep interactive prompts on the terminal.
task() {
  local label=$1 log code started=$SECONDS
  shift
  printf '    %s›%s  %s\n' "$second" "$reset" "$label"
  if [[ ${INSTALL_VERBOSE:-0} == 1 ]]; then
    "$@"
    return
  fi
  log=$(mktemp) || return 1
  # Stream a short heartbeat on long SSH installs. APT itself stays in the
  # foreground so it handles signals normally and owns its package locks.
  local ticker
  (
    trap 'if [[ -n ${timer:-} ]]; then kill "$timer" 2>/dev/null || true; fi; exit 0' TERM
    while true; do
      sleep 20 &
      timer=$!
      wait "$timer" || exit 0
      timer=''
      printf '    %s…%s  %s · %s с\n' "$second" "$reset" "$label" "$((SECONDS-started))" >&2
    done
  ) </dev/null >/dev/null 7>&- 8>&- 9>&- &
  ticker=$!
  code=0
  "$@" >"$log" 2>&1 || code=$?
  kill "$ticker" 2>/dev/null || true
  wait "$ticker" 2>/dev/null || true
  if (( code )); then
    printf '  %s×%s  %s (код %d)\n' "$red" "$reset" "$label" "$code" >&2
    tail -n 25 "$log" >&2
  else
    printf '    %s✓%s  Готово за %s с\n' "$green" "$reset" "$((SECONDS-started))"
  fi
  rm -f -- "$log"
  return "$code"
}

commands() {
  section 'Управление на VPS'
  printf '  sudo bash %s/current/install.sh --menu\n' "$app_dir"
  printf '  sudo bash %s/current/install.sh --check\n' "$app_dir"
  printf '  %s\n' 'sudo systemctl status h1reward --no-pager' \
    'sudo journalctl -u h1reward -n 30 -f'
  printf '\n'
}

next_steps() {
  section 'Вход через H1Cloud'
  printf '  SERVER_IP — адрес VPS.\n'
  if (( ui_width >= 68 )); then
    printf '  Для входа без root замените логин и добавьте sudo перед bash.\n'
  else
    printf '  Для входа без root укажите\n  свой логин и добавьте sudo\n  перед bash.\n'
  fi
  printf '\n  %sБраузер%s  ·  на компьютере\n\n' "$second" "$reset"
  printf '  ssh -t -o ExitOnForwardFailure=yes -L 127.0.0.1:16081:127.0.0.1:6081 root@SERVER_IP bash %s/current/vnc-login.sh\n' "$app_dir"
  printf '\n  Задайте временный пароль.\n  Перейдите по ссылке.\n'
  printf '  Войдите в H1Cloud.\n  Вкладка «Бонусы и друзья».\n'
  printf '  Закройте просмотр.\n  В терминале — Ctrl+C.\n'
  printf '\n  %sTigerVNC%s  ·  запасной вход\n\n' "$second" "$reset"
  printf '  ssh -t -o ExitOnForwardFailure=yes -L 127.0.0.1:15910:127.0.0.1:15911 root@SERVER_IP bash %s/current/vnc-login.sh --tiger\n' "$app_dir"
  commands
}

done_message() {
  printf '         %s✓%s  %s\n' "$green" "$reset" "$1"
}

prompt() {
  local answer
  if [[ $unattended == true ]]; then
    printf '%s' "${3-$2}"
    return
  fi
  printf '  %s' "$1" >&2
  if (( ui_width < 60 )); then printf '\n' >&2; fi
  printf '  %s[%s]%s  ›  ' "$second" "$2" "$reset" >&2
  IFS= read -r answer || fail 'Ввод прерван.'
  answer="${answer%$'\r'}"
  answer="${answer#"${answer%%[![:space:]]*}"}"
  answer="${answer%"${answer##*[![:space:]]}"}"
  answer="${answer:-${3-$2}}"
  if [[ ! -t 0 ]]; then
    printf '%s\n' "$answer" >&2
  fi
  printf '%s' "$answer"
}

valid_zone() {
  [[ $1 =~ ^[A-Za-z][A-Za-z0-9_+/-]*$ && $1 != posix/* && $1 != right/* &&
     $1 != localtime && $1 != posixrules ]] &&
    { [[ ! -d /usr/share/zoneinfo ]] ||
      { [[ -f "/usr/share/zoneinfo/$1" ]] && [[ $(head -c 4 "/usr/share/zoneinfo/$1") == TZif ]]; }; }
}

# The hour and minute are setup defaults. The scheduler uses absolute seconds
# from H1_ANCHOR, including across midnight and daylight saving transitions.
schedule_summary() {
  local start=$1 shift=$2 tz=$3 now i period
  now=$(date +%s) || return 1
  period=$((86400 + 60 * shift))
  if (( start < now )); then
    start=$((start + (now-start)/period*period))
    # A two-hour window may still be open. Its state belongs to the service.
    if (( now-start >= 7200 )); then start=$((start+period)); fi
  fi
  printf '  %s  ·  24 ч + %s мин.\n' "$tz" "$shift"
  for i in 0 1 2; do
    printf '  %s%02d%s  ' "$second" "$((i+1))" "$reset"
    TZ="$tz" date -d "@$((start+i*period))" '+%d.%m.%Y  %H:%M %Z' || return 1
  done
}

# Canonicalize only known schedule fields, before using them in arithmetic.
schedule_value() {
  local key=$1 value=$2
  case $key in
    H1_HOUR) [[ $value =~ ^([01]?[0-9]|2[0-3])$ ]] || return 1 ;;
    H1_MINUTE) [[ $value =~ ^[0-5]?[0-9]$ ]] || return 1 ;;
    H1_SHIFT) [[ $value =~ ^[0-9]{1,4}$ ]] && (( 10#$value < 1440 )) || return 1 ;;
    H1_ANCHOR) [[ $value =~ ^[1-9][0-9]{0,10}$ ]] || return 1 ;;
    H1_TIME_ZONE) valid_zone "$value" || return 1; printf '%s' "$value"; return 0 ;;
    *) return 1 ;;
  esac
  printf '%d' "$((10#$value))"
}

schedule_keys=(H1_HOUR H1_MINUTE H1_TIME_ZONE H1_ANCHOR H1_SHIFT)
declare -A previous_schedule=()

# Only copy the allowlisted fields. Never print the full service environment.
read_schedule() {
  local -n schedule_out=$1
  local settings key raw normalized
  if ! settings=$(systemctl show "$service.service" -p Environment --value); then
    printf '  × Не удалось прочитать расписание systemd.\n' >&2
    return 1
  fi
  for key in "${schedule_keys[@]}"; do
    raw=$(tr ' ' '\n' <<< "$settings" | sed -n "s/^$key=//p" | tail -n 1)
    if ! normalized=$(schedule_value "$key" "$raw"); then
      printf '  × Поле %s отсутствует или имеет неверное значение в systemd.\n' "$key" >&2
      return 1
    fi
    # Assigned through a nameref to the caller’s associative array.
    # shellcheck disable=SC2034
    schedule_out["$key"]=$normalized
  done
}

# Unattended upgrades preserve the effective schedule, including drop-ins.
# New installs and explicit edits must match the requested configuration.
check_schedule() {
  local mode=${1:-install} key raw saved expected failed=0
  local -A live=()
  local -a overrides=()
  read_schedule live || return 1
  for key in "${schedule_keys[@]}"; do
    raw=$(sed -n "s/^Environment=$key=//p" "$unit_path" | tail -n 1) || return 1
    if ! saved=$(schedule_value "$key" "$raw"); then
      printf '  × Проверьте %s в файле службы.\n' "$key" >&2
      return 1
    fi
    printf '  %s=%s\n' "$key" "${live[$key]}"
    expected=${previous_schedule[$key]:-$saved}
    if [[ $mode == install && ${live[$key]} != "$expected" ]]; then
      printf '  × %s изменился при загрузке службы. Ожидалось %s, получено %s.\n' \
        "$key" "$expected" "${live[$key]}" >&2
      failed=1
    elif [[ ${live[$key]} != "$saved" ]]; then
      overrides+=("$key")
    fi
  done
  (( failed == 0 )) || return 1
  if (( ${#overrides[@]} )); then
    printf '  Настройки systemd имеют приоритет для %s.\n' "${overrides[*]}"
    printf '  Файлы настроек можно посмотреть командой systemctl show %s -p DropInPaths\n' "$service"
  fi
  if [[ $mode == report ]]; then
    section 'Расписание systemd · три плановых окна'
    schedule_summary "${live[H1_ANCHOR]}" "${live[H1_SHIFT]}" "${live[H1_TIME_ZONE]}"
  fi
}

check_https() {
  local address=$1 code rc reason
  if code=$(curl -q -sS -o /dev/null --connect-timeout 8 --max-time 15 -w '%{http_code}' "$address"); then
    case "$code" in
      2[0-9][0-9]) done_message "$address · HTTP $code" ; return 0 ;;
      3[0-9][0-9]) printf '  ! %s · HTTP %s. Перенаправление.\n' "$address" "$code"; return 0 ;;
      401|403)
        reason='Сайт отклонил запрос без профиля Chromium.' ;;
      429) reason='Слишком много запросов. Повторите проверку позже.' ;;
      5[0-9][0-9]) reason='Ошибка сервера. Повторите проверку позже.' ;;
      *) reason='Неожиданный ответ сайта.' ;;
    esac
    printf '  × %s · HTTP %s. %s\n' "$address" "$code" "$reason"
  else
    rc=$?
    case "$rc" in
      6) reason='Не удалось определить адрес сайта. Проверьте DNS.' ;;
      7) reason='Не удалось подключиться к серверу.' ;;
      28) reason='Истекло время ожидания.' ;;
      35|51|60|77) reason='Проверьте TLS, сертификаты и время на VPS.' ;;
      *) reason='Не удалось завершить запрос.' ;;
    esac
    printf '  × %s · curl %s. %s\n' "$address" "$rc" "$reason"
  fi
  return 1
}

diagnose() {
  local errors=0 active chrome_dir
  banner 'ДИАГНОСТИКА'
  section 'Служба и профиль'
  if active=$(systemctl is-active "$service.service" 2>/dev/null) && [[ $active == active ]]; then
    done_message 'Служба работает'
  else
    printf '  × Служба не запущена. Проверьте systemd.\n'
    errors=$((errors+1))
  fi
  if ! systemctl is-enabled --quiet "$service.service" 2>/dev/null; then
    printf '  × Автозапуск выключен.\n'
    errors=$((errors+1))
  fi
  if [[ ! -x "$node_dir/bin/node" || ! -r "$app_dir/current/index.cjs" ||
        ! -r "$app_dir/current/node_modules/playwright/package.json" ]]; then
    printf '  × Не найдены файлы программы. Повторите установку.\n'
    errors=$((errors+1))
  else
    done_message 'Node.js и файлы приложения на месте'
    chrome_dir=$(sed -n 's|^Environment=PLAYWRIGHT_BROWSERS_PATH=||p' "$unit_path" 2>/dev/null | tail -n 1) || chrome_dir=''
    if [[ $chrome_dir =~ ^/opt/reward-chromium/[0-9.]+$ ]] &&
       compgen -G "$chrome_dir/chromium-*/chrome-linux*/chrome" >/dev/null; then
      done_message 'Сборка Chromium найдена'
    else
      printf '  × Сборка Chromium не найдена. Повторите установку.\n'
      errors=$((errors+1))
    fi
  fi
  if [[ -s "$data_dir/browser-profile/Default/Preferences" ]]; then
    done_message 'Профиль существует. Авторизацию показывает журнал.'
  else
    printf '  × Нет профиля. Выполните первый вход.\n'
    errors=$((errors+1))
  fi
  if [[ -f /run/$service-manual ]]; then printf '  Есть отметка ручного входа.\n'; fi
  section 'Настройки systemd'
  check_schedule report || errors=$((errors+1))
  section 'Доступность HTTPS с VPS'
  check_https 'https://my.h1cloud.pro/rewards' || errors=$((errors+1))
  commands
  (( errors == 0 ))
}

unattended=false
# These actions never enter the installer or download dependencies.
service_status() {
  local unit=$1 state boot
  state=$(systemctl is-active "$unit") || state=${state:-unknown}
  boot=$(systemctl is-enabled "$unit") || boot=${boot:-unknown}
  printf '  %-24s %s · автозапуск %s\n' "$unit" "$state" "$boot"
  [[ $state == active ]]
}

service_menu() {
  local unit=$1 choice action answer i
  local -a projects=(AutoReward H1Reward SellBot FunPay VPN-Watch AI-Chat)
  local -a units=(rust404promo h1reward shop-bot funpay-pulse vpn-watch ai-chat)
  while true; do
    printf '\n'
    service_status "$unit" || :
    printf '%s\n' '  1  Обновить статус    2  Журнал' \
      '  3  Запустить          4  Остановить' \
      '  5  Перезапустить      6  Выбрать службу' '  0  Выход'
    printf '  Выбор › '
    IFS= read -r choice || return 0
    case "$choice" in
      0) return 0 ;;
      1) continue ;;
      2) journalctl -u "$unit" -n 50 --no-pager || printf '  Журнал недоступен.\n'; continue ;;
      3) action=start ;;
      4) action=stop ;;
      5) action=restart ;;
      6)
        for i in "${!units[@]}"; do
          printf '  %d  %-12s ' "$((i+1))" "${projects[i]}"
          service_status "${units[i]}.service" 2>/dev/null || :
        done
        printf '  Номер службы (0 — назад) › '
        IFS= read -r choice || return 0
        if [[ $choice =~ ^[1-6]$ ]]; then unit="${units[choice-1]}.service"; fi
        continue ;;
      *) printf '  Выберите пункт от 0 до 6.\n'; continue ;;
    esac
    printf '  %s · %s — введите «да» для подтверждения › ' "$unit" "$action"
    IFS= read -r answer || return 0
    [[ $answer == да ]] || continue
    systemctl "$action" "$unit" || printf '  Действие не выполнено. Проверьте журнал.\n' >&2
  done
}

case ${1:-} in
  --menu|--status|--logs|--start|--stop|--restart)
    [[ $# == 1 ]] || fail 'Используйте одну команду управления.'
    unit_name=h1reward.service
    case "$1" in
      --status) service_status "$unit_name" ;;
      --logs) journalctl -u "$unit_name" -n 50 --no-pager ;;
      --menu) service_menu "$unit_name" ;;
      *) systemctl "${1#--}" "$unit_name" ;;
    esac
    exit 0 ;;
esac

[[ $# -le 1 ]] || fail 'Используйте только один режим. См. bash install.sh --help.'
case "${1:-}" in
  --preview)
    banner 'ПРЕДПРОСМОТР'
    printf '  Без изменений на сервере.\n'
    time=06:00 zone=Europe/Moscow shift_min=10
    printf '\n  %s  ·  %s\n  24 ч + %s мин.\n' "$time" "$zone" "$shift_min"
    printf '  06:00  →  06:10  →  06:20\n'
    preview_plan
    next_steps
    exit 0 ;;
  --help|-h)
    printf '%s\n' '  sudo bash install.sh --menu  Управление службами VPS' \
      '  --status  Состояние службы и автозапуск    --logs  Последние 50 строк журнала' \
      '  --start   Запустить    --stop  Остановить    --restart  Перезапустить'
    printf '%s\n' 'H1Reward  /  Ежедневный бонус H1Cloud' '  sudo bash install.sh' '  Время первого запуска и сдвиг задаются при установке.' \
      '  bash install.sh --preview    Пример без установки и без root' \
      '  sudo bash install.sh --yes   Установить с сохранёнными настройками или значениями по умолчанию' \
      '  sudo bash install.sh --check Диагностика без запуска браузера и получения бонуса' \
      '  INSTALL_VERBOSE=1            Полный вывод установки пакетов' \
      '  NO_COLOR=1                   Отключить цвет'
    exit 0 ;;
  --check)
    [[ $EUID == 0 ]] || fail 'Для проверки профиля запустите sudo bash install.sh --check.'
    diagnose
    exit 0 ;;
  --yes) unattended=true ;;
  '') ;;
  *) fail 'Неизвестный параметр. См. bash install.sh --help.' ;;
esac

[[ $EUID == 0 ]] || fail 'Запустите установщик через sudo bash install.sh.'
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

app_files=(install.sh manual-display.sh slot.cjs index.cjs schedule.cjs package.json package-lock.json vnc-login.sh start.sh)
for file in "${app_files[@]}"; do
  [[ -f "$source_dir/$file" ]] || fail "В каталоге проекта нет $file."
done

exec 9>/run/h1reward-install.lock
flock -n 9 || fail 'Другой экземпляр установщика уже запущен.'

if [[ $unattended == true && -f $unit_path ]]; then
  read_schedule previous_schedule || fail 'Проверьте действующее расписание перед обновлением.'
fi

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
if [[ $saved_hour =~ ^([01]?[0-9]|2[0-3])$ && $saved_minute =~ ^[0-5]?[0-9]$ ]]; then
  printf -v default_time '%02d:%02d' "$((10#$saved_hour))" "$((10#$saved_minute))"
elif [[ $unattended == true ]]; then
  fail 'Время в файле службы повреждено. Укажите его в интерактивном режиме.'
fi

default_zone="$(saved_setting H1_TIME_ZONE Europe/Moscow)"
if ! valid_zone "$default_zone"; then
  [[ $unattended == false ]] || fail 'Проверьте часовой пояс службы и установку tzdata.'
  default_zone=Europe/Moscow
  valid_zone "$default_zone" || fail 'Не найдена зона Europe/Moscow. Проверьте tzdata.'
fi
default_shift="$(saved_setting H1_SHIFT 10)"
if [[ ! $default_shift =~ ^(0|[1-9][0-9]{0,3})$ ]] || (( default_shift >= 1440 )); then
  default_shift=10
fi

mode='УСТАНОВКА'
[[ ! -f $unit_path ]] || mode='ОБНОВЛЕНИЕ'
banner "$mode"
if [[ $unattended == true ]]; then
  section 'Автоматическая установка'
  printf '  Использую сохранённое расписание или начальные значения.\n'
else
  section 'Настройка расписания'
  printf '  Enter оставляет значение в квадратных скобках.\n\n'
  if [[ -f $unit_path ]]; then
    printf '  Enter сохраняет накопленный сдвиг. Для нового отсчёта введите время явно.\n'
  fi
fi
while true; do
  entered_time="$(prompt 'Время старта (ЧЧ:ММ)' "$default_time" '')" || exit 1
  time="${entered_time:-$default_time}"
  if [[ $time =~ ^[[:space:]]*([01]?[0-9]|2[0-3]):([0-5][0-9])[[:space:]]*$ ]]; then
    printf -v hour '%02d' "$((10#${BASH_REMATCH[1]}))"
    minute="${BASH_REMATCH[2]}"
    time="$hour:$minute"
    break
  fi
  printf '    Введите время от 00:00 до 23:59.\n' >&2
done

while true; do
  zone="$(prompt 'Часовой пояс' "$default_zone")" || exit 1
  if valid_zone "$zone"; then
    break
  fi
  printf '    Часовой пояс не найден. Попробуйте Europe/Moscow или Etc/UTC.\n' >&2
done

while true; do
  shift_min="$(prompt 'Сдвиг после каждых 24 часов (мин.)' "$default_shift")" || exit 1
  if [[ $shift_min =~ ^(0|[1-9][0-9]{0,3})$ ]] && (( shift_min < 1440 )); then break; fi
  printf '    Введите целое число от 0 до 1439.\n' >&2
done

anchor="$(saved_setting H1_ANCHOR 0)"
now=$(date +%s)
if [[ ! $anchor =~ ^[1-9][0-9]{0,10}$ || -n $entered_time || $zone != "$default_zone" || $shift_min != "$default_shift" ]]; then
  anchor=$(TZ="$zone" date -d "today $time" +%s) || fail 'Недопустимое местное время.'
  if (( anchor + 60 <= now )); then anchor=$(TZ="$zone" date -d "tomorrow $time" +%s); fi
fi
# Project upcoming windows only for display. Rewriting the stored anchor on
# every update caused conflicts with the original anchor in systemd drop-ins.
planned_anchor=${previous_schedule[H1_ANCHOR]:-$anchor}
planned_shift=${previous_schedule[H1_SHIFT]:-$shift_min}
planned_zone=${previous_schedule[H1_TIME_ZONE]:-$zone}
section 'Расписание · три плановых окна'
schedule_summary "$planned_anchor" "$planned_shift" "$planned_zone"
if [[ -f "$unit_path" ]]; then
  printf '\n  Служба перезапустится с текущим профилем браузера.\n'
fi
printf '\n'
answer=yes
if [[ $unattended != true ]]; then
  answer="$(prompt 'Установить и запустить? (да / yes)' 'нет')" || exit 1
fi
case "${answer,,}" in
  y|yes|д|да) ;;
  *) printf '\n  Установка отменена.\n'; exit 0 ;;
esac

# AutoReward and H1Reward share system packages and a versioned Chromium build.
# Serialize full installs so apt, AppArmor, and the shared browser cache cannot race.
exec 7>/run/reward-install.lock
flock -w 900 7 || fail 'Не удалось дождаться общего установщика AutoReward/H1Reward.'

# Keep package prompts from interrupting an SSH install or restarting sshd.
stage 1
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
# Keep package progress visible. Only bound lock and network waits, never kill dpkg.
# Run APT-backed commands with bounded retries on package-manager lock contention.
# Do not remove locks, stop unattended-upgrades, or retry unrelated failures.
apt_retry() {
  local attempt rc log
  log=$(mktemp) || return 1
  for ((attempt=1; attempt<=6; attempt++)); do
    if LC_ALL=C "$@" 2>&1 | tee "$log"; then
      rm -f -- "$log"
      return 0
    else
      rc=$?
    fi
    if (( attempt == 6 )) || ! grep -Eiq 'Could not get lock|Unable to acquire .*lock|Unable to lock (directory|the administration directory)|is another process using it' "$log"; then
      rm -f -- "$log"
      return "$rc"
    fi
    printf '    › APT занят другим процессом. Повтор %s/6 через 15 с.\n' "$((attempt+1))"
    sleep 15
  done
}

# Playwright runs apt-get itself; pass the same lock/retry options to its children.
chromium_dependencies() (
  local config
  config=$(mktemp) || return 1
  trap 'rm -f -- "$config"' EXIT
  cat > "$config" <<'APT'
DPkg::Lock::Timeout "120";
Acquire::Retries "2";
Acquire::http::Timeout "30";
Acquire::https::Timeout "30";
DPkg::Options { "--force-confold"; };
APT
  export APT_CONFIG="$config" DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
  apt_retry "$@"
)

apt_task() {
  local label=$1
  shift
  task "$label" apt_retry apt-get \
    -o DPkg::Lock::Timeout=120 \
    -o Acquire::Retries=2 \
    -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 \
    -o Dpkg::Options::=--force-confold \
    "$@" </dev/null
}
apt_task 'Обновление списка пакетов' update || fail 'Не удалось обновить список пакетов Ubuntu.'
apt_task 'Установка системных зависимостей' install -y util-linux apparmor ca-certificates curl xz-utils tzdata xvfb xauth x11-utils x11vnc novnc websockify ||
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

stage 2
node="$node_dir/bin/node"
if [[ ! -x $node || $("$node" --version) != v22.* ]]; then
  printf '         ›  Загрузка Node.js и проверка контрольной суммы\n'
  node_url=https://nodejs.org/dist/latest-v22.x
  curl --connect-timeout 15 --max-time 300 --retry 3 -fsSLo "$downloads/SHASUMS256.txt" "$node_url/SHASUMS256.txt"
  archive="$(awk -v arch="$node_arch" '
    $2 ~ ("^node-v22[.][0-9]+[.][0-9]+-linux-" arch "[.]tar[.]xz$") { print $2; exit }
  ' "$downloads/SHASUMS256.txt")"
  [[ -n $archive ]] || fail 'Не удалось найти архив Node.js 22.'
  curl --connect-timeout 15 --max-time 300 --retry 3 -fsSLo "$downloads/$archive" "$node_url/$archive"
  (
    cd -- "$downloads"
    awk -v file="$archive" '$2 == file' SHASUMS256.txt | sha256sum -c -
  )
  install -d -m 0755 "$node_dir"
  tar -xJf "$downloads/$archive" --strip-components=1 -C "$node_dir"
fi
export PATH="$node_dir/bin:$PATH"

"$node" -e 'new Intl.DateTimeFormat("en", { timeZone: process.argv[1] })' "$planned_zone" ||
  fail 'Node.js не распознал выбранный часовой пояс.'

if ! id "$service" >/dev/null 2>&1; then
  useradd --system --create-home --home-dir "$data_dir" --shell /usr/sbin/nologin "$service"
fi
install -d -m 0700 -o "$service" -g "$(id -gn "$service")" "$data_dir"
done_message "Node.js $("$node" --version) готов."

stage 3
install -d -m 0755 "$app_dir/releases"
release="$(mktemp -d "$app_dir/releases/release.XXXXXXXX")"
chmod 0755 "$release"
for file in "${app_files[@]}"; do
  install -m 0644 "$source_dir/$file" "$release/$file"
done
(
  cd -- "$release" && task 'Зависимости приложения' npm ci --cache "$downloads/npm-cache" --ignore-scripts --no-audit --no-fund
) || fail 'Не удалось установить зависимости приложения.'
playwright_cli="$release/node_modules/playwright/cli.js"
task 'Системные библиотеки Chromium' chromium_dependencies "$node" "$playwright_cli" install-deps chromium || fail 'Не удалось установить пакеты для Chromium.'
# Shared, read-only browser build. Never share cookies or profile directories.
pw_version=$("$node" -p "require('$release/node_modules/playwright/package.json').version")
browser_dir="/opt/reward-chromium/$pw_version"
install -d -m 0755 /opt/reward-chromium "$browser_dir"
(
  umask 022
  flock -x 8
  task 'Проверка и загрузка Chromium' env PLAYWRIGHT_BROWSERS_PATH="$browser_dir" PLAYWRIGHT_SKIP_BROWSER_GC=1 "$node" "$playwright_cli" install --no-shell chromium
) 8>/opt/reward-chromium/install.lock || fail 'Не удалось установить Chromium.'
# Ubuntu 24.04 restricts user namespaces for unprofiled applications.
if [[ $(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null || true) == 1 ]]; then
  command -v apparmor_parser >/dev/null || fail 'Для настройки песочницы нужен пакет apparmor.'
  chrome_path=$(PLAYWRIGHT_BROWSERS_PATH="$browser_dir" "$node" -p 'require(process.argv[1]).chromium.executablePath()' "$release/node_modules/playwright")
  chrome_path=$(realpath -e -- "$chrome_path")
  [[ $chrome_path == "$browser_dir"/* && $chrome_path =~ ^/opt/reward-chromium/[a-zA-Z0-9._/-]+/chrome$ ]] ||
    fail 'Неожиданный путь Chromium для AppArmor.'
  parent=$chrome_path
  while [[ $parent != / ]]; do
    [[ $(stat -c %u "$parent") == 0 && -z $(find "$parent" -maxdepth 0 -perm /022 -print) ]] ||
      fail "Небезопасные права для профиля AppArmor: $parent"
    parent=$(dirname "$parent")
  done
  cat > "$downloads/h1reward-chromium" <<PROFILE
abi <abi/4.0>,
include <tunables/global>
profile h1reward-chromium "$chrome_path" flags=(unconfined) {
  userns,
}
PROFILE
  apparmor_parser -r "$downloads/h1reward-chromium" || fail 'Не удалось загрузить профиль AppArmor для Chromium.'
  install -m 0644 "$downloads/h1reward-chromium" /etc/apparmor.d/h1reward-chromium
fi
task 'Проверка Chromium от имени службы' runuser -u "$service" -- env HOME="$data_dir" PLAYWRIGHT_BROWSERS_PATH="$browser_dir" "$node" -e '
  const { chromium } = require(process.argv[1])
  chromium.launch({ headless: true, executablePath: chromium.executablePath(), chromiumSandbox: true, timeout: 20000 })
    .then(browser => browser.close()).catch(error => { console.error(error.message); process.exitCode = 1 })
' "$release/node_modules/playwright" || fail 'Chromium не запустился. Проверьте библиотеки, права и разрешение на запуск файлов в каталоге службы.'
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
Environment=PLAYWRIGHT_BROWSERS_PATH=$browser_dir
Environment=LANG=C.UTF-8
Environment=H1_HOUR=$hour
Environment=H1_MINUTE=$minute
Environment=H1_TIME_ZONE=$zone
Environment=H1_ANCHOR=$anchor
Environment=H1_SHIFT=$shift_min
UMask=0077
ExecStart=/bin/bash $app_dir/current/start.sh $node $app_dir/current/index.cjs
Restart=always
RestartSec=15

[Install]
WantedBy=multi-user.target
UNIT

# The service creates its own Xauthority. Never follow profile symlinks as root.
stage 4
if command -v systemd-analyze >/dev/null; then
  task 'Проверка файла службы' systemd-analyze verify "$downloads/new.service" ||
    fail 'systemd не принял новую конфигурацию. Текущая версия сохранена.'
fi
# Keep the old program and settings available if systemd cannot start the update.
was_active=false
if systemctl is-active --quiet "$service.service"; then was_active=true; fi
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

first_slot=false
[[ -f $app_dir/current/slot.cjs ]] || first_slot=true

switch_release "$release"
keep_release=true
schedule_failed=false
start_service() {
  install -m 0644 "$downloads/new.service" "$unit_path" || return 1
  systemctl daemon-reload || return 1
  if ! check_schedule; then
    schedule_failed=true
    return 1
  fi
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
    if [[ $was_active == true ]]; then systemctl start "$service.service" || true; fi
  else
    systemctl disable "$service.service" || true
    rm -f -- "$unit_path"
    systemctl daemon-reload
  fi
  if [[ $schedule_failed == true ]]; then
    fail "Проверка расписания не пройдена. Изменения отменены. Проверьте systemctl show $service -p DropInPaths"
  fi
  fail "Не удалось запустить службу. Журнал: journalctl -u $service -n 30 --no-pager"
fi

printf '\n  %s✓%s  H1Reward  ·  служба %s запущена\n\n' "$green" "$reset" "$service"
schedule_summary "$planned_anchor" "$planned_shift" "$planned_zone"
if [[ $first_slot == true && -f /opt/rust404-promo/current/slot.cjs &&
      -f /var/lib/rust404promo/browser-profile/Default/Preferences &&
      ! -f /var/lib/rust404promo/login.enabled && ! -f /var/lib/rust404promo/eco.enabled &&
      ! -e /run/systemd/system/rust404promo.service.d/90-test.conf ]] &&
   ! pgrep -u rust404promo -x x11vnc >/dev/null 2>&1; then
  systemctl try-restart rust404promo.service || printf 'Проверьте состояние службы rust404promo.\n' >&2
fi

if [[ -s "$data_dir/browser-profile/Default/Preferences" ]]; then
  done_message 'Профиль сохранён. Проверьте авторизацию в журнале.'
  commands
else
  next_steps
fi
