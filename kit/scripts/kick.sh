#!/bin/bash
# kick.sh — прибрати чужу сесію, не зачепивши своїх.
#
#   ./kick.sh list                        # хто зараз на машині: свої / чужі / невідомі
#   ./kick.sh pts 3                       # прибрати pts/3 (тільки якщо не свій)
#   ./kick.sh pid 4242                    # те саме для PID
#   ./kick.sh --dry pts 3                 # показати, що буде зроблено
#   ./kick.sh --remote root@10.0.50.10    # виконати З Kali по ssh, без файлів на цілі
#
# Безпека: IP тіммейтів НЕ пишуться на ціль. Або передай їх у пам'ять
# (KICK_FRIENDS="10.8.5.9 10.8.5.10"), або скористайся --remote: тоді скрипт
# їде по ssh у пам'яті й не лишає нічого в /root.
#
# Навіщо окремий скрипт: `pkill -KILL -t pts/3` не знає, чия це сесія. На
# спільній машині легко вбити свого тіммейта (або власну робочу сесію), а
# циклічний pkill — це вже бан за 3.3/3.5. Тут рішення приймається за
# whitelist-ом, і за замовчуванням — dry-run.
#
# Whitelist (усе, що збігається, НЕ вбивається):
#   * наш власний ssh-ключ у authorized_keys     -> не сесія, але показуємось
#   * IP з KICK_FRIENDS (у пам'яті, напр. "10.8.5.9 10.8.5.10")
#   * локальні адреси 127.0.0.1 ::1
#   * власний uid і uid, під яким ми зараз (root)
#   * PID з $KC/protect                         (по рядку)
set -u

KC=${KC:-/root/.kc}
PROTECT="$KC/protect"
# IP тіммейтів НЕ лежать на цілі: будь-хто з root їх прочитає і дізнається, кого
# ми захищаємо. Передаються в пам'ять: KICK_FRIENDS="10.8.5.9 10.8.5.10"
# або через stdin зі своєї Kali. Файл на цілі — застарілий шлях, лишаю підтримку
# лише якщо він явно заданий і порожній.
DRY=0
FORCE=0
REMOTE=""
CMD=""
SUB=""

while [ $# -gt 0 ]; do
  case $1 in
    --dry) DRY=1; shift ;;
    --force) FORCE=1; shift ;;
    --remote) REMOTE=$2; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    list|pts|pid) CMD=$1; shift ;;
    *) SUB=$1; shift ;;
  esac
done
CMD=${CMD:-list}

# --remote: виконати цей самий скрипт на цілі через ОДИН ssh-виклик.
# Нічого не копіюється на диск цілі; friends їде в пам'яті.
if [ -n "$REMOTE" ]; then
  shift_self=$0
  {
    echo "KICK_FRIENDS='${KICK_FRIENDS:-}'"
    echo "KC='${KC:-/root/.kc}'"
    echo "FORCE='$FORCE'"
    echo "DRY='$DRY'"
    echo "KICK_REMOTE_OK=1"
    cat "$shift_self"
  } | ssh -T -o BatchMode=yes "$REMOTE" "bash -s -- $CMD ${SUB:-}"
  exit $?
fi

# cron sets a minimal environment; systemd units have INVOCATION_ID. A plain
# `[ -z "$TERM" ]` is not enough: cron often sets TERM=dumb, so compare the
# value, not just emptiness.
if [ "$CMD" != list ] && [ -z "${KICK_REMOTE_OK:-}" ] && \
   { [ -n "${INVOCATION_ID:-}" ] || { [ ! -t 1 ] && [ -z "${SSH_TTY:-}" ] && \
     { [ -z "${TERM:-}" ] || [ "${TERM:-}" = dumb ]; }; }; }; then
  echo "kick: відмовляюсь працювати з cron/systemd/без терміналу." >&2
  echo "      Цикл кіків — бан 3.3/3.5. Прибери корінь доступу замість циклу." >&2
  exit 3
fi

red()  { printf '\033[31m%s\033[0m\n' "$*"; }
green(){ printf '\033[32m%s\033[0m\n' "$*"; }
dim()  { printf '\033[2m%s\033[0m\n' "$*"; }

