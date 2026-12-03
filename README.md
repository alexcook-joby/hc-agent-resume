# hc-agent-resume

Makes the Herdr desktop app reopen the Claude Code or pi session a terminal was running
when a reboot, logout or core crash ended it. Herdr gives such a terminal a plain shell
and has no setting to bring the agent back (checked at herdr-app 0.1.19 / hc 0.1.23).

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
