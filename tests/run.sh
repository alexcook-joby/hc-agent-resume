#!/usr/bin/env bash
# Tests for hc-agent-resume. They run against a private herdr-core (its own HC_SESSION
# and XDG paths) with stand-in agents, so the person's own core and terminals are never
# touched. Run: tests/run.sh [test name...]

set -u
if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
    echo "these tests need bash 4 or newer; this is $BASH_VERSION." >&2
    echo "macOS: brew install bash, then: \"\$(brew --prefix)/bin/bash\" $0" >&2
    exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")

for v in $(compgen -e | grep -E '^(CLAUDE|ANTHROPIC|HC_)'); do unset "$v"; done

# Real paths (pwd -P): a shell reports its folder without symlinks, and macOS keeps
# its temporary folders behind one.
work=$(cd "$(mktemp -d)" && pwd -P)
# The core's socket path has a 107-byte limit (104 on macOS), so the runtime folder
# must be short.
if [ -d "/run/user/$(id -u)" ]; then
    run=$(mktemp -d "/run/user/$(id -u)/hcar.XXXXXX")
else
    run=$(cd "$(mktemp -d /tmp/hcar.XXXXXX)" && pwd -P)
fi
mkdir -p "$work"/{bin,zdot,sessions,state,config,cache,data,a,b}

export HC_SESSION=t XDG_RUNTIME_DIR="$run" XDG_STATE_HOME="$work/state" XDG_CONFIG_HOME="$work/config"
export XDG_CACHE_HOME="$work/cache" XDG_DATA_HOME="$work/data"
export ZDOTDIR="$work/zdot" HCAR_LOG="$work/agent.log" HCAR_SESSIONS="$work/sessions"
export HCAR_HOOK="${HCAR_HOOK:-$root/hc-agent-resume}" # a test run may point this at a tracing wrapper
export PATH="$work/bin:$PATH"

# The stand-ins run under this same bash: macOS's own /bin/bash is too old for them.
for agent in claude pi; do
    sed "1s|.*|#!$BASH|" "$here/fake-agent" >"$work/bin/$agent"
done
chmod +x "$work/bin/claude" "$work/bin/pi"
: >"$HCAR_LOG"

# The shell every test terminal runs. Its last prompt hook logs each prompt, so a test
# can tell that a shell reached its prompt without resuming anything.
cat >"$ZDOTDIR/.zshrc" <<EOF
path=("$work/bin" \$path)
PS1='test> '
[[ -r "$root/resume.zsh" ]] && source "$root/resume.zsh"
autoload -Uz add-zsh-hook
_test_prompt() { print -- "prompt\t\$\$" >>"$HCAR_LOG" }
add-zsh-hook precmd _test_prompt
EOF

cleanup() {
    for t in $(hc ls --all --json 2>/dev/null | jq -r '.terminals[].address'); do
        hc kill "$t" >/dev/null 2>&1
    done
    hc server stop >/dev/null 2>&1
    rm -rf "$work" "$run"
}
trap cleanup EXIT

hc server start >/dev/null 2>&1
# Safety: this must be the private core, a new one with no terminals.
if [ ! -S "$run/herdr-core/t.sock" ] || [ "$(hc ls --all --json | jq '.terminals | length')" != 0 ]; then
    echo "not talking to a private core; stopping" >&2
    trap - EXIT
    exit 2
fi

# --- helpers -----------------------------------------------------------------

fail() { # marks the running test as failed; the runner reads test_failed
    echo "    FAIL: $*"
    test_failed=1
    return 1
}

wait_for() { # description, command...: poll for up to 10 s
    local what=$1 i
    shift
    for i in $(seq 1 100); do
        "$@" >/dev/null 2>&1 && return 0
        sleep 0.1
    done
    fail "timed out waiting for $what"
}

