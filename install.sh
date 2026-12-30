#!/usr/bin/env bash
# Instala yazi y yazi-ui para el usuario actual, sin sudo.
#
#   ./install.sh               instala o repara
#   ./install.sh --uninstall   quita todo menos tu configuración
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DATA=${XDG_DATA_HOME:-$HOME/.local/share}
CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}/yazi-ui
SHARE=$DATA/yazi-ui
BIN=$HOME/.local/bin
APPS=$DATA/applications
ICONS=$DATA/icons/hicolor/512x512/apps

refresh_menus() {
	command -v update-desktop-database >/dev/null && update-desktop-database "$APPS" 2>/dev/null || true
	command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -qtf "$DATA/icons/hicolor" 2>/dev/null || true
}

# Solo borra un enlace si apunta adentro de yazi-ui.
unlink_ours() {
	if [[ -L $1 && $(readlink "$1") == "$SHARE"/* ]]; then rm "$1"; fi
}

if [[ ${1:-} == --uninstall ]]; then
	for name in yazi-ui yazi-ui-update yazi ya; do unlink_ours "$BIN/$name"; done
	rm -rf "${SHARE:?}"
	rm -f "$APPS/yazi-ui.desktop" "$ICONS/yazi-ui.png"
	refresh_menus
	echo "yazi-ui desinstalado. Tu configuración sigue en $CONFIG"
	exit 0
fi
[[ $# -eq 0 ]] || { echo "uso: ./install.sh [--uninstall]" >&2; exit 2; }

# Con sudo todo quedaría en la carpeta de root y tu usuario no vería nada.
if [[ $EUID -eq 0 && -n ${SUDO_USER:-} && $SUDO_USER != root ]]; then
	echo "No uses sudo: yazi-ui se instala para tu usuario. Corré: ./install.sh" >&2
	exit 1
fi

missing=()
for tool in curl jq sha256sum unzip tar xz git file; do
	command -v "$tool" >/dev/null || missing+=("$tool")
done
if ((${#missing[@]})); then
	echo "Faltan programas: ${missing[*]}" >&2
	if command -v apt-get >/dev/null; then
		echo "Instalalos con: sudo apt install curl jq coreutils unzip tar xz-utils git file" >&2
	else
		echo "Instalalos con: sudo dnf install curl jq coreutils unzip tar xz git file" >&2
	fi
	exit 1
fi

mkdir -p "$SHARE/bin" "$SHARE/shell" "$BIN" "$APPS" "$ICONS" "$CONFIG"
install -m 755 "$ROOT"/bin/* "$SHARE/bin/"
install -m 644 "$ROOT/share/kitty.conf" "$SHARE/kitty.conf"
cp -r "$ROOT/share/shell/." "$SHARE/shell/"

for name in yazi kitty fzf; do "$SHARE/bin/yazi-ui-update" --install "$name"; done

# La extensión se reemplaza; tu yazi-ui.conf y lo que hayas agregado, no.
for item in plugins/yazi-ui.yazi flavors; do
	mkdir -p "$CONFIG/$(dirname "$item")"
	rm -rf "${CONFIG:?}/$item"
	cp -r "$ROOT/config/$item" "$CONFIG/$item"
done
for file in yazi.toml init.lua keymap.toml yazi-ui.conf; do
	[[ -e $CONFIG/$file ]] || cp "$ROOT/config/$file" "$CONFIG/$file"
done

link() { # nombre, destino. No pisa un programa que ya tengas.
	if [[ -e $BIN/$1 || -L $BIN/$1 ]] && ! [[ -L $BIN/$1 && $(readlink "$BIN/$1") == "$SHARE"/* ]]; then
		echo "Ya existe $BIN/$1; no lo toco."
	else
		ln -sfn "$2" "$BIN/$1"
	fi
}
link yazi-ui "$SHARE/bin/yazi-ui"
link yazi-ui-update "$SHARE/bin/yazi-ui-update"
link yazi "$SHARE/yazi/current/yazi"
link ya "$SHARE/yazi/current/ya"

sed "s|@BIN@|$SHARE/bin|g" "$ROOT/share/yazi-ui.desktop" >"$APPS/yazi-ui.desktop"
install -m 644 "$ROOT/share/yazi-ui.png" "$ICONS/yazi-ui.png"
refresh_menus

echo
echo "Listo. Abrí yazi-ui desde el menú de aplicaciones o con: yazi-ui [carpeta]"
if [[ :$PATH: != *":$BIN:"* ]]; then
	echo "Aviso: $BIN todavía no está en tu PATH. Cerrá sesión y volvé a entrar."
	echo "Si sigue sin encontrarse, agregá a ~/.zshrc o ~/.bashrc:  export PATH=\"\$HOME/.local/bin:\$PATH\""
fi
