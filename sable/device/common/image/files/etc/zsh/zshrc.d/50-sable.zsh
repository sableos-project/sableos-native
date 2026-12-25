# SableOS's Terminal: a prompt with the folder, git and how long a command
# took; suggestions from the history as you type; colours for what will run;
# completion in a menu. ~/.zshrc comes after this and may change any of it;
# a ~/.config/starship.toml replaces the prompt.

# No questions the first time.
zsh-newuser-install() { : }

HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
HISTSIZE=20000
SAVEHIST=20000
setopt share_history hist_ignore_dups hist_ignore_space hist_reduce_blanks extended_history
setopt auto_cd interactive_comments no_beep complete_in_word

# Completion: Tab opens a menu to move in; letter case and typos of case do
# not matter.
fpath=(/usr/share/zsh/plugins/zsh-completions/src $fpath)
autoload -Uz compinit
[[ -d ${XDG_CACHE_HOME:-$HOME/.cache} ]] || mkdir -p ${XDG_CACHE_HOME:-$HOME/.cache}
# The folders are the system's, seen from a sandbox as nobody's.
compinit -u -d ${XDG_CACHE_HOME:-$HOME/.cache}/zcompdump
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Z}' 'r:|[._-]=* r:|=*'
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*:descriptions' format '%F{12}%d%f'
zstyle ':completion:*' group-name ''
# The names of saved hosts, and of those connected to before.
zstyle -e ':completion:*:(ssh|scp|sftp):*:hosts' hosts \
	'reply=(${${${(M)${(f)"$(cat ~/.ssh/config 2>/dev/null)"}:#[Hh]ost *}#* }:#*[*?]*} ${${${(f)"$(cat ~/.ssh/known_hosts 2>/dev/null)"}%%[, ]*}:#\|*})'

bindkey -e

() {
	local plugins=/usr/share/zsh/plugins name
	# Ctrl+R searches the history, Ctrl+T finds a file.
	export FZF_DEFAULT_OPTS="--height=60% --layout=reverse --no-mouse --color=dark,hl:#2E9BD6,hl+:#2E9BD6,pointer:#2E9BD6,prompt:#2E9BD6,marker:#2E9BD6"
	ZSH_AUTOSUGGEST_STRATEGY=(history completion)
	ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=80
	ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=8'
	# The order matters: the colours after what they colour, then the search.
	for name in fzf zsh-autosuggestions zsh-syntax-highlighting zsh-history-substring-search; do
		[[ -r $plugins/$name/$name.plugin.zsh ]] && source $plugins/$name/$name.plugin.zsh
	done
}
# Up and Down go through the commands that contain what is typed.
if (( ${+widgets[history-substring-search-up]} )); then
	bindkey '^[[A' history-substring-search-up '^[OA' history-substring-search-up
	bindkey '^[[B' history-substring-search-down '^[OB' history-substring-search-down
	HISTORY_SUBSTRING_SEARCH_HIGHLIGHT_FOUND='fg=12,bold'
	HISTORY_SUBSTRING_SEARCH_HIGHLIGHT_NOT_FOUND='fg=9'
fi

alias ls='ls --color=auto' ll='ls -lh' la='ls -lah' grep='grep --color=auto'
alias ..='cd ..' ...='cd ../..'

# `z name` goes to the folder used most that has the name in it.
(( ${+commands[zoxide]} )) && eval "$(zoxide init zsh)"
if (( ${+commands[starship]} )); then
	[[ -r ${XDG_CONFIG_HOME:-$HOME/.config}/starship.toml || -r $HOME/.config/starship.toml ]] ||
		export STARSHIP_CONFIG=/usr/share/sable/terminal/starship.toml
	eval "$(starship init zsh)"
fi
