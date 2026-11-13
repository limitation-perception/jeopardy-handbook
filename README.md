# koth-handbook

Матеріали команди до BEST CTF '26 (Львів, 14.11.2026) — King of the Hill, 5 етапів x 1 год,
3 команди на одній машині. Ціль етапу: root і утримання `/root/king.txt` (Linux) або
еквівалента (Windows).

| Файл | Що це |
|---|---|
| [`koth_handbook.md`](koth_handbook.md) | базовий довідник по KotH, 15 блоків |
| [`koth_handbook_windows.md`](koth_handbook_windows.md) | те саме під Windows |
| [`koth_map.html`](koth_map.html) / [`koth_map_windows.html`](koth_map_windows.html) | візуальні мапи |
| [`kit/`](kit/) | робочий комплект: демон-утримувач гори, preload-гард, моніторинг, сканери, доки |

## kit/ — швидкий старт

```bash
git clone https://github.com/vrkvlv/koth-handbook && cd koth-handbook/kit

./build.sh                                  # зібрати все статично в dist/
sudo TAG=TEAM ./build.sh --check            # + повний тест-набір (пише /root/king.txt)
bash scripts/push.sh --dest kali@IP -i ~/.ssh/key   # доставити на Kali
```

Далі на цілі: `cd /root/.kc && bash deploy.sh -t 'TEAM'`, потім `kothmon.sh -t TEAM`.

Деталі, доказова база і межі — у [`kit/README.md`](kit/README.md).
Таймлайн етапу — [`kit/docs/PLAYBOOK.md`](kit/docs/PLAYBOOK.md).