terminal() { hc run --bg --keep --json --cwd "${1:-$work/a}" | jq -r .address; }
field() { hc get "$1" --json | jq -r "$2 // \"\""; }
label() { field "$1" ".labels[\"$2\"]"; }
logged() { grep -cF -- "$1" "$HCAR_LOG"; }
has_logged() { [ "$(logged "$1")" -ge "${2:-1}" ]; }
session_file() {
    : >"$HCAR_SESSIONS/$1.jsonl"
    echo "$HCAR_SESSIONS/$1.jsonl"
}

agent_running() { [ "$(field "$1" .foreground.pid)" != "$(field "$1" .pid)" ]; } # something other than the shell has the terminal

start_agent() { # terminal, command line: types it and waits until it has the terminal
    hc send "$1" "$2" >/dev/null
    wait_for "$2 to start in $1" agent_running "$1"
}

recorded() { [ "$(label "$1" resume.session)" = "$2" ]; }

lose() { # terminal: end its program without an exit code, then wait for the replacement shell
    local old
    old=$(field "$1" .pid)
    kill -9 "$old"
    wait_for "$1 to get a replacement shell" eval "p=\$(field $1 .pid); [ -n \"\$p\" ] && [ \"\$p\" != $old ]"
}

at_prompt() { has_logged "$(printf 'prompt\t%s' "$(field "$1" .pid)")"; }

# --- tests -------------------------------------------------------------------

t_records_the_session_an_agent_starts() {
    local t
    t=$(terminal "$work/a")
    start_agent "$t" "claude --new s-record" && wait_for "the session label" recorded "$t" s-record || return 1
    [ "$(label "$t" resume.agent)" = claude ] || fail "agent label is '$(label "$t" resume.agent)'"
    [ "$(label "$t" resume.file)" = "$HCAR_SESSIONS/s-record.jsonl" ] || fail "file label is '$(label "$t" resume.file)'"
    [ "$(label "$t" resume.cwd)" = "$work/a" ] || fail "cwd label is '$(label "$t" resume.cwd)'"
}

t_resumes_the_session_when_the_terminal_is_lost() {
    local t
    t=$(terminal "$work/a")
    session_file s-lost >/dev/null
    start_agent "$t" "claude --new s-lost" && wait_for "the session label" recorded "$t" s-lost || return 1
    lose "$t" || return 1
    wait_for "claude --resume s-lost to run" has_logged "$(printf 'claude\t%s\t--resume s-lost' "$work/a")" || return 1
    wait_for "the resumed agent to have the terminal" agent_running "$t"
}

t_resumes_when_the_core_restarts() {
    local t old
    t=$(terminal "$work/a")
    session_file s-core >/dev/null
    start_agent "$t" "claude --new s-core" && wait_for "the session label" recorded "$t" s-core || return 1
    old=$(field "$t" .pid)
    hc server stop >/dev/null
    hc server start >/dev/null
    wait_for "$t to get a replacement shell" eval "p=\$(field $t .pid); [ -n \"\$p\" ] && [ \"\$p\" != $old ]" || return 1
    wait_for "claude --resume s-core to run" has_logged "--resume s-core"
}

t_resumes_in_the_folder_the_session_started_in() {
    local t
    t=$(terminal "$work/a")
    session_file s-cwd >/dev/null
    start_agent "$t" "claude --new s-cwd" && wait_for "the session label" recorded "$t" s-cwd || return 1
    hc send "$t" "cd $work/b" >/dev/null
    wait_for "the terminal's folder to follow the agent" eval "[ \"\$(field $t .foreground.cwd)\" = $work/b ]" || return 1
    lose "$t" || return 1
    wait_for "the resume to run in the session's folder" has_logged "$(printf 'claude\t%s\t--resume s-cwd' "$work/a")"
}

t_does_not_resume_a_session_the_person_left() {
    local t
    t=$(terminal "$work/a")
    session_file s-left >/dev/null
    start_agent "$t" "claude --new s-left" && wait_for "the session label" recorded "$t" s-left || return 1
    hc send "$t" exit >/dev/null
    wait_for "the labels to be removed" eval "[ -z \"\$(label $t resume.session)\" ]" || return 1
    [ -z "$(label "$t" resume.agent)$(label "$t" resume.file)$(label "$t" resume.cwd)$(label "$t" resume.root)" ] ||
        fail "some resume labels are still set"
    lose "$t" || return 1
    wait_for "the replacement shell's prompt" at_prompt "$t" || return 1
    ! has_logged "--resume s-left" || fail "resumed a session the person had left"
}

