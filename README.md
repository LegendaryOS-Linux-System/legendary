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
legendary pxde status|apply [--layout]|default|reset|wallpaper <nebula|skyline>
legendary terminal status|reset        konfiguracja WezTerm
legendary login status|ask|auto [konto]     SDDM: pytanie o hasło czy autologowanie  (--json)
legendary tools status|list|verify|path|mount|umount|run     narzędzia HackerOS z obrazu squashfs  (--json)
legendary shell status|repair          zsh + Oh My Zsh + powerlevel10k (naprawa zapętlonego terminala)
legendary clean                        stare wdrożenia, cache, nieużywane runtime'y
legendary doctor                       diagnostyka (kod wyjścia 1 przy problemie krytycznym)
legendary completion bash|zsh          uzupełnianie poleceń
```
Opcje globalne: `--layout` (tylko `pxde apply`), `-n/--dry-run` (pokaż polecenia, nic nie zmieniaj), `-y/--yes`, `--json`, `-q/--quiet`, `--no-color` (także `NO_COLOR`), `--lang pl|en` (także `LEGENDARY_LANG`, `LANG`).

Kody wyjścia: `0` ok, `1` błąd wykonania, `2` błędne użycie. `update`/`rollback`/`edition switch` przekazują kod polecenia, które zawiodło.

## Nowe w 0.2.0
- **`legendary login`** — wybór „SDDM pyta o hasło” / „autologowanie” także po instalacji (zastępuje dawny `legendaryos-login`). Pierwszy wybór robisz w instalatorze Anaconda:
  „Wymagaj hasła do tego konta” zaznaczone = hasło, odznaczone = konto bez hasła = autologowanie (robi to `legendaryos-autologin.service`). `login auto` pyta o potwierdzenie
  (`-y` pomija), przyjmuje tylko zwykłe konta (UID 1000+, z powłoką), a `login ask` zgłasza autologin ustawiony w innych plikach SDDM, zamiast cicho go zostawić. Bez roota używa `sudo`.
  Edycja bez SDDM (for-servers): `login status` mówi, że nie ma czego przełączać (kod 1).
- **`legendary tools`** — narzędzia HackerOS: `/usr/share/HackerOS/hackeros-tools.squashfs` (h#, bit, hackerc, bytes, hedit, ngt, hco, getit). `status` pokazuje wersje (z pliku `VERSIONS`
  w obrazie, bez montowania, jeśli jest `unsquashfs`) i które wrappery są w `/usr/bin`; `verify` porównuje sumę obrazu ze wzorcem; `mount`/`umount` sterują `run-hackeros-tools.mount`;
  `run -- <narzędzie> [arg…]` uruchamia narzędzie przez wrapper (po `--` opcje nie są brane za opcje `legendary`). Edycja for-phones nie ma tych narzędzi — `tools` mówi to wprost.
- **`legendary shell`** — wykrywa uszkodzone `~/.zshrc`, `~/.p10k.zsh` (kopia `.zshrc` wczytująca samą siebie → terminal wisi na „Loading terminal…”) i brak `~/.oh-my-zsh`;
  `repair` przywraca je z `/etc/skel`, stare zostawiając jako `*.bak`.
- **`legendary pxde default`** — czy PxDE jest motywem domyślnym (systemowo w `/etc/xdg/kdeglobals` i u Ciebie); `pxde apply --layout` resetuje też układ panelu.
- **`legendary doctor`** sprawdza dodatkowo: motyw domyślny, tryb logowania, obraz narzędzi HackerOS (z sumą), powłokę.
- **`legendary completion zsh`** — LegendaryOS używa zsh; `install.lua` instaluje `_legendary` do `/usr/share/zsh/site-functions`.
- Poprawki: edycję z `os-release` czyta z `LEGENDARYOS_EDITION` (tak zapisuje `finalize.lua`), domyślny rejestr dla `edition switch` to `ghcr.io/legendaryos-linux-system`,
  `--` przekazuje argumenty do polecenia, testowe zrzuty `rpm-ostree status` mają prawdziwe nazwy obrazów (`legendaryos-for-desktops`).

Zmienna `LEGENDARY_ROOT=katalog` kieruje odczyt i zapis `login`, `tools`, `shell` (`/etc`, `/usr`, `/var`) do wskazanego katalogu — tak działają testy.

## Instalacja
```bash
sudo ./install.lua           # natywna binarka (zzc+gcc) albo launcher na zsi  (skrypt Lua, wymaga interpretera `lua`)
./install.lua --script       # launcher + źródła w /usr/lib/legendary
DESTDIR=$PWD/rootfs ./install.lua   # do budowy obrazu
```
Potrzebne: `zsi` (https://github.com/Zenit-Linux/zsi) lub `zzc` + `gcc`. Biblioteka standardowa jest wbudowana w te narzędzia, więc `ZS_HOME` nie jest wymagane.

## Układ
| Plik | Rola |
|---|---|
| `src/main.zsharp` | parsowanie opcji (`Std.Args`), kontekst, pomoc, rozdzielnik poleceń |
| `src/ui.zsharp` | kolory, komunikaty PL/EN (`ui.t`), tabele, potwierdzenia |
| `src/sys.zsharp` | uruchamianie poleceń z `--dry-run`, `os-release`, stan `rpm-ostree status --json`, pamięć/dysk |
| `src/cmd_*.zsharp` | po jednym pliku na polecenie |
| `tests/run.lua` | testy (skrypt Lua) na atrapach `rpm-ostree`/`flatpak`/KDE (187 asercji) |

## Bezpieczeństwo
Polecenia są uruchamiane **z tablicą argumentów, bez powłoki**, a nazwy pakietów i identyfikatory Flatpak są walidowane
(litery, cyfry, `. _ + -`, nie mogą zaczynać się od `-`). `rebase` przyjmuje tylko edycje i branche z listy. Zmiany wymagają potwierdzenia (`-y` je pomija).
Uwaga: `edition switch` używa `ostree-unverified-registry:` — przełącz na `ostree-image-signed:` po skonfigurowaniu podpisów obrazów.

## Testy
```bash
lua tests/run.lua path/to/zsi                       # interpreter
zzc src/main.zsharp -o build/legendary && LEGENDARY_BIN=build/legendary lua tests/run.lua   # natywnie
```
Testy sprawdzają wyjście, kody wyjścia i **dokładne** polecenia, jakie zostałyby uruchomione (atrapy zapisują wywołania do logu).

## Status
Przetestowane: wszystkie polecenia na atrapach (interpreter `zsi 0.3.0` i binarka z `zzc` v0.1; 187/187 asercji w obu trybach), w tym PL/EN, `--json`, `--dry-run`, odmowy potwierdzeń.
**Nie testowane na prawdziwym systemie:** realne `rpm-ostree`/`flatpak`/`plasma-apply-*` (format `rpm-ostree status --json` odtworzony z dokumentacji),
obrazy w `ghcr.io/legendaryos-linux-system/...` (zmień `LEGENDARY_REGISTRY`, jeśli publikujesz gdzie indziej); działanie `login`/`tools` z prawdziwym SDDM i prawdziwym obrazem w systemie; skrypt uzupełniania zsh sprawdzony tylko składniowo (`zsh -n`). Kolory nie są wyłączane automatycznie dla potoków (brak wykrywania TTY w Z# 0.3) — użyj `--no-color`.
