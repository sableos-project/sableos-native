# Terminal starts bash, the owner's login shell; SableOS's Terminal is zsh
# with a prompt and completion (/etc/zsh/zshrc.d/50-sable.zsh). bash typed
# there stays bash, and so does a login over SSH.
if [ -n "${MARATHON_SANDBOXED:-}" ] && [ -z "${SABLE_SHELL:-}" ] && [ -x /usr/bin/zsh ] &&
	[ ! -f "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/marathon-term-exec.cmd" ]; then
	export SABLE_SHELL=zsh SHELL=/usr/bin/zsh
	exec /usr/bin/zsh -i
fi