t_keeps_the_session_of_an_agent_a_signal_ended() {
    local t
    t=$(terminal "$work/a")
    session_file s-killed >/dev/null
    start_agent "$t" "claude --new s-killed" && wait_for "the session label" recorded "$t" s-killed || return 1
    kill -TERM "$(field "$t" .foreground.pid)"
    wait_for "the agent to end" eval "! agent_running $t" || return 1
    recorded "$t" s-killed || fail "the session label was removed"
}

t_another_session_ending_does_not_forget_the_recorded_one() {
    local t
    t=$(terminal "$work/a")
    start_agent "$t" "claude --new s-mine" && wait_for "the session label" recorded "$t" s-mine || return 1
    HC_TERMINAL_ID=$t HC_TERMINAL_SOCKET="$run/herdr-core/t.sock" "$HCAR_HOOK" forget s-someone-else
    recorded "$t" s-mine || fail "the session label was removed"
}

t_does_not_start_a_core_when_the_terminal_s_core_is_gone() {
    local t socket="$run/herdr-core/t.sock"
    t=$(terminal "$work/a")
    start_agent "$t" "claude --new s-gone" && wait_for "the session label" recorded "$t" s-gone || return 1
    hc server stop >/dev/null
    wait_for "the core's socket to go" eval "[ ! -S $socket ]" || return 1
    # What an agent's hook does when a shutdown has already stopped the core.
    HC_TERMINAL_ID=$t HC_TERMINAL_SOCKET=$socket "$HCAR_HOOK" forget s-gone
    sleep 0.5
    [ ! -S "$socket" ] || fail "the hook started a core"
    hc server start >/dev/null
    recorded "$t" s-gone || fail "the session label was removed"
}

t_ignores_an_agent_started_by_the_agent() {
    local t
    t=$(terminal "$work/a")
    start_agent "$t" "claude --new s-outer" && wait_for "the session label" recorded "$t" s-outer || return 1
    hc send "$t" "nested s-inner" >/dev/null
    wait_for "the nested agent to run" has_logged "--print --new s-inner" || return 1
    sleep 0.5
    recorded "$t" s-outer || fail "the nested agent replaced the session: '$(label "$t" resume.session)'"
}

t_resumes_once_per_loss() {
    local t before
    t=$(terminal "$work/a")
    session_file s-once >/dev/null
    start_agent "$t" "claude --new s-once" && wait_for "the session label" recorded "$t" s-once || return 1
    lose "$t" || return 1
    wait_for "the resume" has_logged "--resume s-once" || return 1
    wait_for "the resumed agent to record itself" eval "[[ \"\$(label $t resume.root)\" == *:\$(field $t .pid) ]]" || return 1
    # A signal ends the resumed agent, so its session stays recorded; the person then restarts the shell in place.
    # hc reports the foreground program a moment late: wait until it is not the shell, or the
    # signal goes to the shell (which ignores TERM) and the agent keeps running.
    wait_for "the resumed agent to have the terminal" agent_running "$t" || return 1
    kill -TERM "$(field "$t" .foreground.pid)"
    wait_for "the shell's prompt" at_prompt "$t" || return 1
    before=$(logged "$(printf 'prompt\t%s' "$(field "$t" .pid)")")
    hc send "$t" "exec zsh" >/dev/null
    wait_for "the restarted shell's prompt" has_logged "$(printf 'prompt\t%s' "$(field "$t" .pid)")" $((before + 1)) || return 1
    [ "$(logged "--resume s-once")" = 1 ] || fail "resumed $(logged "--resume s-once") times"
}

