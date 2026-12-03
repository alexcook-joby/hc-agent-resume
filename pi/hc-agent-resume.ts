// hc-agent-resume: tells Herdr which pi session this terminal runs, so that a terminal
// lost to a reboot reopens it. The work is done by ~/.config/hc-agent-resume/hc-agent-resume;
// this file only says when a session starts and when the person leaves it.
// @ts-nocheck

import { execFile } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

const script = join(homedir(), ".config", "hc-agent-resume", "hc-agent-resume");

function run(args: string[]): Promise<void> {
  return new Promise((resolve) => {
    execFile(script, args, { timeout: 5000 }, () => resolve());
  });
}

// pi reports "quit" both when the person leaves and when a signal ends it, and a signal
// is how a shutdown ends it. Only the first may forget the session. The listeners are
// set once per process: pi loads this file again on every session change.
const signals = (globalThis.__hcAgentResumeSignals ??= (() => {
  const state = { received: false };
  for (const signal of ["SIGHUP", "SIGTERM"]) {
    process.once(signal, () => {
      state.received = true;
    });
  }
  return state;
})());

export default function (pi) {
  if (!process.env.HC_TERMINAL_ID) {
    return;
  }

  let session: string | undefined;

  pi.on("session_start", (_event, ctx) => {
    // Only the TUI is what the terminal shows: print, JSON and RPC runs are headless.
    if (ctx?.mode !== "tui") {
      return;
    }
    const id = ctx.sessionManager?.getSessionId?.();
    const file = ctx.sessionManager?.getSessionFile?.();
    // No file: the session is not saved (--no-session), so it cannot be reopened.
    if (typeof id !== "string" || !id || typeof file !== "string" || !file.startsWith("/")) {
      return;
    }
    session = id;
    const cwd = ctx.sessionManager?.getCwd?.() ?? ctx.cwd ?? process.cwd();
    void run(["record", "pi", String(process.pid), id, file, cwd]);
  });

  pi.on("session_shutdown", async (event) => {
    // Any other reason (reload, new, resume, fork) is followed by a session_start.
    if (!session || event?.reason !== "quit") {
      return;
    }
    // Let every listener of a signal run before deciding whether a signal caused this.
    await new Promise((resolve) => setImmediate(resolve));
    if (!signals.received) {
      await run(["forget", session]);
    }
  });
}
