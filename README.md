# hc-agent-resume

Makes the Herdr desktop app reopen the Claude Code session a terminal was running when
a reboot, logout or core crash ended it.

**Read this first: it is a stopgap.** Since herdr-core 0.1.23, Herdr itself brings back
any program that reports how to resume it (the program resume protocol, OSC 7577).
Claude Code does not report it yet
([anthropics/claude-code#112408](https://github.com/anthropics/claude-code/issues/112408)),
so a lost Claude Code terminal still comes back as a plain shell. This kit fills that
gap from outside, with Claude Code hooks and a line in `~/.zshrc`. Once Claude Code
reports OSC 7577 itself, remove the kit.

The kit also covers pi, and was written before Herdr had the protocol. Herdr's
maintainers say pi reports OSC 7577 itself. How the kit's pi part behaves next to that
has not been checked: if your pi already comes back by itself, leave the pi extension
out (delete `~/.pi/agent/extensions/hc-agent-resume.ts`), or a session may be reopened
twice.

- Linux: in daily use, with tests.
- macOS: written but not yet run on a Mac. See "macOS: first run" in `AGENT-INSTALL.md`.
- Reopening needs zsh as the shell Herdr terminals run.

## Install

```bash
./install.sh --check   # says what it would change, changes nothing
./install.sh           # safe to run again
```

It needs `hc`, `jq` and `zsh`. It copies the scripts to `~/.config/hc-agent-resume/`,
adds two hooks to `~/.claude/settings.json` and one line to the end of `~/.zshrc` (both
backed up first), and installs the pi extension when pi is present.

Having an agent install it: point it at `AGENT-INSTALL.md`. That file says how the kit
works, what to check first, the rules for testing, what "done" means, the limits, and
how to remove it.

## Test

```bash
tests/run.sh   # 16 tests against a private Herdr core, about a minute
```

The tests never touch your own Herdr core. They wait on timing, so if a single run
fails on a busy machine, run it again before looking further.

## Files

| File | What it is |
| --- | --- |
| `hc-agent-resume` | Records the agent session on the Herdr terminal as `resume.*` labels. |
| `resume.zsh` | Sourced last in `~/.zshrc`; reopens the session in a replacement shell. |
| `pi/hc-agent-resume.ts` | pi extension that calls `hc-agent-resume`. |
| `install.sh` | Installer. |
| `tests/` | `run.sh` and the stand-in agent it uses. |
| `AGENT-INSTALL.md` | Brief for an agent installing the kit. |

## License

MIT. See `LICENSE`.