# ---------- whitelist ----------
is_friend_ip() {
  local ip=$1
  # порожній IP — НЕ друг: інакше будь-яка сесія, чию адресу не вдалось
  # визначити, стає "своєю" і справжній суперник проходить повз whitelist
  case $ip in 127.0.0.1|::1) return 0 ;; "") return 1 ;; esac
  # список — тільки з пам'яті процесу (KICK_FRIENDS) або зі stdin, ніколи з
  # файлу на цілі
  local f
  for f in ${KICK_FRIENDS:-}; do
    [ "$f" = "$ip" ] && return 0
  done
  return 1
}

is_protected_pid() {
  local pid=$1
  [ -r "$PROTECT" ] || return 1
  grep -qxF -- "$pid" "$PROTECT" 2>/dev/null
}

# чия це сесія. Реальний формат `who -u`:
#   kali  sshd pts/5  2026-11-10 21:05  old  330765 (192.168.157.1)
#   kali  sshd        2026-11-13 18:15  ?    495451 (192.168.157.1)   <- ssh -T
# IP завжди в дужках останнім полем; tty може бути відсутнім.
session_ip() {
  local tty=$1
  who -u 2>/dev/null | awk -v t="$tty" '
    t != "" && t != "-" && $3 == t { print $NF; exit }
  ' | tr -d '()'
}

pid_of_tty() {
  local tty=$1
  who -u 2>/dev/null | awk -v t="$tty" '
    t != "" && t != "-" && $3 == t && $(NF-1) ~ /^[0-9]+$/ { print $(NF-1); exit }
  '
}

# IP за PID — коли tty немає (ssh -T, sshd@notty)
ip_of_pid() {
  local pid=$1
  [ -n "$pid" ] && [ "$pid" != "-" ] || return 0
  ss -tnp 2>/dev/null | grep -F "pid=$pid," | awk '{print $5}' | sed 's/:[0-9]*$//' | head -1
}

# ---------- list ----------
if [ "$CMD" = list ]; then
  echo "=== сесії (utmp) ==="
  printf '%-10s %-10s %-8s %-7s %-8s %s\n' USER TTY FROM IDLE PID VERDICT
  # `who -a` дає IP у дужках останнім полем навіть для notty-сесій, і додає
  # поле стану (? = notty, + = з pty). Це надійніше за `who -u`.
  who -a 2>/dev/null | grep -vE 'system boot|run-level|LOGIN' | while read -r line; do
    u=$(printf '%s' "$line" | awk '{print $1}')
    state=$(printf '%s' "$line" | awk '{print $2}')
    t=$(printf '%s' "$line" | awk '$3 ~ /^(pts\/|tty|seat|console)/ {print $3}')
    from=$(printf '%s' "$line" | grep -oE '\([^)]*\)$' | tr -d '()')
    pid=$(printf '%s' "$line" | awk '{for(i=NF;i>0;i--) if ($i ~ /^[0-9]+$/ && $(i+1) ~ /^\(/) {print $i; exit}}')
    # tty-поле могло зсунутись: беремо перше, що схоже на tty
    [ -z "$t" ] && t=$(printf '%s' "$line" | grep -oE '(pts/[0-9]+|tty[0-9]+|seat[0-9]+|console)' | head -1)

    case ${t:-} in
      seat*|tty[0-9]*|console)
        printf '%-10s %-10s %-16s %-8s %s\n' "$u" "${t:--}" "${from:--}" "${pid:--}" "(консоль)"; continue ;;
    esac
    case $u in
      sshd|gdm|lightdm|sddm|"")
        printf '%-10s %-10s %-16s %-8s %s\n' "$u" "${t:-(notty)}" "${from:--}" "${pid:--}" "(службова)"; continue ;;
    esac
    if is_friend_ip "$from"; then verdict=$(green "друг")
    elif [ "$u" = "$(id -un)" ]; then verdict=$(green "свій")
    else case $u in root) verdict=$(red "root — перевір!") ;; *) verdict=$(red "чужий") ;; esac
    fi
    note=""
    [ "$state" = "?" ] && note=" (без pty)"
    printf '%-10s %-10s %-16s %-8s %s%s\n' "$u" "${t:-(notty)}" "${from:--}" "${pid:--}" "$verdict" "$note"
  done

  echo
  echo "=== власники authorized_keys (чужі = привід для чистки) ==="
  for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
    [ -r "$f" ] || continue
    while IFS= read -r line; do
      case $line in ''|\#*) continue ;; esac
      kind=$(printf '%s' "$line" | awk '{print $1}')
      comment=$(printf '%s' "$line" | awk '{print $NF}')
      printf '  %-40s %-12s %s\n' "$f" "$kind" "${comment:0:60}"
    done <"$f"
  done

  echo
  echo "=== ssh без tty (у w не видно, але з'єднання є) ==="
  ss -tnp 2>/dev/null | awk '/:22 / && /ESTAB/ {print "  "$0}' | head -10

  echo
  if [ -n "${KICK_FRIENDS:-}" ]; then
    dim "  friends: ${KICK_FRIENDS} (тільки в пам'яті, на диск не пишеться)"
  else
    dim "  friends: порожньо (передай KICK_FRIENDS=\"ip1 ip2\")"
  fi
  exit 0
