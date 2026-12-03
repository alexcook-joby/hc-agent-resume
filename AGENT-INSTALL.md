# hc-agent-resume: brief for the agent installing it

You are being asked to install this kit for the person you work for. Read this whole
file first. The acceptance at the end is what "done" means.

## What it fixes

The Herdr desktop app (`herdr-app`, with its core `hc`) keeps terminals alive across
app restarts. But when a terminal's program is lost (a reboot, a logout, a core crash),
Herdr gives the terminal a plain shell in its last folder. The coding agent that was
running there (Claude Code or pi) is gone, and nothing reopens its session.

Since herdr-core 0.1.23, Herdr brings back a program that reports how to resume it (the
program resume protocol, OSC 7577; see `hc run --help` under `--keep`). Claude Code
does not report it yet (anthropics/claude-code#112408), so its terminals still come
back as a plain shell. This kit is a stopgap for that gap. Before installing, check
whether the gap still exists for the person: if their Claude Code version reports
OSC 7577, or they already use another resume tool for Claude Code, do not install this
kit as well, or a session can be reopened twice. Tell them instead.

With this kit, a lost terminal reopens the agent session it was running, by itself, at
the replacement shell's first prompt.

## How it works

Two halves, joined by labels on the Herdr terminal (labels survive the loss):

1. **Record.** When an agent session starts, `hc-agent-resume` writes `resume.agent`,
   `resume.session`, `resume.file`, `resume.cwd` and `resume.root` on the terminal with
   `hc label`. Claude Code calls it from `SessionStart` / `SessionEnd` hooks; pi calls
   it from a small extension. When the person leaves the session on purpose (`/exit`,
   ctrl+c, ctrl+d), the labels are removed. When a signal ends the agent (which is how a
   shutdown ends it), they stay.
2. **Reopen.** `resume.zsh`, sourced as the last line of `~/.zshrc`, runs in every new
   shell. If the shell is the terminal's own shell, the labels name a session, and
   `resume.root` (`<boot id>:<shell pid>`) differs from this shell's, the terminal was
   lost since: it runs `claude --resume <id>` or `pi --session <file>` in the folder the
   session started in.

The header comments of `hc-agent-resume` and `resume.zsh` say the rest. Read both
before changing either.

## Before installing: check these and stop if one fails

| Check | Command | Needed |
| --- | --- | --- |
| System | `uname -s` | `Linux` or `Darwin`. On `Darwin`, do *macOS: first run* below before installing. |
| Herdr core | `hc --version` | Present. Written against 0.1.21, tested on 0.1.23 (Linux). |
| jq | `jq --version` | Present (macOS without it: `brew install jq`). |
| Terminal shell | `echo $SHELL`, and `shell =` in `~/.config/herdr-core/config.toml` if that file exists | zsh, or a bash login that `exec`s zsh. See *Limits* for anything else. |
| Claude Code's process name | from a Bash tool call in a running Claude Code session: `p=$PPID; while [ "$p" -gt 1 ]; do ps -o pid= -o comm= -p "$p"; p=$(ps -o ppid= -p "$p" \| tr -d ' '); done` | One ancestor is named `claude` (on macOS a folder in front, as in `/Users/x/.local/bin/claude`, is fine). The hook finds Claude Code by that name. |

## macOS: first run

**Nobody had run this kit on a Mac when it was built (2026-12-03).** It was written and
tested on Linux. The macOS paths were added by reading how macOS differs, and the Linux
tests pass with those paths forced, but that proves the code runs, not that macOS
answers as assumed. You are probably the first to try it, so check each assumption
before installing. If one is wrong, fix the script, say so to the person, and ask them
to send the fix back to whoever gave them the kit.

| Assumption | Check | Expected |
| --- | --- | --- |
| The boot id comes from `sysctl` | `sysctl -n kern.bootsessionuuid` | One UUID. It must change at a reboot and at nothing else. Used by `boot_id` in `hc-agent-resume` and by `resume.zsh`; both must read it the same way. |
| A Herdr terminal names itself | in a Herdr terminal: `echo "$HC_TERMINAL_ID"; [ -S "$HC_TERMINAL_SOCKET" ] && echo socket` | An address like `t7`, then `socket`. |
| The terminal knows its shell | in that terminal's own shell: `hc get "$HC_TERMINAL_ID" --json \| jq .pid; echo $$` | The same number twice. |
| Claude Code is found by name | the *Claude Code's process name* check above | An ancestor whose `comm` ends in `claude`. If it shows `node` or a version number instead, `has_name` in `hc-agent-resume` needs that case. |
| Claude Code leads the foreground job | with `<pid>` = that ancestor: `ps -o pgid= -o tpgid= -p <pid>` | `<pid>` twice, for a Claude Code started at the terminal's prompt. |
| The tests get a private core | `tests/run.sh` (needs bash 4 or newer: `brew install bash`, then `"$(brew --prefix)/bin/bash" tests/run.sh`) | It runs. If it prints `not talking to a private core; stopping`, it did the right thing: `hc` on macOS keeps its socket somewhere other than `$XDG_RUNTIME_DIR/herdr-core/`. Find where (`HC_SESSION=t hc server status --json`), fix `run=` and the socket checks in `tests/run.sh`, and stop the stray core with `HC_SESSION=t hc server stop`. |
| A stand-in agent is named `claude` | covered by the tests: `tests/fake-agent` restarts itself with `exec -a` so that `ps -o comm=` shows `claude` | If `t_records_the_session_an_agent_starts` fails on macOS while the real Claude Code check above passes, the stand-in's name is the first thing to look at. |

If the tests cannot be made to pass on macOS in reasonable time, the two runtime
scripts can still be right: acceptance check 2 below, done by hand, is the proof that
recording works. Say plainly which checks passed and which did not.

## Install

```bash
./install.sh --check   # says what it would change, changes nothing
./install.sh           # does it; safe to run again
```

It touches exactly four places and backs up the two files it edits
(`settings.json.bak-<time>`, `.zshrc.bak-<time>`):

- `~/.config/hc-agent-resume/` — the scripts and tests
- `~/.claude/settings.json` — adds one `SessionStart` and one `SessionEnd` hook entry;
  every existing hook is kept
- `~/.zshrc` — one `source` line at the end. It must stay last: it acts at the first
  prompt, after everything else has loaded. If the person's zsh setup is managed
  (chezmoi, stow, home-manager, a dotfiles repo), do not let the installer edit the
  generated file: add the line to the source of truth instead and tell them.
- `~/.pi/agent/extensions/hc-agent-resume.ts` — only when `~/.pi/agent` exists

Show the person the `--check` output and get their yes before the real run: these are
their personal dotfiles.

## Rules while working on it

- **Never test against the person's real Herdr core.** Losing a terminal on purpose is
  how the tests work. `tests/run.sh` starts a private core (its own `HC_SESSION` and
  scratch XDG folders) and refuses to run if it is not talking to one. Use it; do not
  kill, restart or relabel anything on the real core, and do not reboot to "try it".
- `hc` starts a core by itself when none answers. Keep that in mind in anything you
  script: a stray `hc` call during shutdown or under the wrong `XDG_RUNTIME_DIR` makes a
  new core.
- A private core's runtime folder must be short (under `/run/user/<uid>/` on Linux,
  `/tmp` on macOS): the socket path limit is 107 bytes on Linux, 104 on macOS.
