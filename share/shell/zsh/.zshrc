ZDOTDIR=$YAZI_UI_ZDOTDIR
[[ -r $ZDOTDIR/.zshrc ]] && source "$ZDOTDIR/.zshrc"

# Después de cada comando: si cambió la carpeta, yazi va ahí; si no, refresca git.
typeset -g _yazi_ui_dir=$PWD
_yazi_ui_sync() {
	local ya=${XDG_DATA_HOME:-$HOME/.local/share}/yazi-ui/yazi/current/ya
	if [[ $PWD != "$_yazi_ui_dir" ]]; then
		_yazi_ui_dir=$PWD
		$ya emit-to "$YAZI_UI_ID" cd "$PWD" &>/dev/null &!
	else
		$ya emit-to "$YAZI_UI_ID" plugin yazi-ui refresh &>/dev/null &!
	fi
}
autoload -Uz add-zsh-hook
add-zsh-hook precmd _yazi_ui_sync