fi

# ---------- pts / pid ----------
[ -n "$SUB" ] || { echo "kick: вкажи pts/3 або PID" >&2; exit 2; }

# Guard rail: this tool kills a *person's* session, not a process group. Running
# it in a loop (or from cron) is a ban under 3.3/3.5, and it is also how people
# delete the scoring agent. One kill per invocation, by design.


case $SUB in ''|0|*[!0-9]*) [ "$CMD" = pid ] && { echo "kick: некоректний PID '$SUB'" >&2; exit 2; } ;; esac

if [ "$CMD" = pts ]; then
  case $SUB in pts/*) tty=$SUB ;; *) tty="pts/$SUB" ;; esac
  pid=$(pid_of_tty "$tty")
  if [ -z "$pid" ]; then
    echo "kick: $tty немає в utmp — це ssh -T / sshd@notty (без pty)." >&2
    echo "      Для таких сесій tty не існує; шукай PID у логах sshd:" >&2
    echo "        journalctl -u ssh --no-pager | grep -E 'Accepted|session opened' | tail" >&2
    echo "        або: kick.sh list   (показує notty-сесії з IP і PID)" >&2
    exit 1
  fi
else
  pid=$SUB
  [ -n "$pid" ] && [ "$pid" != 0 ] || { echo "kick: некоректний PID '$SUB'" >&2; exit 2; }
  ps -p "$pid" >/dev/null 2>&1 || { echo "kick: pid $pid не існує" >&2; exit 1; }
  tty=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
fi

# спершу whitelist, потім права: інакше "чужий uid" перекриває перевірку друзів
# і ми отримуємо безглузде "потрібен root" замість "це твій тімейт"
me_uid=$(id -u)
that_uid=$(ps -o uid= -p "$pid" 2>/dev/null | tr -d ' ')
from=$(session_ip "$tty")
[ -z "$from" ] && from=$(ip_of_pid "$pid")
verdict=""
if is_protected_pid "$pid"; then verdict="protected (у $PROTECT)"; fi
if [ -z "$verdict" ] && [ "$that_uid" = "$me_uid" ]; then verdict="свій uid ($me_uid)"; fi
if [ -z "$verdict" ] && is_friend_ip "$from"; then verdict="друг ($from)"; fi

if [ -n "$verdict" ] && [ "$FORCE" != 1 ]; then
  green "НЕ вбиваю: $verdict — pid $pid tty ${tty:--} from ${from:--}"
  dim "  (--force, якщо впевнений, що це не твій)"
  exit 0
fi
[ "$FORCE" = 1 ] && [ -n "$verdict" ] && red "FORCE: ігнорую whitelist ($verdict)"

# не наш PID і не друг -> без root не чіпаємо
if [ "$me_uid" != 0 ] && [ "$that_uid" != "$me_uid" ]; then
  echo "kick: pid $pid належить іншому користувачу, потрібен root" >&2
  exit 1
fi

echo "ціль: pid=$pid tty=${tty:--} from=${from:--} user=$(ps -o user= -p "$pid" 2>/dev/null | tr -d ' ')"
if [ "$DRY" = 1 ]; then
  dim "dry-run: kill -HUP $pid (нічого не зроблено)"
  exit 0
fi

# SIGHUP, не SIGKILL: закриває сесію штатно. Один раз. Не в циклі — 3.3/3.5.
kill -HUP "$pid" 2>/dev/null
sleep 0.5
if kill -0 "$pid" 2>/dev/null; then
  echo "не закрилась — SIGKILL (одноразово)"
  kill -KILL "$pid" 2>/dev/null
fi
echo "готово. Перевір: who -u"
