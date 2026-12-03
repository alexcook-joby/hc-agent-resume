# resume.zsh: sourced at the end of ~/.zshrc.
#
# herdr-core gives a terminal it lost (reboot, logout, core crash) a shell in its last
# folder and never runs the original program again. When this shell is that replacement
# and hc-agent-resume recorded an agent session on the terminal, this reopens the
# session at the first prompt. The labels it reads are described in hc-agent-resume.

[[ -o interactive && -n ${HC_TERMINAL_ID:-} ]] || return 0
(( $+commands[hc] && $+commands[jq] )) || return 0

() {
    local info cmd boot
    local -a f
    info=$(hc get $HC_TERMINAL_ID --json 2>/dev/null) || return 0
    f=("${(@f)$(jq -r '[.pid, (.labels | ."resume.agent", ."resume.session", ."resume.file", ."resume.cwd", ."resume.root")]
        | map(. // "" | tostring) | .[]' <<<$info 2>/dev/null)}")
    local root=$f[1] agent=$f[2] session=$f[3] file=$f[4] cwd=$f[5] recorded=$f[6]

    # Only the terminal's own shell acts. A shell started inside the terminal, by the
    # person, an agent or a tool, is not a replacement.
    [[ $root == $$ ]] || return 0
    [[ -n $session ]] || return 0
    # Recorded under this same shell: the agent was started here, so the terminal was
    # not lost since. Same value as hc-agent-resume writes.
    if [[ -r /proc/sys/kernel/random/boot_id ]]; then
        boot=$(</proc/sys/kernel/random/boot_id)
    else
        boot=$(sysctl -n kern.bootsessionuuid 2>/dev/null) # macOS
    fi
    [[ $recorded != "$boot:$$" ]] || return 0
    # No transcript: the session never got a message, so there is nothing to reopen.
    [[ -f $file ]] || return 0

    case $agent in
        claude) cmd="claude --resume ${(q)session}" ;;
        pi) cmd="pi --session ${(q)file}" ;;
        *) return 0 ;;
    esac
    # An agent finds its session from the folder it started in.
    [[ -d $cwd && $cwd != $PWD ]] && cmd="cd ${(q)cwd} && $cmd"

    typeset -g _hc_agent_resume_cmd=$cmd
    # Runs once, at the first prompt, when the rest of ~/.zshrc has loaded.
    _hc_agent_resume() {
        add-zsh-hook -d precmd _hc_agent_resume
        local cmd=$_hc_agent_resume_cmd
        unset _hc_agent_resume_cmd
        print -r -- "herdr: this terminal was lost; reopening its agent session: $cmd"
        eval $cmd
    }
    autoload -Uz add-zsh-hook
    add-zsh-hook precmd _hc_agent_resume
}
