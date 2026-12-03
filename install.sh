#!/usr/bin/env bash
# Installs hc-agent-resume for the person running it. Safe to run again: every step
# checks whether it is already done. It changes four places, and prints each one:
#
#   ~/.config/hc-agent-resume/                     the scripts and their tests
#   ~/.claude/settings.json                        SessionStart + SessionEnd hooks (backed up first)
#   ~/.zshrc                                       one line at the end (backed up first)
#   ~/.pi/agent/extensions/hc-agent-resume.ts      only when pi is installed
#
# Usage: ./install.sh            install or update
#        ./install.sh --check    change nothing; say what an install would do

set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
check=0
case "${1:-}" in
    '') ;;
    --check) check=1 ;;
    *) echo "usage: $0 [--check]" >&2; exit 2 ;;
esac

dest="$HOME/.config/hc-agent-resume"
settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
zshrc="${ZDOTDIR:-$HOME}/.zshrc"
pi_dir="$HOME/.pi/agent"
stamp=$(date +%Y%m%d-%H%M%S)

say() { echo "  $*"; }
stop() { echo "cannot install: $*" >&2; exit 1; }

# --- what this needs ----------------------------------------------------------

case "$(uname -s)" in
    Linux | Darwin) ;;
    *) stop "Linux and macOS only; this is $(uname -s)" ;;
esac
for tool in hc jq zsh; do
    command -v "$tool" >/dev/null || stop "'$tool' is not on PATH"
done
if [ -e "$settings" ] && ! jq -e 'type == "object"' "$settings" >/dev/null 2>&1; then
    stop "$settings is not a JSON object; fix it first"
fi

echo "hc-agent-resume: $([ $check = 1 ] && echo 'checking (nothing is changed)' || echo installing)"

# --- the scripts --------------------------------------------------------------

if [ "$here" = "$dest" ]; then
    say "scripts: already in $dest"
elif [ $check = 1 ]; then
    say "scripts: would copy to $dest"
else
    mkdir -p "$dest/tests"
    install -m 755 "$here/hc-agent-resume" "$dest/hc-agent-resume"
    install -m 644 "$here/resume.zsh" "$dest/resume.zsh"
    install -m 755 "$here/tests/run.sh" "$here/tests/fake-agent" "$dest/tests/"
    say "scripts: copied to $dest"
fi

# --- Claude Code hooks --------------------------------------------------------

# Quoted only when the path needs it, so the usual line stays easy to read.
case "$dest" in
    *[!A-Za-z0-9_./-]*) hook="'${dest//\'/\'\\\'\'}/hc-agent-resume' claude-hook" ;;
    *) hook="$dest/hc-agent-resume claude-hook" ;;
esac
# An event already has the hook when any of its commands runs `hc-agent-resume claude-hook`.
has_hook='[.hooks[$e][]?.hooks[]?.command // "" | test("hc-agent-resume.? claude-hook")] | any'
missing=()
for event in SessionStart SessionEnd; do
    if [ -e "$settings" ] && [ "$(jq --arg e "$event" "$has_hook" "$settings")" = true ]; then
        say "claude: $event hook already in $settings"
    else
        missing+=("$event")
    fi
done
if [ ${#missing[@]} -gt 0 ]; then
    if [ $check = 1 ]; then
        say "claude: would add ${missing[*]} hook to $settings"
    else
        mkdir -p "$(dirname "$settings")"
        if [ -e "$settings" ]; then cp -p "$settings" "$settings.bak-$stamp"; else echo '{}' >"$settings"; fi
        tmp=$(mktemp "$settings.XXXXXX")
        jq --arg cmd "$hook" --args '
            reduce $ARGS.positional[] as $e (.;
                .hooks[$e] = ((.hooks[$e] // []) + [{hooks: [{type: "command", command: $cmd, timeout: 10}]}]))
        ' "${missing[@]}" <"$settings" >"$tmp"
        mv "$tmp" "$settings"
        say "claude: added ${missing[*]} hook to $settings"
    fi
fi

# --- zsh ----------------------------------------------------------------------

if [ -e "$zshrc" ] && grep -q 'hc-agent-resume/resume\.zsh' "$zshrc"; then
    say "zsh: already sourced from $zshrc (it must stay the last line that does work)"
elif [ $check = 1 ]; then
    say "zsh: would add the source line to the end of $zshrc"
else
    [ -e "$zshrc" ] && cp -p "$zshrc" "$zshrc.bak-$stamp"
    cat >>"$zshrc" <<'EOF'

# Herdr: reopen the agent session a terminal was running when a reboot ended it
# (see ~/.config/hc-agent-resume). Keep this last, so it runs with everything loaded.
[[ -r ~/.config/hc-agent-resume/resume.zsh ]] && source ~/.config/hc-agent-resume/resume.zsh
EOF
    say "zsh: added the source line to the end of $zshrc"
fi

# --- pi (optional) ------------------------------------------------------------

if [ ! -d "$pi_dir" ]; then
    say "pi: not installed, skipped"
elif [ -e "$pi_dir/extensions/hc-agent-resume.ts" ] && cmp -s "$here/pi/hc-agent-resume.ts" "$pi_dir/extensions/hc-agent-resume.ts"; then
    say "pi: extension already in $pi_dir/extensions"
elif [ $check = 1 ]; then
    say "pi: would copy the extension to $pi_dir/extensions"
else
    mkdir -p "$pi_dir/extensions"
    install -m 644 "$here/pi/hc-agent-resume.ts" "$pi_dir/extensions/hc-agent-resume.ts"
    say "pi: copied the extension to $pi_dir/extensions"
fi

# --- things only the person can settle ----------------------------------------

# The shell Herdr gives a terminal is the one that must source resume.zsh.
shell_now=$(basename "${SHELL:-}")
if [ "$shell_now" != zsh ] && ! grep -qsE '^[^#]*exec.*zsh' "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.profile"; then
    echo
    echo "  NOTE: your shell is '$shell_now'. Sessions are recorded, but only a zsh terminal"
    echo "  reopens them: resume.zsh has no bash or fish version. See AGENT-INSTALL.md."
fi

if [ "$(uname -s)" = Darwin ]; then
    echo
    echo "  NOTE: macOS support had not been run on a Mac when this kit was built."
    echo "  Do the 'macOS: first run' checks in AGENT-INSTALL.md before trusting it."
fi

[ $check = 1 ] || { echo; echo "done. Check it: $dest/tests/run.sh   (uses a private Herdr core, about a minute)"; }
