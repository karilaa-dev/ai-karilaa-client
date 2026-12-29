#!/usr/bin/env bash
set -euo pipefail
umask 077
language=${AI_KARILAA_LANGUAGE:-${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}}
if [[ -t 0 ]]; then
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
[[ -x "$package/core/ka-client" && -f "$package/$unit" && -f "$package/access.sh" ]] ||
  fail 'Extract the full package first.' 'Сначала распакуйте весь архив.' 'Спершу розпакуйте весь архів.'
systemctl --user show --property=Version --value >/dev/null ||
  fail 'A systemd user session is required.' 'Нужен пользовательский сеанс systemd.' 'Потрібен сеанс користувача systemd.'
"$package/core/ka-client" check 2>/dev/null || fail 'Install or update OpenAI Codex CLI, then try again.' 'Установите или обновите OpenAI Codex CLI и повторите попытку.' 'Установіть або оновіть OpenAI Codex CLI й повторіть спробу.'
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
if systemctl --user is-active --quiet "$unit"; then
  say 'The running client and its tasks will stop.' 'Клиент и его задачи будут остановлены.' 'Клієнт і його завдання буде зупинено.'
  printf '\n'
fi
read -r -p "$(say 'Connect and run at login?' 'Подключить и запускать при входе?' 'Підключити й запускати під час входу?') [y/N] " allow
[[ "$allow" =~ ^(y|Y|yes|Yes|да|так)$ ]] || exit 1
if [[ -e "$target/core" && ! -x "$target/core/ka-client" ]]; then
  fail 'Unexpected installation directory.' 'Каталог занят другим приложением.' 'Папку зайнято іншою програмою.'
fi
mkdir -p -- "$folder" "$target" "$units"
folder=$(cd -- "$folder" && pwd -P)
[[ -w "$folder" && -x "$folder" ]] || fail 'Folder needs write access.' 'Нужна запись в папку.' 'Потрібен запис до папки.'
stage=$(mktemp -d "$target/install.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cp -R -- "$package/core" "$stage/core"
if ! printf '%s\n' "$server" "$code" "$name" "$folder" | (cd "$stage/core" && ./ka-client setup); then
  fail 'Check your website, folder and pairing code.' 'Проверьте адрес сайта, папку и код.' 'Перевірте адресу сайту, папку й код.'
fi
unset code
if systemctl --user is-active --quiet "$unit"; then systemctl --user stop "$unit"; fi
if [[ -e "$target/core" ]]; then mv -- "$target/core" "$stage/previous"; fi
if ! mv -- "$stage/core" "$target/core"; then
  if [[ -e "$stage/previous" ]]; then mv -- "$stage/previous" "$target/core"; fi
  exit 1
fi
install -m 700 "$package/access.sh" "$target/access.sh"
install -m 600 /dev/null "$target/access.env"
install -m 600 "$package/$unit" "$units/$unit"
systemctl --user daemon-reload
systemctl --user enable --now "$unit"
say 'Installed. Change Full access with' 'Установлено. Управление полным доступом' 'Установлено. Керування повним доступом'
printf ' %s/access.sh\nsystemctl --user stop %s\n' "$target" "$unit"
