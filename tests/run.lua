#!/usr/bin/env bash
# Testy legendary: uruchamiają narzędzie pod `zsi` z atrapami rpm-ostree/flatpak/KDE w PATH i sprawdzają
# wyjście, kody wyjścia oraz dokładnie jakie polecenia zostałyby wykonane.
#   tests/run.sh [ścieżka-do-zsi]       interpreter (ZS_HOME wskazuje repo Z#, jeśli stdlib nie jest zainstalowane)
#   LEGENDARY_BIN=build/legendary tests/run.sh    ten sam zestaw na skompilowanej binarce (zzc)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$HERE")"
ZSI="${1:-${ZSI:-zsi}}"
SRC="$ROOT/src/main.zsharp"
if [ -n "${LEGENDARY_BIN:-}" ]; then CMD=("$LEGENDARY_BIN"); else CMD=("$ZSI" "$SRC"); fi
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/home"
export FAKE_LOG="$T/calls.log"; : > "$FAKE_LOG"
export FAKE_STATUS="$HERE/fixtures/status_pending.json"
export HOME="$T/home" NO_COLOR=1 LEGENDARY_LANG=en

for n in rpm-ostree flatpak plasma-apply-lookandfeel plasma-apply-colorscheme plasma-apply-cursortheme plasma-apply-desktoptheme \
         plasma-apply-wallpaperimage kwriteconfig6 qdbus6 wezterm; do
cat > "$T/bin/$n" <<FAKE
#!/bin/sh
echo "$n \$*" >> "\$FAKE_LOG"
if [ "$n" = rpm-ostree ] && [ "\$1" = status ]; then cat "\$FAKE_STATUS"; exit 0; fi
if [ "$n" = flatpak ] && [ "\$1" = remotes ]; then echo "flathub  system"; exit 0; fi
exit \${FAKE_RC:-0}
FAKE
chmod +x "$T/bin/$n"
done
printf '#!/bin/sh\necho "Pixelify Sans:style=Regular"\n' > "$T/bin/fc-list"; chmod +x "$T/bin/fc-list"