t_a_shell_started_inside_the_terminal_does_not_resume() {
    local t
    t=$(terminal "$work/a")
    session_file s-inner-shell >/dev/null
    wait_for "the terminal's own shell to reach its prompt" at_prompt "$t" || return 1
    # Recorded under another root, after the terminal's own shell looked: only that shell may act on it.
    hc label "$t" resume.agent=claude resume.session=s-inner-shell "resume.file=$HCAR_SESSIONS/s-inner-shell.jsonl" \
        "resume.cwd=$work/a" resume.root=other:1 >/dev/null
    hc send "$t" "zsh -i" >/dev/null
    wait_for "the inner shell" eval "[ \"\$(field $t .foreground.pid)\" != \"\$(field $t .pid)\" ]" || return 1
    wait_for "the inner shell's prompt" has_logged "$(printf 'prompt\t%s' "$(field "$t" .foreground.pid)")" || return 1
    ! has_logged "--resume s-inner-shell" || fail "a shell inside the terminal resumed the session"
}

t_skips_a_session_with_no_saved_conversation() {
    local t
    t=$(terminal "$work/a")
    start_agent "$t" "claude --new s-empty" && wait_for "the session label" recorded "$t" s-empty || return 1
    lose "$t" || return 1
    wait_for "the replacement shell's prompt" at_prompt "$t" || return 1
    ! has_logged "--resume s-empty" || fail "resumed a session that has no file"
}

t_resumes_pi_by_its_session_file() {
    local t file
    t=$(terminal "$work/a")
    file=$(session_file p-lost)
    start_agent "$t" "pi --new p-lost" && wait_for "the session label" recorded "$t" p-lost || return 1
    [ "$(label "$t" resume.agent)" = pi ] || fail "agent label is '$(label "$t" resume.agent)'"
    lose "$t" || return 1
    wait_for "pi --session to run" has_logged "$(printf 'pi\t%s\t--session %s' "$work/a" "$file")"
}

t_forgets_a_pi_session_the_person_left() {
    local t
    t=$(terminal "$work/a")
    start_agent "$t" "pi --new p-left" && wait_for "the session label" recorded "$t" p-left || return 1
    hc send "$t" exit >/dev/null
    wait_for "the labels to be removed" eval "[ -z \"\$(label $t resume.session)\" ]"
}

t_ignores_an_agent_it_does_not_know() {
    local t file
    t=$(terminal "$work/a")
    file=$(session_file s-unknown)
    hc label "$t" resume.agent=mystery resume.session=s-unknown "resume.file=$file" "resume.cwd=$work/a" \
        resume.root=other:1 >/dev/null
    lose "$t" || return 1
    wait_for "the replacement shell's prompt" at_prompt "$t" || return 1
    [ "$(logged s-unknown)" = 0 ] || fail "ran something for an unknown agent"
}

t_a_shell_outside_herdr_is_left_alone() {
    local out
    out=$(env -u HC_TERMINAL_ID zsh -f -i -c "source '$root/resume.zsh'; print -r -- \"hooks:\${precmd_functions[*]}\"" 2>&1 </dev/null)
    [ "$out" = "hooks:" ] || fail "outside a herdr terminal it printed: $out"
}

# --- run ---------------------------------------------------------------------

tests=("$@")
[ ${#tests[@]} -gt 0 ] || mapfile -t tests < <(declare -F | awk '$3 ~ /^t_/ {print $3}')
failed=0
for t in "${tests[@]}"; do
    test_failed=0
    if "$t" && [ "$test_failed" = 0 ]; then echo "ok    $t"; else
        echo "FAIL  $t"
        failed=$((failed + 1))
        # What the newest terminal shows, and what the stand-in agents logged.
        last=$(hc ls --all --json | jq -r '[.terminals[].address] | sort_by(ltrimstr("t") | tonumber) | last // empty')
        [ -n "$last" ] && { echo "    --- $last: $(hc get "$last" --json | jq -c '{pid, foreground: .foreground | {name, pid}, labels}')"; hc read "$last" --lines 12 | sed 's/^/    | /'; }
        tail -n 6 "$HCAR_LOG" | sed 's/^/    log: /' 
    fi
done
echo
echo "$((${#tests[@]} - failed)) of ${#tests[@]} passed"
[ "$failed" = 0 ]