- `hc get` reports the foreground program a moment late. Ask the kernel
  (`ps -o pgid= -o tpgid= -p <pid>`) when it matters.
- The scripts print nothing and always exit 0 by design: they must never get in an
  agent's way. Keep that if you change them.

## Acceptance

1. `~/.config/hc-agent-resume/tests/run.sh` prints `16 of 16 passed` (macOS: run it
   with bash 4 or newer, as in *macOS: first run*).
2. In a Herdr terminal, a Claude Code session started **after** the install shows its
   labels (read-only, safe on the real core):
   `hc get "$HC_TERMINAL_ID" --json | jq '.labels | with_entries(select(.key | startswith("resume.")))'`
   prints five `resume.*` labels, and `resume.session` is that session's id.
   Sessions that were already running before the install are not recorded until they
   are restarted.
3. `jq . ~/.claude/settings.json` still parses, and every hook that was there before is
   still there.
4. Tell the person plainly that the real proof is their next reboot: the terminal
   should print `herdr: this terminal was lost; reopening its agent session: ...` and
   the session should come back.

## Limits (say these to the person; do not paper over them)

- **zsh only for reopening.** Recording works under any shell; reopening needs
  `resume.zsh` in the terminal's own shell. For bash or fish, port `resume.zsh`
  (about 40 lines: read the labels, compare `resume.root`, run the command once at
  the first prompt) and add its cases to `tests/run.sh`, which starts every test
  terminal with a zsh `.zshrc`.
- **Claude Code and pi only.** Another agent needs its own `record` / `forget` calls
  and a case in `resume.zsh`.
- **Only the agent the person started at the terminal's prompt** is recorded. An agent
  that another agent starts is ignored on purpose.
- **A session with no saved conversation is not reopened** (nothing to reopen).
- **The app's "+" menu agent launch** (seen on Linux) runs `/bin/bash -ic '"$@"; ...'`. If the person's
  `~/.bashrc` `exec`s zsh, that drops the agent command and leaves a plain zsh, so no
  agent starts and nothing is recorded. Starting the agent from the prompt works.
- Captured against Claude Code 2.1.329: `SessionEnd` reason is `prompt_input_exit` for
  `/exit`, ctrl+c and ctrl+d, and `other` for a signal. If a later version changes
  those words, a left session may be reopened, or a lost one forgotten; the two
  `t_*_left` / `t_keeps_*` tests describe the contract.
- **pi and OSC 7577.** Herdr's maintainers say pi reports OSC 7577 itself. How this
  kit's pi extension behaves next to that has not been checked. If the person's pi
  already comes back by itself after a loss, do not install the pi extension (remove
  `~/.pi/agent/extensions/hc-agent-resume.ts` after `install.sh`), and say so.
- When Claude Code reports OSC 7577 itself, remove this kit instead of running both.

## Remove

Delete `~/.config/hc-agent-resume/`, the two hook entries whose command ends in
`hc-agent-resume claude-hook` in `~/.claude/settings.json`, the three-line block at the
end of `~/.zshrc`, and `~/.pi/agent/extensions/hc-agent-resume.ts`. Labels already on
terminals are harmless without the scripts.
