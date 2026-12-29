#!/usr/bin/env bash
set -euo pipefail
umask 077
language=${AI_KARILAA_LANGUAGE:-${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}}
if [[ -t 0 && ${1:-} != --update ]]; then
  read -r -p 'English [en] / Русский [ru] / Українська [uk] ('"${language:0:2}"'): ' choice
  language=${choice:-$language}
fi
say() {
  case "$language" in ru*) printf '%s' "$2" ;; uk*) printf '%s' "$3" ;; *) printf '%s' "$1" ;; esac
}
fail() { say "$@" >&2; printf '\n' >&2; exit 1; }
(( EUID != 0 )) || fail 'Run without sudo.' 'Запустите без sudo.' 'Запустіть без sudo.'
package=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
target=$HOME/.local/lib/ai-karilaa
units=${XDG_CONFIG_HOME:-"$HOME/.config"}/systemd/user
unit=ai-karilaa.service
accepted() { [[ $1 =~ ^(y|Y|yes|Yes|да|так)$ ]]; }
[[ $# == 0 || ( $# == 1 && $1 == --update ) ]] || exit 1
update=no
if [[ ${1:-} == --update ]]; then update=yes; fi
[[ -x "$package/core/ka-client" && -f "$package/$unit" && -f "$package/access.sh" &&
   -f "$package/update.sh" && -f "$package/VERSION" ]] ||
  fail 'Extract the full package first.' 'Сначала распакуйте весь архив.' 'Спершу розпакуйте весь архів.'
version=$(<"$package/VERSION")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
systemctl --user show --property=Version --value >/dev/null ||
  fail 'A systemd user session is required.' 'Нужен пользовательский сеанс systemd.' 'Потрібен сеанс користувача systemd.'
mkdir -p -- "$target" "$units"
exec 9>"$target/.install.lock"
flock -n 9 || fail 'Another installer is running.' 'Установка уже идёт.' 'Установлення вже триває.'
if [[ -e "$target/core" && ! -x "$target/core/ka-client" ]]; then
  fail 'Unexpected installation directory.' 'Каталог занят другим приложением.' 'Папку зайнято іншою програмою.'
fi
active=no
if systemctl --user is-active --quiet "$unit"; then active=yes; fi
if [[ $update == yes ]]; then
  [[ -x "$target/core/ka-client" && -f "$units/$unit" ]] ||
    fail 'Install AI KaRiLaA first.' 'Сначала установите AI KaRiLaA.' 'Спершу встановіть AI KaRiLaA.'
  # Recheck under the lock in case another update finished during the download.
  if [[ -f $target/VERSION ]] && [[ $(sort -V "$target/VERSION" "$package/VERSION" | tail -1) == "$(<"$target/VERSION")" ]]; then
    say 'No newer release available.' 'Обновлений нет.' 'Оновлень немає.'
    printf '\n'
    exit 0
  fi
  if [[ $active == yes ]]; then
    say 'Updating restarts the client and stops running tasks.' 'Клиент перезапустится, а текущие задачи остановятся.' 'Клієнт перезапуститься, а поточні завдання зупиняться.'
    printf '\n'
  fi
  read -r -p "$(say 'Update to' 'Обновить до' 'Оновити до') $version? [y/N] " allow
  accepted "$allow" || exit 0
fi

stage=$(mktemp -d "$target/install.XXXXXXXX")
switching=no
starting=no
enabled=no
files=(core access.sh update.sh VERSION "$unit")
destination() {
  if [[ $1 == "$unit" ]]; then printf '%s' "$units/$unit"; else printf '%s' "$target/$1"; fi
}
cleanup() {
  local status=$? restored=yes file dest
  trap - EXIT
  set +e
  if [[ $switching == yes ]]; then
    if [[ $starting == yes ]]; then
      systemctl --user stop "$unit" || :
      if [[ $update == no && $enabled == no ]]; then systemctl --user disable "$unit" || :; fi
    fi
    # Only undo moves we performed. Keep the backup if restoration itself fails.
    for file in "${files[@]}"; do
      dest=$(destination "$file")
      if [[ ! -e "$stage/new/$file" ]]; then mv -T -- "$dest" "$stage/new/$file" || restored=no; fi
      if [[ -e "$stage/old/$file" || -L "$stage/old/$file" ]]; then mv -T -- "$stage/old/$file" "$dest" || restored=no; fi
    done
    systemctl --user daemon-reload || restored=no
    if [[ $active == yes ]]; then systemctl --user start "$unit" || restored=no; fi
    say 'Installation failed.' 'Ошибка установки.' 'Помилка встановлення.' >&2
    printf '\n' >&2
  fi
  if [[ $restored == yes ]]; then rm -rf -- "$stage"; else printf 'Backup: %s/old\n' "$stage" >&2; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 1' INT HUP TERM
mkdir -- "$stage/new" "$stage/old" "$stage/new/core"
install -m 700 "$package/core/ka-client" "$stage/new/core/ka-client"
install -m 700 "$package/"{update.sh,access.sh} "$stage/new/"
install -m 600 "$package/"{VERSION,"$unit"} "$stage/new/"

if ! "$stage/new/core/ka-client" check 2>/dev/null; then
  say 'A working Codex CLI with exec-server is required. Install or update it using the official OpenAI script?' \
    'Нужен Codex CLI с поддержкой exec-server. Установить или обновить его официальным скриптом OpenAI?' \
    'Потрібен Codex CLI з підтримкою exec-server. Установити або оновити його офіційним скриптом OpenAI?'
  printf '\nhttps://chatgpt.com/codex/install.sh\n'
  read -r -p ' [y/N] ' allow
  accepted "$allow" || exit 1
  # Download completely before executing. Never let the installer consume pairing input.
  curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 180 \
    --output "$stage/install-codex.sh" https://chatgpt.com/codex/install.sh
  sh "$stage/install-codex.sh" </dev/null
  export PATH="$HOME/.local/bin:$PATH"
  "$stage/new/core/ka-client" check ||
    fail 'Codex check failed after installation.' 'Проверка Codex после установки не удалась.' 'Перевірка Codex після встановлення не вдалася.'
fi

if [[ $update == no ]]; then
  say 'Open Settings → Computers on your website. Use your own code only. While active, this client lets the site and potentially its owner read files and run commands on this computer. Auto uses the Codex sandbox. Full access is off by default.' \
      'Откройте «Настройки → Компьютеры» на сайте. Используйте только свой код. Пока клиент работает, сайт и, возможно, его владелец смогут читать файлы и выполнять команды на компьютере. «Авто» использует песочницу Codex. Полный доступ по умолчанию выключен.' \
      'Відкрийте «Налаштування → Комп’ютери» на сайті. Використовуйте тільки власний код. Поки клієнт працює, сайт і, можливо, його власник зможуть читати файли й виконувати команди на комп’ютері. «Авто» використовує пісочницю Codex. Повний доступ типово вимкнено.'
  printf '\n'
  read -r -p "$(say 'Website' 'Сайт' 'Сайт') [https://aitg.karilaa.dev]: " server
  server=${server:-https://aitg.karilaa.dev}
  read -r -p "$(say 'Default folder' 'Папка по умолчанию' 'Типова папка') [$HOME/.ai-karilaa]: " folder
  folder=${folder:-"$HOME/.ai-karilaa"}
  name=$(uname -n)
  [[ "$folder" == /* && "$folder" != / ]] || fail 'Use an absolute folder path.' 'Укажите абсолютный путь к папке.' 'Укажіть абсолютний шлях до папки.'
  read -r -s -p "$(say 'One-time code' 'Одноразовый код' 'Одноразовий код'): " code
  printf '\n'
  if [[ $active == yes ]]; then
    say 'The running client and its tasks will stop.' 'Клиент и его задачи будут остановлены.' 'Клієнт і його завдання буде зупинено.'
    printf '\n'
  fi
  read -r -p "$(say 'Connect and run at login?' 'Подключить и запускать при входе?' 'Підключити й запускати під час входу?') [y/N] " allow
  accepted "$allow" || exit 1
  mkdir -p -- "$folder"
  folder=$(cd -- "$folder" && pwd -P)
  [[ -w "$folder" && -x "$folder" ]] || fail 'Folder needs write access.' 'Нужна запись в папку.' 'Потрібен запис до папки.'
  if ! printf '%s\n' "$server" "$code" "$name" "$folder" | (cd "$stage/new/core" && ./ka-client setup); then
    fail 'Check your website, folder and pairing code.' 'Проверьте адрес сайта, папку и код.' 'Перевірте адресу сайту, папку й код.'
  fi
  unset code
  install -m 600 /dev/null "$stage/new/access.env"
  files+=(access.env)
  if systemctl --user is-enabled --quiet "$unit"; then enabled=yes; fi
fi

# Updates leave connection.json, the selected folder and access.env in place.
# Stop only after staging and consent. Never enable or start a stopped client.
if [[ $active == yes ]]; then systemctl --user stop "$unit"; fi
switching=yes
for file in "${files[@]}"; do
  dest=$(destination "$file")
  if [[ -e $dest || -L $dest ]]; then mv -T -- "$dest" "$stage/old/$file"; fi
  mv -T -- "$stage/new/$file" "$dest"
done
systemctl --user daemon-reload
if [[ $update == no || $active == yes ]]; then
  starting=yes
  if [[ $update == no ]]; then systemctl --user enable --now "$unit"; else systemctl --user start "$unit"; fi
  systemctl --user is-active --quiet "$unit"
fi
switching=no
if [[ $update == yes ]]; then
  say 'Updated to' 'Обновлено до' 'Оновлено до'
  printf ' %s\n' "$version"
else
  say 'Installed. Change Full access with' 'Установлено. Управление полным доступом' 'Установлено. Керування повним доступом'
  printf ' %s/access.sh\n' "$target"
fi
say 'Check for updates with' 'Проверить обновления' 'Перевірити оновлення'
printf ' %s/update.sh\nsystemctl --user stop %s\n' "$target" "$unit"