PASS=0; FAILN=0; OUT=""; RC=0
L() { PATH="$T/bin:$PATH" "${CMD[@]}" "$@" 2>&1 </dev/null; }
run() { : > "$FAKE_LOG"; OUT="$(PATH="$T/bin:$PATH" "${CMD[@]}" "$@" 2>&1 </dev/null)"; RC=$?; }
runin() { local input="$1"; shift; : > "$FAKE_LOG"; OUT="$(printf '%s' "$input" | PATH="$T/bin:$PATH" "${CMD[@]}" "$@" 2>&1)"; RC=$?; }
ok()   { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
bad()  { FAILN=$((FAILN+1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; }
rc()   { [ "$RC" = "$1" ] && ok "$2 (kod $1)" || bad "$2" "oczekiwano kodu $1, jest $RC; wyjście: ${OUT:0:300}"; }
has()  { printf '%s' "$OUT" | grep -qF -- "$1" && ok "$2" || bad "$2" "brak '$1' w wyjściu: ${OUT:0:300}"; }
hasnt(){ printf '%s' "$OUT" | grep -qF -- "$1" && bad "$2" "nie powinno być '$1'" || ok "$2"; }
called()    { grep -qxF -- "$1" "$FAKE_LOG" && ok "$2" || bad "$2" "brak wywołania '$1'; log: $(tr '\n' ';' < "$FAKE_LOG")"; }
notcalled() { grep -qF -- "$1" "$FAKE_LOG" && bad "$2" "nie powinno być wywołania '$1'" || ok "$2"; }

echo "== podstawy"
run --version;                 rc 0 "--version";                 has "legendary 0.1.0" "numer wersji"
run help;                      rc 0 "help";                      has "Commands" "lista poleceń"
run --bogus status;            rc 2 "nieznana opcja";            has "nieznana opcja" "komunikat o opcji"
run frobnicate;                rc 2 "nieznane polecenie";        has "Unknown command" "komunikat o poleceniu"
LEGENDARY_LANG=pl run help;    has "Polecenia" "język polski z LEGENDARY_LANG"
run --lang pl help;            has "Użycie" "--lang pl"

echo "== status"
run status;                    rc 0 "status";  has "for-desktops" "edycja"; has "classic" "branch"; has "42.20261215.0" "wersja uruchomiona"
has "42.20261216.0" "wersja oczekująca"; has "42.20261201.0" "wersja poprzednia"; has "waiting for a reboot" "ostrzeżenie o restarcie"
run status --json;             rc 0 "status --json"
printf '%s' "$OUT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['edition']=='for-desktops' and d['reboot_required'] is True and d['layered']==2" \
   && ok "JSON poprawny i kompletny" || bad "JSON poprawny i kompletny" "${OUT:0:200}"
FAKE_STATUS="$HERE/fixtures/status_clean.json" run status; has "for-servers" "edycja serwerowa"; hasnt "waiting for a reboot" "brak ostrzeżenia bez oczekującego"

echo "== update"
run update --dry-run;          rc 0 "update --dry-run"; has "rpm-ostree upgrade" "pokazuje upgrade"; has "flatpak update -y" "pokazuje flatpak"
[ ! -s "$FAKE_LOG" ] && ok "dry-run niczego nie wykonał" || bad "dry-run niczego nie wykonał" "$(cat "$FAKE_LOG")"
run update;                    rc 0 "update"; called "rpm-ostree upgrade" "wykonano upgrade"; called "flatpak update -y --noninteractive" "wykonano flatpak update"
has "will apply after a reboot" "informacja o restarcie"
run update --check;            rc 0 "update --check"; called "rpm-ostree upgrade --check" "tylko sprawdzanie"; notcalled "flatpak update" "bez flatpak przy --check"
run update --system --reboot;  called "rpm-ostree upgrade --reboot" "--reboot przekazane"; notcalled "flatpak update" "--system pomija flatpak"
run update --apps;             called "flatpak update -y --noninteractive" "--apps robi flatpak"; notcalled "rpm-ostree upgrade" "--apps pomija system"
run update --no-flatpak;       notcalled "flatpak update" "--no-flatpak"
FAKE_RC=1 run update --system; rc 1 "porażka upgrade propaguje kod"; has "System update failed" "komunikat o porażce"
FAKE_STATUS="$HERE/fixtures/status_clean.json" run update --system; has "up to date" "system aktualny"

echo "== rollback"
run rollback -y;               rc 0 "rollback -y"; called "rpm-ostree rollback" "wykonano rollback"; has "42.20261201.0" "pokazuje wersję docelową"
runin "n
" rollback;                    rc 0 "rollback odmowa";  notcalled "rpm-ostree rollback" "po 'n' nic nie robi"; has "Cancelled" "komunikat anulowania"
runin "t
" rollback;                    called "rpm-ostree rollback" "po 't' wykonuje"
runin "" rollback;             notcalled "rpm-ostree rollback" "EOF na stdin = nie"
FAKE_STATUS="$HERE/fixtures/status_single.json" run rollback -y; rc 1 "brak poprzedniego wdrożenia"; has "no previous deployment" "komunikat"; notcalled "rollback" "nic nie wykonano"

echo "== pkg"
run pkg install htop btop;     rc 0 "pkg install"; called "rpm-ostree install --idempotent htop btop" "polecenie install"
run pkg remove htop;           called "rpm-ostree uninstall htop" "pkg remove"
run pkg install -- -rf;        rc 2 "odrzuca opcję jako nazwę"; notcalled "install" "nic nie wykonano"
run pkg install "a;b";         rc 2 "odrzuca znaki specjalne"
run pkg install;               rc 2 "wymaga nazw"
run pkg list;                  rc 0 "pkg list"; has "htop" "lista pakietów"; has "neovim" "drugi pakiet"
run pkg list --json;           printf '%s' "$OUT" | python3 -c "import sys,json; assert json.load(sys.stdin)==['htop','neovim']" && ok "pkg list --json" || bad "pkg list --json" "$OUT"
run pkg reset -y;              called "rpm-ostree reset" "pkg reset"

echo "== app"
run app install org.mozilla.firefox; rc 0 "app install"; called "flatpak install -y --noninteractive flathub org.mozilla.firefox" "polecenie flatpak install"
run app remove org.mozilla.firefox;  called "flatpak uninstall -y --noninteractive org.mozilla.firefox" "app remove"
run app install "x y";               rc 2 "odrzuca zły ID"
run app search kde photo;            called "flatpak search kde photo" "app search łączy frazę"
run app list;                        called "flatpak list --app --columns=application,name,version" "app list"

echo "== edition"
run edition show;                    has "for-desktops" "edition show"
run edition list;                    has "blue-environment" "edition list"
run edition switch for-desktops blue -y; rc 0 "edition switch"; called "rpm-ostree rebase ostree-unverified-registry:ghcr.io/legendaryos/legendaryos-for-desktops:blue-environment" "rebase z aliasem blue"
LEGENDARY_REGISTRY=registry.example/leg run edition switch for-servers classic -y; called "rpm-ostree rebase ostree-unverified-registry:registry.example/leg/legendaryos-for-servers:classic" "LEGENDARY_REGISTRY"
run edition switch for-phones classic -y;   rc 2 "for-phones odrzucone"
run edition switch for-servers blue -y;     rc 2 "serwer nie ma blue-environment"
run edition switch for-desktops x -y;       rc 2 "zły branch"
run edition switch;                          rc 2 "brak argumentów"

echo "== pxde / terminal / clean"
run pxde status;                     rc 1 "pxde status bez instalacji"; has "missing" "wykrywa braki"
mkdir -p "$HOME/.local/share/plasma/look-and-feel/org.legendaryos.pxde" "$HOME/.local/share/wallpapers/PxDE-Nebula/contents/images"
run pxde status;                     has "org.legendaryos.pxde" "wykrywa zainstalowany Look-and-Feel"
run pxde apply;                      rc 0 "pxde apply"; called "plasma-apply-lookandfeel -a org.legendaryos.pxde" "look-and-feel"; called "plasma-apply-colorscheme PxDE" "kolory"; called "plasma-apply-cursortheme PxDE-Cursors" "kursor"
called "kwriteconfig6 --file kwinrc --group TabBox --key LayoutName pxde" "Alt+Tab"; called "qdbus6 org.kde.KWin /KWin reconfigure" "reconfigure KWin"
run pxde reset -y;                   called "plasma-apply-lookandfeel -a org.kde.breezedark.desktop" "pxde reset"
run pxde wallpaper bogus;            rc 2 "zła tapeta"
run terminal status;                 rc 0 "terminal status"; has "WezTerm" "pokazuje WezTerm"
SYS="$T/etc-wezterm"; mkdir -p "$SYS/legendary"; echo "return {}" > "$SYS/wezterm.lua"; echo "x" > "$SYS/legendary/colors.lua"
export LEGENDARY_WEZTERM_SYSTEM="$SYS"
run terminal reset -y --dry-run;     rc 0 "terminal reset --dry-run"; [ ! -e "$HOME/.config/wezterm" ] && ok "dry-run niczego nie skopiował" || bad "dry-run niczego nie skopiował"
mkdir -p "$HOME/.config/wezterm"; echo "stara" > "$HOME/.config/wezterm/wezterm.lua"
run terminal reset -y;               rc 0 "terminal reset"
[ "$(cat "$HOME/.config/wezterm.bak/wezterm.lua")" = "stara" ] && ok "stara konfiguracja w .bak" || bad "stara konfiguracja w .bak"
[ "$(cat "$HOME/.config/wezterm/wezterm.lua")" = "return {}" ] && [ -f "$HOME/.config/wezterm/legendary/colors.lua" ] && ok "skopiowano konfigurację rekursywnie" || bad "skopiowano konfigurację rekursywnie"
run terminal reset -y;               rc 0 "terminal reset drugi raz (nadpisuje .bak)"
unset LEGENDARY_WEZTERM_SYSTEM
LEGENDARY_WEZTERM_SYSTEM=/nonexistent run terminal reset -y; rc 1 "brak konfiguracji systemowej"
run clean;                           rc 0 "clean"; called "rpm-ostree cleanup -bm" "cleanup"; called "flatpak uninstall --unused -y --noninteractive" "flatpak unused"

echo "== doctor / completion"
run doctor;                          rc 0 "doctor z atrapami"; has "rpm-ostree" "sprawdza rpm-ostree"; has "Pixelify Sans" "wykrywa czcionki"; has "flathub" "wykrywa flathub"
OUT="$(PATH="/usr/bin:/bin" "${CMD[@]}" doctor 2>&1 </dev/null)"; RC=$?; rc 1 "doctor bez rpm-ostree"; has "unavailable" "zgłasza brak rpm-ostree"
run completion bash;                 has "complete -F _legendary legendary" "completion bash"
bash -n <(PATH="$T/bin:$PATH" "${CMD[@]}" completion bash 2>&1) && ok "skrypt uzupełniania to poprawny bash" || bad "skrypt uzupełniania to poprawny bash"

echo
echo "wynik: $PASS ok, $FAILN błędów"
[ "$FAILN" = 0 ]
