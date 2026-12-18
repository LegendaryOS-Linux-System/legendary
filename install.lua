#!/usr/bin/env bash
# Instalator `legendary`.
#   sudo ./install.sh              -> /usr: natywna binarka (zzc + gcc), a gdy ich brak — launcher uruchamiający `zsi`
#   ./install.sh --script          -> zawsze launcher + źródła w /usr/lib/legendary (wymaga zsi w PATH)
#   ./install.sh --native          -> zawsze natywna (wymaga zzc i gcc)
#   PREFIX=/usr/local ./install.sh ; DESTDIR=/tmp/rootfs ./install.sh   (obraz / pakiet)
#   ./install.sh --uninstall
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${PREFIX:-/usr}"; D="${DESTDIR:-}"
BIN="$D$PREFIX/bin"; LIB="$D$PREFIX/lib/legendary"; COMP="$D$PREFIX/share/bash-completion/completions"; ZCOMP="$D$PREFIX/share/zsh/site-functions"
MODE=auto
for a in "$@"; do case "$a" in --script) MODE=script;; --native) MODE=native;; --uninstall) MODE=uninstall;; *) echo "nieznana opcja: $a"; exit 2;; esac; done

if [ "$MODE" = uninstall ]; then
  rm -rf "$LIB" "$BIN/legendary" "$COMP/legendary" "$ZCOMP/_legendary"; echo "usunięto legendary"; exit 0
fi

have() { command -v "$1" >/dev/null 2>&1; }
if [ "$MODE" = auto ]; then
  if have zzc && have gcc; then MODE=native; elif have zsi; then MODE=script; else
    echo "Potrzebny zzc+gcc (natywnie) albo zsi (launcher). Pobierz: https://github.com/Zenit-Linux/zsi/releases" >&2; exit 1; fi
fi

install -d "$BIN" "$COMP" "$ZCOMP"
if [ "$MODE" = native ]; then
  have zzc && have gcc || { echo "tryb native wymaga zzc i gcc" >&2; exit 1; }
  zzc "$HERE/src/main.zsharp" -o "$BIN/legendary"
  RUN=("$BIN/legendary")
else
  have zsi || { echo "tryb script wymaga zsi w PATH" >&2; exit 1; }
  install -d "$LIB"; install -m 0644 "$HERE"/src/*.zsharp "$LIB/"
  printf '#!/bin/sh\nexec zsi "%s/main.zsharp" "$@"\n' "$PREFIX/lib/legendary" > "$BIN/legendary"; chmod 0755 "$BIN/legendary"
  RUN=(zsi "$HERE/src/main.zsharp")
fi
"${RUN[@]}" completion bash > "$COMP/legendary"
"${RUN[@]}" completion zsh > "$ZCOMP/_legendary"      # LegendaryOS używa zsh
echo "zainstalowano ($MODE): $BIN/legendary"
