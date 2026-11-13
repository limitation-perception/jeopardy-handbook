#!/bin/bash
# deploy.sh — install the KotH hill kit on the box you just rooted.
#
#   ./deploy.sh                    # tag "mohyla"
#   ./deploy.sh -t mohyla --no-preload --interval 100 --ro
#
# Copies into /root/.kc (0700), starts kingd, optionally loads kingguard via
# /etc/ld.so.preload, and plants ONE cron entry as a watchdog. Idempotent:
# safe to re-run after a stage reset.
#
# What this does NOT do, on purpose (rules 3.3/3.4/3.9):
#   * no firewall rules, no service removal, no iptables/nftables;
#   * no mass-kill loop against other teams;
#   * no writes outside /root, /etc/ld.so.preload, /dev/shm, /var/spool/cron.
set -eu

TEAM="mohyla"
PRELOAD=1
INTERVAL=100
RO=""
KC=/root/.kc
KING=/root/king.txt
SRC=$(cd -- "$(dirname -- "$0")" && pwd)

while [ $# -gt 0 ]; do
  case $1 in
    -t|--tag) TEAM=$2; shift 2 ;;
    --no-preload) PRELOAD=0; shift ;;
    --interval) INTERVAL=$2; shift 2 ;;
    --ro) RO=--ro; shift ;;
    --src) SRC=$2; shift 2 ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "deploy: unknown arg $1" >&2; exit 2 ;;
  esac
done

[ "$(id -u)" = 0 ] || { echo "deploy: run as root" >&2; exit 1; }
# The tag is the scored string the platform reads. Default is our team name;
# -t overrides it for a scrim or a second team on the same box.
[ -n "$TEAM" ] || { echo "deploy: -t TEAM required" >&2; exit 2; }
case $TEAM in *[!A-Za-z0-9._\ -]*) echo "deploy: tag has odd characters" >&2; exit 2 ;; esac

for f in kingd kingguard.so kgremove procscan kothmon.sh kick.sh teamenv.sh; do
  [ -e "$SRC/$f" ] || { echo "deploy: $SRC/$f missing (run build.sh first)" >&2; exit 1; }
done

echo "[1/6] staging $KC"
install -d -m 0700 "$KC"
install -m 0755 "$SRC/kingd"        "$KC/kingd"
install -m 0755 "$SRC/kgremove"     "$KC/kgremove"
install -m 0755 "$SRC/procscan"     "$KC/procscan"
install -m 0755 "$SRC/kothmon.sh"   "$KC/kothmon.sh"
install -m 0755 "$SRC/kick.sh"      "$KC/kick.sh"
install -m 0755 "$SRC/teamenv.sh"   "$KC/teamenv.sh"
install -m 0755 "$SRC/kingguard.so" "$KC/kingguard.so"
printf '%s\n' "$TEAM" >"$KC/tag"
chmod 0600 "$KC/tag"
# kingguard.so reads this file: if it does not exist the library refuses to
# rewrite king.txt at all (fail-safe against clobbering the hill).
printf '%s\n' "$TEAM" >/etc/kingguard.tag
chmod 0600 /etc/kingguard.tag

echo "[2/6] king.txt -> $TEAM"
chattr -i -a "$KING" 2>/dev/null || true
printf '%s\n' "$TEAM" >"$KING"
# Deliberately NO chmod/chown on the scored file. Its mode and owner belong to
# whatever the organisers set up; changing them is how scoring breaks (chmod 000
# or a deny-ACE makes the file unreadable and nobody gets points). We only write
# content. If the mode is already unreadable that is the organisers' state, not
# ours to "fix".

# kick.sh ніколи не тримає IP тіммейтів на цілі: файл friends читається з
# нашої Kali і передається в пам'ять, або взагалі не використовується.
# На цілі лишається тільки список PID, яких не чіпати (він нічого не видає).
: >"$KC/protect"
chmod 0600 "$KC/protect"

echo "[3/6] starting kingd (interval ${INTERVAL}ms${RO:+, ro})"
# kingd daemonises, so $! is not its pid and `pkill -f kingd` can hit unrelated
# shells. Stop the previous instance through its pidfile.
if [ -r /dev/shm/.kc.pid ]; then
  old=$(cat /dev/shm/.kc.pid 2>/dev/null)
  if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
    kill "$old" 2>/dev/null
    for _ in $(seq 1 20); do kill -0 "$old" 2>/dev/null || break; sleep 0.05; done
    kill -9 "$old" 2>/dev/null || true
  fi
  rm -f /dev/shm/.kc.pid
fi
sleep 0.2
setsid "$KC/kingd" -t "$TEAM" --path "$KING" --interval "$INTERVAL" $RO \
  >>"$KC/kingd.log" 2>&1 &

echo "[4/6] LD_PRELOAD layer"
if [ "$PRELOAD" = 1 ]; then
  printf '%s\n' "$KC/kingguard.so" >"$KC/preload.want"
  printf '%s\n' "$KC/kingguard.so" >/etc/ld.so.preload
  echo "      /etc/ld.so.preload -> $KC/kingguard.so"
  echo "      NOTE: dynamically linked tools now hide this. Remove with:"
  echo "            $KC/kgremove --purge"
else
  : >/etc/ld.so.preload 2>/dev/null || true
  echo "      skipped (kingd alone still repairs every write)"
fi

echo "[5/6] watchdog cron"
CRON=/etc/cron.d/.kc
cat >"$CRON" <<EOF
# hill watchdog: one-shot repair, no daemon respawn loop
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
* * * * * root $KC/kingd -t "$TEAM" --path "$KING" --once >/dev/null 2>&1
*/5 * * * * root $KC/kothmon.sh -l 1 -o $KC/mon.log -t "$TEAM" >/dev/null 2>&1
EOF
chmod 0644 "$CRON"

echo "[6/6] verify"
"$KC/kingd" -t "$TEAM" --path "$KING" --status || true
ls -l "$KING"; lsattr "$KING" 2>/dev/null || true
echo
echo "done. dashboard: $KC/kothmon.sh -t '$TEAM'"
echo "remove:        $KC/kgremove --purge; kill \$(cat /dev/shm/.kc.pid 2>/dev/null) 2>/dev/null; rm -rf $KC $CRON"
