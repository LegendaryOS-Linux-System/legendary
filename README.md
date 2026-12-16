# legendary

Narzędzie systemowe **LegendaryOS** napisane w **Z#**. Jedno polecenie do aktualizacji, cofania zmian, pakietów, edycji, wyglądu PxDE i diagnostyki
na atomowym systemie (Fedora Atomic: `rpm-ostree` + Flatpak).

```text
legendary status                       informacje o systemie, obrazie i wdrożeniach  (--json)
legendary update                       system (rpm-ostree) + aplikacje (Flatpak)
          --check | --reboot | --system | --apps | --no-flatpak
legendary rollback [--reboot]          powrót do poprzedniego obrazu
legendary pkg install|remove|list|reset      pakiety RPM doinstalowane na obraz
legendary app install|remove|list|search     aplikacje Flatpak (flathub)
legendary edition show|list|switch <for-desktops|for-servers> <classic|blue-environment>
legendary pxde status|apply|reset|wallpaper <nebula|skyline>
legendary terminal status|reset        konfiguracja WezTerm
legendary clean                        stare wdrożenia, cache, nieużywane runtime'y
legendary doctor                       diagnostyka (kod wyjścia 1 przy problemie krytycznym)
legendary completion bash              uzupełnianie poleceń
```
Opcje globalne: `-n/--dry-run` (pokaż polecenia, nic nie zmieniaj), `-y/--yes`, `--json`, `-q/--quiet`, `--no-color` (także `NO_COLOR`), `--lang pl|en` (także `LEGENDARY_LANG`, `LANG`).

Kody wyjścia: `0` ok, `1` błąd wykonania, `2` błędne użycie. `update`/`rollback`/`edition switch` przekazują kod polecenia, które zawiodło.

## Instalacja
```bash
sudo ./install.sh            # natywna binarka (zzc+gcc) albo launcher na zsi
./install.sh --script        # launcher + źródła w /usr/lib/legendary
DESTDIR=$PWD/rootfs ./install.sh   # do budowy obrazu
```
Potrzebne: `zsi` (https://github.com/Zenit-Linux/zsi) lub `zzc` + `gcc`. Biblioteka standardowa jest wbudowana w te narzędzia, więc `ZS_HOME` nie jest wymagane.

## Układ
| Plik | Rola |
|---|---|
| `src/main.zsharp` | parsowanie opcji (`Std.Args`), kontekst, pomoc, rozdzielnik poleceń |
| `src/ui.zsharp` | kolory, komunikaty PL/EN (`ui.t`), tabele, potwierdzenia |
| `src/sys.zsharp` | uruchamianie poleceń z `--dry-run`, `os-release`, stan `rpm-ostree status --json`, pamięć/dysk |
| `src/cmd_*.zsharp` | po jednym pliku na polecenie |
| `tests/run.sh` | testy na atrapach `rpm-ostree`/`flatpak`/KDE (109 asercji) |

## Bezpieczeństwo
Polecenia są uruchamiane **z tablicą argumentów, bez powłoki**, a nazwy pakietów i identyfikatory Flatpak są walidowane
(litery, cyfry, `. _ + -`, nie mogą zaczynać się od `-`). `rebase` przyjmuje tylko edycje i branche z listy. Zmiany wymagają potwierdzenia (`-y` je pomija).
Uwaga: `edition switch` używa `ostree-unverified-registry:` — przełącz na `ostree-image-signed:` po skonfigurowaniu podpisów obrazów.

## Testy
```bash
bash tests/run.sh path/to/zsi                       # interpreter
zzc src/main.zsharp -o build/legendary && LEGENDARY_BIN=build/legendary bash tests/run.sh   # natywnie
```
Testy sprawdzają wyjście, kody wyjścia i **dokładne** polecenia, jakie zostałyby uruchomione (atrapy zapisują wywołania do logu).

## Status
Przetestowane: wszystkie polecenia na atrapach (interpreter `zsi 0.3.0` i binarka z `zzc`), w tym PL/EN, `--json`, `--dry-run`, odmowy potwierdzeń.
**Nie testowane na prawdziwym systemie:** realne `rpm-ostree`/`flatpak`/`plasma-apply-*` (format `rpm-ostree status --json` odtworzony z dokumentacji),
obrazy `ghcr.io/legendaryos/...` (placeholder — zmień `LEGENDARY_REGISTRY`). Kolory nie są wyłączane automatycznie dla potoków (brak wykrywania TTY w Z# 0.3) — użyj `--no-color`.
