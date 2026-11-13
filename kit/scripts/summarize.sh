#!/bin/bash
# summarize.sh — turn a kothscan run directory into a one-screen triage list.
#
#   ./summarize.sh ./runs/20261114-101500
#
# Deliberately dumb and dependency-free: greps each tool's output for the
# lines that actually decide what to attack next, in a fixed priority order.
# No parsing of every scanner's JSON — at stage speed the top hits matter.
set -u
D=${1:-}
[ -d "$D" ] || { echo "usage: summarize.sh <run-dir>" >&2; exit 2; }

shopt -s nullglob
hdr() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
hit() { sed 's/^/  /'; }

hdr "critical services (nmap-host/web)"
for f in "$D"/nmap-host.txt "$D"/nmap-web.txt; do
  [ -f "$f" ] || continue
  grep -E '^[0-9]+/tcp' "$f" | grep -v closed | grep -v filtered | hit
done

hdr "web server fingerprints"
[ -f "$D"/whatweb.txt ] && grep -vE '^\s*$' "$D"/whatweb.txt | head -5 | hit

hdr "nuclei: exploitable (critical/high)"
if [ -f "$D"/nuclei.txt ]; then
  python3 - "$D"/nuclei.txt <<'PY' 2>/dev/null | hit
import json,sys
for line in open(sys.argv[1],encoding='utf-8',errors='replace'):
    line=line.strip()
    if not line.startswith('{'): continue
    try: d=json.loads(line)
    except Exception: continue
    sev=(d.get('info') or {}).get('severity','')
    if sev not in ('critical','high'): continue
    print(f"[{sev}] {(d.get('info') or {}).get('name','?')} {d.get('matched-at','')}")
PY
else echo "  (no nuclei output)"; fi

hdr "nikto: interesting findings"
[ -f "$D"/nikto.txt ] && grep -E '^\+ ' "$D"/nikto.txt | grep -viE 'no cgi|0 item|target ip|target hostname|target port|platform|start time|end time' | head -20 | hit

hdr "dalfox: XSS"
[ -f "$D"/dalfox.txt ] && grep -E '^\[V\]|POC|Verified' "$D"/dalfox.txt | head -10 | hit

hdr "directory hits"
[ -f "$D"/ffuf-dirs.txt ] && head -25 "$D"/ffuf-dirs.txt | hit

hdr "quick probes (non-404)"
[ -f "$D"/probes.txt ] && hit <"$D"/probes.txt

hdr "linux privesc: sudo / caps / suid"
for f in "$D"/enum-core.txt "$D"/suid.txt; do
  [ -f "$f" ] || continue
  grep -E 'NOPASSWD|cap_(setuid|setgid|sys_admin|dac_read)|^/.*(bash|sh|python|perl|find|vim|tar|nmap|less|more|awk|env|cp|mv)$' "$f" | head -15 | hit
done

hdr "linpeas: top red/yellow"
[ -f "$D"/linpeas.txt ] && grep -aE '\[CVE|SUID|sudo|Capabilit|Writable|password' "$D"/linpeas.txt | head -25 | hit

hdr "webshells / AV hits (clamav)"
[ -f "$D"/clamav-webshells.txt ] && grep -vE 'clamscan absent|^$' "$D"/clamav-webshells.txt | head -10 | hit

hdr "LinEnum: high-signal lines"
[ -f "$D"/linenum.txt ] && grep -aiE '\[\+\].*(SUID|sudo|writable|cron|password|ssh)' "$D"/linenum.txt | head -12 | hit

hdr "writable cron / units"
[ -f "$D"/cron-writable.txt ] && grep -vE '^total|^d' "$D"/cron-writable.txt | head -12 | hit

hdr "credential-looking files"
[ -f "$D"/creds-hunt.txt ] && head -20 "$D"/creds-hunt.txt | hit

hdr "rootkit signals"
for f in "$D"/rootkit.txt "$D"/linpeas.txt; do
  [ -f "$f" ] || continue
  grep -aiE 'infected|suspicious|rootkit|warning' "$f" | head -10 | hit
done

hdr "secrets (trufflehog)"
[ -f "$D"/trufflehog.txt ] && grep -aE '"DetectorName"|"Raw"' "$D"/trufflehog.txt | head -10 | hit

hdr "code: high/error findings"
for f in "$D"/semgrep.txt "$D"/bandit.txt "$D"/trivy.txt; do
  [ -f "$f" ] || continue
  echo "  -- $f"
  grep -aoE '"(rule_id|test_id|VulnerabilityID|Severity)": *"[^"]*"' "$f" | sort | uniq -c | sort -rn | head -8 | hit
done
echo
