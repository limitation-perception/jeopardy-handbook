# Сканери: що запускати, коли і що з цього — бан

`scripts/kothscan.sh` — CLI-адаптація [tottfiy/course-work](https://github.com/tottfiy/course-work) (FastAPI-сканер на 18 тулз). Веб-UI там не потрібен: на етапі треба одна команда і один лог.

Задіяно **всі 18**: `nmap · linpeas · LinEnum · MasScan · nikto · dalfox · WPscan · Trufflehog · Lynis · Rkhunter · chkrootkit · ClamAV · Bandit · Semgrep · Trivy · Nuclei · WhatWeb · TestSSL`.
Єдине відхилення: `MasScan` не викликається в основному потоці — `nmap -p-` дає ту саму картину без ризику перевантажити спільну мережу (див. таблицю нижче).

```bash
./kothscan.sh -l                                   # що взагалі стоїть на Kali
./kothscan.sh -H 10.0.<G>0.10 -b web                 # поверхня сервісу
./kothscan.sh -H 10.0.<G>0.10 -b host -U root        # локальні перевірки через ssh
./kothscan.sh -b code -d /tmp/app                  # вихідники (після того, як дістали їх з цілі)
./summarize.sh ./runs/<ts>                         # стиснути все у 60 рядків
```

## Пріоритет на етапі (60 хв)

| Хв | Що | Команда | Навіщо |
|---|---|---|---|
| 0–3 | порт-скан | `nmap -Pn -sV -sC -p- --min-rate 1000` | один сервіс = одна дірка, більше нічого не треба |
| 3–6 | фінгерпринт | `whatweb -a 3`, `curl -i /` | фреймворк і версія визначають, який PoC шукати |
| 6–12 | CVE-матч | `nuclei -severity critical,high` | готові експлойти для відомого софту |
| 12–20 | dirs / файли | `ffuf` + `probes` | `/backup.zip`, `/.git/config`, `/king.txt` — найшвидший шлях до root |
| 20–30 | експлойт або креденшели | `nikto`, `dalfox`, `wpscan` | XSS/SQLi/дефолтні логіни |
| 30–60 | тримаємо гору | `deploy.sh` + `kothmon.sh` | очки йдуть за володіння, не за скани |

## Легальність кожного інструмента (правила 3.3–3.9)

| Тула | Дозволено? | Умова |
|---|---|---|
| `nmap` по своїй цілі | так | `--min-rate 1000` максимум, без `-T5` і `--script flood` |
| `nmap` по `10.0.<*>0.0/24` (чужі групи) | **ні** | ⚠ бан: 3.3/3.9 — чужа інфраструктура і DoS-ефект на всю групу. Скануй лише свій `10.0.<G>0.10` |
| `nmap` по платформі, VPN-шлюзу | **ні** | ⚠ бан: 1.4 — баг у платформі звітуєш, а не атакуєш |
| `masscan` | обережно | на своїй цілі ок (≤2000 pps), по `/24` — бан; у скрипті не використовується навмисно |
| `nikto` | так | `-maxtime` обовʼязковий, щоб не висів годинами |
| `nuclei` | так | `-tags cve,exposure,misconfig,default-login` + `-exclude-tags dos,fuzz`; `-rate-limit 60` |
| `nuclei` з тегами `dos`, `fuzz`, `intrusive` | **ні** | ⚠ бан: 3.3 — флуд і деструктивні шаблони |
| `ffuf`/`gobuster` | так | `-rate 40`, тільки список слів, без `-w` на 10M рядків |
| `wpscan` | так | `--stealthy` не допоможе, але й нешкідливо; без `--passwords` брутфорсу |
| `dalfox` | так | `--skip-bav` (без brute-force verification) |
| `testssl.sh` | так | лише TLS-аудит, нічого не ламає |
| `lynis --pentest` | так | read-only аудит на цілі |
| `rkhunter`/`chkrootkit` | так | перевірка хост-цілісності, читає тільки |
| `semgrep`/`bandit`/`trivy`/`trufflehog` | так | статичний аналіз коду, на цілі нічого не змінює |
| `linpeas` | так | але **пиши в `/tmp`**, не в `/root`: `/root` — оцінюваний каталог |
| `sqlmap --risk 3 --level 5` | **ні** | ⚠ бан: 3.9 — «брутфорс і велике навантаження». `--risk 1 --level 1` на своїй цілі — сіра зона, тримай `--threads 1` |
| `hydra`/`medusa`/`ncrack` | **ні** | ⚠ бан: 3.9 — прямий брутфорс. Паролі з конфігів — так |
| `responder`/`mitm6`/`ntlmrelayx` | **ні** | ⚠ бан: 3.3 — отруєння спільної мережі, зачепить усі три команди й платформу |
| `arp-spoof`, `ettercap` | **ні** | те саме |
| `zap`/`burp` active scan | обережно | на своїй цілі з малою паралельністю; краще `-t 1` |

## Що робити з результатом

`summarize.sh` виводить фіксований порядок: сервіси → фінгерпринт → nuclei critical/high → шляхи → креденшели → privesc-сигнали. Далі:

1. Будь-який **nuclei critical/high** — перевіряй руками одним `curl`; шаблон буває false positive.
2. Будь-який **файл з паролем** — одразу `sudo -l` і `su`, це найдешевший root.
3. Будь-який **`.git/config` / `.env` / `backup.zip`** — тягни, дивись історію комітів: там ключі й SQL.
4. Будь-який **`NOPASSWD`** — root за секунду; після цього не скануй далі, а став `deploy.sh`.

## Встановлення тулз на Kali

```bash
[Kali] scp scripts/install-tools.sh kali@host:~/  # або через push.sh
[Kali] sudo ./install-tools.sh                    # lynis rkhunter chkrootkit testssl dalfox semgrep bandit trivy trufflehog linpeas
```

На цій VM (перевірено 2026-11-13) вже є: `nmap masscan nikto nuclei ffuf whatweb gobuster wpscan docker pip3`, `seclists` і `wordlists`. Бракують `testssl.sh dalfox semgrep bandit trivy trufflehog lynis rkhunter chkrootkit linpeas` — `install-tools.sh` їх і ставить. `trivy` через docker-обгортку: без нового apt-репозиторію.
