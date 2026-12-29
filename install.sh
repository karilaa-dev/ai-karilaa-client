#!/usr/bin/env bash
# Also packaged as ~/.local/lib/ai-karilaa/update.sh. Only run the installer
# after Bash has received the complete function, including when piped from curl.
install_release() (
  set -euo pipefail
  umask 077
  language=${AI_KARILAA_LANGUAGE:-${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}}
  message() {
    case "$language" in ru*) printf '%s\n' "$2" ;; uk*) printf '%s\n' "$3" ;; *) printf '%s\n' "$1" ;; esac
  }
  fail() { message "$@" >&2; exit 1; }
  (( EUID != 0 )) || fail 'Run without sudo.' 'Запустите без sudo.' 'Запустіть без sudo.'
  [[ $(uname -s) == Linux ]] || fail 'Linux only.' 'Только для Linux.' 'Лише для Linux.'
  case "$(uname -m)" in
    x86_64|amd64) arch=x86_64 ;;
    aarch64|arm64) arch=aarch64 ;;
    *) fail 'Requires x86_64 or ARM64.' 'Нужен x86_64 или ARM64.' 'Потрібен x86_64 або ARM64.' ;;
  esac
  [[ $# == 0 || ( $# == 1 && ( $1 == --check || $1 == --apply ) ) ]] || { echo "Usage: $0 [--check]" >&2; exit 1; }
  target=$HOME/.local/lib/ai-karilaa
  action=()
  version_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
  installed=
  if [[ -x "$target/core/ka-client" ]]; then
    action=(--update)
    if [[ ${1:-} == --apply ]]; then action=(--apply); fi
    # v0.0.1 predates the version file. Its pairing is compatible with updates.
    installed=0.0.1
    if [[ -f "$target/VERSION" ]]; then installed=$(<"$target/VERSION"); fi
    [[ $installed =~ $version_pattern ]] ||
      fail 'Invalid installed version.' 'Неверная версия клиента.' 'Хибна версія клієнта.'
  elif [[ ${0##*/} == update.sh || ${1:-} == --apply ]]; then
    fail 'Install AI KaRiLaA first.' 'Сначала установите AI KaRiLaA.' 'Спершу встановіть AI KaRiLaA.'
  fi

  # Resolve GitHub's stable release once. Pin both downloads to that exact tag.
  releases=https://github.com/karilaa-dev/ai-karilaa-client/releases
  fetch=(curl -q -fsS --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 300)
  url=$("${fetch[@]}" --output /dev/null --write-out '%{redirect_url}' "$releases/latest")
  version=${url#"$releases/tag/v"}
  [[ $url == "$releases/tag/v$version" && $version =~ $version_pattern ]] ||
    fail 'No stable release found.' 'Нет стабильного выпуска.' 'Немає стабільного випуску.'
  if [[ -n $installed && $(printf '%s\n' "$version" "$installed" | sort -V | tail -1) == "$installed" ]]; then
    printf 'AI KaRiLaA %s. ' "$installed"
    message 'No newer release available.' 'Обновлений нет.' 'Оновлень немає.'
    exit 0
  fi
  if [[ $version == 0.0.1 || $version == 0.0.0 ]]; then
    fail 'This release lacks local Full access controls. Wait for a newer stable release.' \
      'В этом выпуске нет локального управления полным доступом. Дождитесь нового стабильного выпуска.' \
      'У цьому випуску немає локального керування повним доступом. Зачекайте на новий стабільний випуск.'
  fi
  printf 'AI KaRiLaA %s (Linux %s)\n' "$version" "$arch"
  if [[ ${1:-} == --check ]]; then exit 0; fi
  if [[ $piped == yes ]]; then
    # Never let a prompt read shell program text or take consent from the pipe.
    if ! { exec 3</dev/tty; } 2>/dev/null; then
      fail 'Run this command in an interactive terminal.' 'Запустите команду в терминале.' 'Запустіть команду в терміналі.'
    fi
    exec 0<&3 3<&-
  fi

  mkdir -p -- "$HOME/.local/lib"
  work=$(mktemp -d "$HOME/.local/lib/.ai-karilaa-download.XXXXXXXX")
  trap 'rm -rf -- "$work"' EXIT
  cd -- "$work"
  base="$releases/download/v$version"
  package=ai-karilaa-linux-$arch
  archive=$package.tar.gz
  "${fetch[@]}" -L --output SHA256SUMS "$base/SHA256SUMS"
  digest=$(awk -v name="$archive" 'NF == 2 && $2 == name { print $1 }' SHA256SUMS)
  [[ $digest =~ ^[a-f0-9]{64}$ ]] ||
    fail 'Missing or invalid checksum.' 'Не найдена верная контрольная сумма.' 'Немає правильної контрольної суми.'
  "${fetch[@]}" -L --output "$archive" "$base/$archive"
  printf '%s  %s\n' "$digest" "$archive" | sha256sum --check --strict -
  files=("$package"/{VERSION,install.sh,update.sh,access.sh,ai-karilaa.service,core/ka-client})
  tar -xzf "$archive" --no-same-owner --no-same-permissions --no-recursion -- "${files[@]}"
  for file in "${files[@]}"; do
    [[ -f $file && ! -L $file ]] || fail 'Invalid package.' 'Повреждённый пакет.' 'Пошкоджений пакет.'
  done
  [[ $(<"$package/VERSION") == "$version" ]] ||
    fail 'Incorrect package version.' 'Неверная версия пакета.' 'Хибна версія пакета.'
  bash "$package/install.sh" "${action[@]}"
)

piped=no
if [[ -z ${BASH_SOURCE[0]-} ]]; then piped=yes; fi
install_release "$@"
