#!/usr/bin/env bash
set -euo pipefail
umask 077
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
language=${AI_KARILAA_LANGUAGE:-${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}}
say() {
  case "$language" in ru*) printf '%s' "$2" ;; uk*) printf '%s' "$3" ;; *) printf '%s' "$1" ;; esac
}
[[ $EUID != 0 && -x core/ka-client ]] || { echo 'Run ~/.local/lib/ai-karilaa/access.sh as your regular user.' >&2; exit 1; }
option=
if [[ -f access.env ]] && grep -qx 'AI_KARILAA_OPTIONS=--enable-full-access' access.env; then
  say 'Turn off Full access and restart the client?' 'Отключить полный доступ и перезапустить клиент?' 'Вимкнути повний доступ і перезапустити клієнт?'
else
  say 'Full access lets the website and potentially its owner run commands, use the network and change any file your account can edit, without asking again.' \
      'С полным доступом сайт и, возможно, его владелец смогут без подтверждения выполнять команды, использовать сеть и изменять любые доступные вам файлы.' \
      'З повним доступом сайт і, можливо, його власник зможуть без підтвердження виконувати команди, використовувати мережу й змінювати будь-які доступні вам файли.'
  for seconds in 5 4 3 2 1; do printf ' %s' "$seconds"; sleep 1; done
  printf '\n'
  say 'Enable Full access and restart the client?' 'Включить полный доступ и перезапустить клиент?' 'Увімкнути повний доступ і перезапустити клієнт?'
  option=--enable-full-access
fi
read -r -p ' [y/N] ' answer
[[ "$answer" =~ ^(y|Y|yes|Yes|да|так)$ ]] || exit 0
file=$(mktemp ./access.XXXXXXXX)
trap 'rm -f -- "$file"' EXIT
printf 'AI_KARILAA_OPTIONS=%s\n' "$option" > "$file"
mv -- "$file" access.env
systemctl --user restart ai-karilaa.service
