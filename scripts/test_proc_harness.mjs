import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { access, mkdtemp, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { constants } from "node:fs";
import { constants as osConstants, tmpdir } from "node:os";
import { basename, join } from "node:path";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import * as ph from "./proc_harness.mjs";

const { signalProcessGroup, waitUntil } = ph;

const treeSource = `
  const { spawn } = require("node:child_process");
  const ready = process.argv[1];
  const leaf = \`
    const { writeFileSync } = require("node:fs");
    writeFileSync(process.argv[1], JSON.stringify([process.ppid, process.pid]));
    setInterval(() => {}, 1000);
  \`;
  spawn(process.execPath, ["-e", leaf, ready], { stdio: "ignore" });
  setInterval(() => {}, 1000);
`;
const harnessUrl = new URL("./proc_harness.mjs", import.meta.url).href;
const chromePageUrl = new URL("./chrome_page.mjs", import.meta.url).href;

function pids(marker) {
  const result = spawnSync("pgrep", ["-f", marker], { encoding: "utf8", timeout: 5000 });
  if (result.error) throw result.error;
  assert.ok([0, 1].includes(result.status), result.stderr);
  return result.stdout.trim().split(/\s+/).filter(Boolean).map(Number);
}

function cleanEnv() {
  const env = { ...process.env };
  delete env.CLAUDECODE;
  delete env.AI_AGENT;
  delete env.NB_HARNESS_FAULT;
  return env;
}

async function scratch(t) {
  const dir = await mkdtemp(join(tmpdir(), "nb-harness-test-"));
  t.after(async () => {
    try {
      for (const pid of pids(basename(dir))) {
        try {
          process.kill(pid, "SIGKILL");
        } catch (error) {
          if (error.code !== "ESRCH") throw error;
        }
      }
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  });
  return dir;
}

async function treeReady(ready) {
  const expected = await waitUntil("fixture tree startup", 5000, async () => {
    const content = await readFile(ready, "utf8").catch((error) => {
      if (error.code !== "ENOENT") throw error;
      return "";
    });
    return content.endsWith("]") ? JSON.parse(content) : null;
  });
  assert.equal(new Set(expected).size, 2);
  const live = pids(basename(ready, ".pids"));
  for (const pid of expected) assert.ok(live.includes(pid), `fixture PID ${pid} was not live`);
}

async function assertGone(marker) {
  let remaining;
  for (let attempt = 0; attempt < 100; attempt++) {
    remaining = pids(marker);
    if (!remaining.length) return;
    await delay(25);
  }
  assert.deepEqual(remaining, [], `remaining processes for ${marker}`);
}

for (const mode of ["throw", "timeout", "SIGTERM"]) {
  test(`process tree is cleaned up after ${mode}`, { skip: process.platform === "win32" }, async (t) => {
    const dir = await scratch(t);
    const ready = join(dir, `${basename(dir)}.pids`);
    const worker = `
      import { withHarness, withTimeout } from ${JSON.stringify(harnessUrl)};
      import { access } from "node:fs/promises";
      import { setTimeout as delay } from "node:timers/promises";
      try {
        await withHarness("test tree", async (harness) => {
          const ready = process.env.TEST_TREE_READY;
          harness.spawn("fixture parent", process.execPath,
            ["-e", ${JSON.stringify(treeSource)}, ready], { stdio: "ignore" });
          while (true) {
            try {
              await access(ready + ".go");
              break;
            } catch (error) {
              if (error.code !== "ENOENT") throw error;
              await delay(10);
            }
          }
          if (process.env.TEST_TREE_MODE === "throw") throw new Error("fixture exception");
          await withTimeout("fixture operation", 25, () => new Promise(() => {}));
        });
      } catch (error) {
        console.error(error);
        process.exitCode = 1;
      }
    `;
    // The parent authorizes the failure only after observing both live PIDs.
    const child = spawn(process.execPath, ["--input-type=module", "-e", worker], {
      env: { ...cleanEnv(), TEST_TREE_READY: ready, TEST_TREE_MODE: mode },
      stdio: ["ignore", "ignore", "pipe"],
      timeout: 15_000,
      killSignal: "SIGKILL",
    });
    const closed = once(child, "close");
    let stderr = "";
    child.stderr.setEncoding("utf8").on("data", (chunk) => { stderr += chunk; });
    try {
      await treeReady(ready);
      if (mode === "SIGTERM") assert.equal(child.kill("SIGTERM"), true);
      else await writeFile(ready + ".go", "");
      assert.deepEqual(await closed, [mode === "SIGTERM" ? 143 : 1, null], stderr);
      if (mode === "throw") assert.match(stderr, /Error: fixture exception/);
      if (mode === "timeout") {
        assert.match(stderr, /HarnessTimeoutError: fixture operation timed out/);
      }
      await assertGone(basename(dir));
    } finally {
      if (child.exitCode === null && child.signalCode === null) child.kill("SIGKILL");
      await closed;
    }
  });
}

// A group the test makes itself: a session leader that exited and is never reaped by its parent,
// so the group holds only a zombie and no other process on the machine can be in it.
test("Darwin zombie-group EPERM is treated as an empty group", {
  skip: process.platform !== "darwin",
}, async () => {
  const holder = spawn("python3", ["-c", [
    "import os, time",
    "pid = os.fork()",
    "if pid == 0:",
    "    os.setsid()",
    "    os._exit(0)",
    "print(pid, flush=True)",
    "time.sleep(30)",
  ].join("\n")], { stdio: ["ignore", "pipe", "inherit"] });
  try {
    const [line] = await once(holder.stdout, "data");
    const zombie = Number(String(line).trim());
    assert.ok(zombie > 1);
    for (let i = 0; i < 100 && !spawnSync("ps", ["-o", "stat=", "-p", String(zombie)], { encoding: "utf8" }).stdout.startsWith("Z"); i++) {
      await delay(10);
    }
    assert.throws(() => process.kill(-zombie, 0), { code: "EPERM" });
    assert.equal(signalProcessGroup(zombie, "SIGTERM"), false);
    assert.equal(ph.groupAlive(zombie), false);
  } finally {
    holder.kill("SIGKILL");
  }
});

test("Node harness is byte-identical in the sibling TaskDesk checkout", async (t) => {
  const sibling = new URL("../../taskdesk/", import.meta.url);
  if (!(await executable(sibling))) return t.skip("sibling TaskDesk checkout unavailable");
  assert.deepEqual(
    await readFile(new URL("./proc_harness.mjs", import.meta.url)),
    await readFile(new URL("scripts/proc_harness.mjs", sibling)),
  );
});

async function executable(path) {
  if (!path) return false;
  return access(path, constants.X_OK).then(() => true, () => false);
}

test("Chrome fault injection cleans up the browser", {
  skip: process.platform === "win32",
}, async (t) => {
  const dir = await scratch(t);
  const candidates = [
    process.env.CHROME_PATH,
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  ];
  let browser;
  for (const candidate of candidates) {
    if (await executable(candidate)) {
      browser = candidate;
      break;
    }
  }
  const usingRealChrome = browser !== undefined;
  if (!usingRealChrome) {
    browser = join(dir, "fake-chrome");
    await writeFile(browser, `#!/usr/bin/env node
const { spawn } = require("node:child_process");
spawn(process.execPath, ["-e", "setInterval(() => {}, 1000)", "--", ...process.argv.slice(2)], {
  stdio: "ignore",
});
setInterval(() => {}, 1000);
`, { mode: 0o755 });
  }
  t.diagnostic(`browser: ${browser}`);

  for (const [fault, error, needsChrome] of [
    ["fail_after_spawn:chrome", /HarnessFaultError: injected harness fault \(fail_after_spawn\): chrome/],
    ["timeout:Chrome", /HarnessTimeoutError: Chrome spawn timed out/],
    ["timeout:CDP Page.enable", /HarnessTimeoutError: CDP Page.enable timed out/, true],
  ]) {
    const skip = needsChrome && !usingRealChrome ? "Chrome not installed; set CHROME_PATH to run the CDP fault" : false;
    await t.test(fault, { skip }, async () => {
      const result = spawnSync(process.execPath, ["--input-type=module", "-e", `
        import { withChromePage } from ${JSON.stringify(chromePageUrl)};
        await withChromePage(process.env.TEST_CHROME, (call) => call("Page.enable"));
      `], {
        env: { ...cleanEnv(), TMPDIR: dir, TEST_CHROME: browser, NB_HARNESS_FAULT: fault },
        encoding: "utf8",
        timeout: 65_000,
        killSignal: "SIGKILL",
      });
      await assertGone(basename(dir));
      if (result.error) throw result.error;
      assert.equal(result.status, 1, result.stderr);
      assert.match(result.stderr, error);
      const profiles = (await readdir(dir)).filter((name) => name.startsWith("nativebit-chrome-"));
      assert.deepEqual(profiles, [], "the Chrome profile was left behind");
    });
  }
});

// macOS Chrome can start GoogleUpdater in its own session with Chrome's stderr; that must not
// turn into a pipe the harness cleanup waits on.
test("a Chrome helper outside the group does not hold Chrome's output", {
  skip: process.platform === "win32",
}, async () => {
  const dir = await mkdtemp(join(tmpdir(), "nb-chrome-helper-"));
  const helperPid = join(dir, "helper.pid");
  const browser = join(dir, "fake-chrome");
  await writeFile(browser, `#!/usr/bin/env node
const { spawn } = require("node:child_process");
const helper = spawn(process.execPath, ["-e", "setTimeout(() => {}, 10000)"], {
  detached: true, stdio: ["ignore", "inherit", "inherit"],
});
require("node:fs").writeFileSync(${JSON.stringify(helperPid)}, String(helper.pid));
process.exit(0);
`, { mode: 0o755 });
  try {
    const result = spawnSync(process.execPath, ["--input-type=module", "-e", `
      import { withChromePage } from ${JSON.stringify(chromePageUrl)};
      await withChromePage(process.env.TEST_CHROME, (call) => call("Page.enable"));
    `], {
      env: { ...cleanEnv(), TMPDIR: dir, TEST_CHROME: browser },
      encoding: "utf8",
      timeout: 30_000,
      killSignal: "SIGKILL",
    });
    if (result.error) throw result.error;
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /Chrome exited \(0\) waiting for DevToolsActivePort/);
    assert.doesNotMatch(result.stderr, /cleanup failed|output pipes stayed open/);
  } finally {
    const pid = Number(await readFile(helperPid, "utf8").catch(() => "0"));
    if (pid > 1) try { process.kill(pid, "SIGKILL"); } catch {}
    await rm(dir, { recursive: true, force: true });
  }
});

// -- regressions: one test per finding of the first review (24192cf) -------------------------------

// A member that ignores SIGTERM and holds no pipe, next to a leader that SIGTERM stops: once the
// leader is gone the output pipes close while the group is still alive. The leader prints the
// member's PID once the member has started ignoring SIGTERM.
const STUBBORN_MEMBER = [
  `f=$(mktemp); ${process.execPath} -e 'process.on("SIGTERM", () => {});`,
  `require("node:fs").writeFileSync(process.argv[1], String(process.pid)); setInterval(() => {}, 1000)' "$f"`,
  `</dev/null >/dev/null 2>&1 & while [ ! -s "$f" ]; do sleep 0.01; done; cat "$f"; echo; rm -f "$f"; sleep 30`,
].join(" ");
const SANDBOX_DENY_SIGNALS = ["sandbox-exec", "-p", "(version 1)(allow default)(deny signal (target others))"];
const sandboxed = process.platform === "darwin" && spawnSync("which", ["sandbox-exec"]).status === 0;

function alive(pid) {
  const state = spawnSync("ps", ["-o", "stat=", "-p", String(pid)], { encoding: "utf8" }).stdout.trim();
  return state !== "" && !state.startsWith("Z");
}

async function waitGone(pid, timeoutMs = 3000) {
  const end = performance.now() + timeoutMs;
  while (alive(pid)) {
    if (performance.now() >= end) return false;
    await delay(20);
  }
  return true;
}

function forceKill(pid) {
  try {
    process.kill(pid, "SIGKILL");
  } catch (error) {
    if (error.code !== "ESRCH") throw error;
  }
}

/** Settles with the outcome of `promise`, or with "watchdog" after `ms`. */
function watchdog(promise, ms) {
  return Promise.race([
    promise.then((value) => ({ value }), (error) => ({ error })),
    delay(ms).then(() => "watchdog"),
  ]);
}

function nodeWorker(source, { wrapper = [] } = {}) {
  const [command, ...prefix] = [...wrapper, process.execPath];
  const worker = spawn(command, [...prefix, "--input-type=module", "-e", source], {
    env: cleanEnv(),
    stdio: ["ignore", "pipe", "pipe"],
  });
  worker.closed = once(worker, "close");
  worker.output = { stdout: "", stderr: "" };
  worker.stdout.setEncoding("utf8").on("data", (chunk) => (worker.output.stdout += chunk));
  worker.stderr.setEncoding("utf8").on("data", (chunk) => (worker.output.stderr += chunk));
  worker.firstLine = async () => {
    while (!worker.output.stdout.includes("\n")) {
      assert.equal(worker.exitCode, null, worker.output.stderr);
      await delay(10);
    }
    return worker.output.stdout.split("\n")[0];
  };
  return worker;
}

test("A2: a group stays owned after its leader exits", async (t) => {
  let orphan;
  await ph.withHarness("a2", async (harness) => {
    const child = harness.spawn("wrapper", "/bin/sh", ["-c", "sleep 30 </dev/null >/dev/null 2>&1 & echo $!; exit 1"]);
    orphan = Number(await child.readLine("orphan pid", 5000));
    t.after(() => forceKill(orphan));
    assert.equal((await child.waitForExit("wrapper exit", 5000)).code, 1);
    assert.ok(harness.children.has(child), "the group was released while a member was alive");
    assert.ok(alive(orphan));
  });
  assert.ok(await waitGone(orphan), `orphan ${orphan} survived the harness`);
});

test("A3: the SIGTERM grace period sleeps instead of spinning", async (t) => {
  await ph.withHarness("a3-grace", async (harness) => {
    const child = harness.spawn("fixture", "/bin/sh", ["-c", STUBBORN_MEMBER]);
    const stubborn = Number(await child.readLine("stubborn pid", 5000));
    t.after(() => forceKill(stubborn));
    let fired = false;
    const timer = setTimeout(() => (fired = true), 60);
    const rss = process.memoryUsage().rss;
    const started = performance.now();
    try {
      await child.terminate(300);
    } finally {
      clearTimeout(timer);
    }
    const elapsed = performance.now() - started;
    assert.ok(fired, "a 60 ms timer never fired during the grace period");
    assert.ok(elapsed >= 300 && elapsed < 3000, `terminate took ${elapsed} ms`);
    assert.ok(process.memoryUsage().rss - rss < 50e6, "the grace period allocated like a busy loop");
    assert.ok(!alive(stubborn));
  });
});

test("A3: a pipe held outside the group is bounded and reported with the primary error", async (t) => {
  let leaf;
  let exitWait;
  const outcome = ph.withHarness("a3-pipes", async (harness) => {
    const child = harness.spawn("wrapper", process.execPath, ["-e", `
      const leaf = require("node:child_process").spawn("sleep", ["30"], { detached: true, stdio: "inherit" });
      console.log(leaf.pid);
      leaf.unref();
    `]);
    leaf = Number(await child.readLine("leaf pid", 5000));
    t.after(() => forceKill(leaf));
    const started = performance.now();
    await child.waitForExit("wrapper exit", 25).catch(() => {});
    exitWait = performance.now() - started;
    throw new Error("primary failure");
  });
  const settled = await watchdog(outcome, 6000);
  assert.notEqual(settled, "watchdog", "cleanup waited on a pipe held outside the group");
  assert.ok(exitWait < 250, `waitForExit(25) took ${exitWait} ms`);
  assert.match(settled.error?.message ?? "", /primary failure[\s\S]*cleanup failed[\s\S]*output pipes stayed open/);
});

for (const sig of ["SIGHUP", "SIGINT", "SIGTERM"]) {
  test(`A4: ${sig} kills owned groups and exits with 128 + signal`, async (t) => {
    const worker = nodeWorker(`
      import { sleep, withHarness } from ${JSON.stringify(harnessUrl)};
      await withHarness("signals", async (harness) => {
        console.log(harness.spawn("fixture", "sleep", ["30"], { stdio: "ignore" }).pid);
        await sleep(30_000);
      });
    `);
    const fixture = Number(await worker.firstLine());
    t.after(() => forceKill(fixture));
    worker.kill(sig);
    const settled = await watchdog(worker.closed, 10_000);
    if (settled === "watchdog") worker.kill("SIGKILL");
    assert.deepEqual(settled.value, [128 + osConstants.signals[sig], null], worker.output.stderr);
    assert.ok(await waitGone(fixture), `fixture ${fixture} survived ${sig}`);
  });
}

test("A5: a value arriving after the deadline is a timeout", async () => {
  await assert.rejects(
    waitUntil("late probe", 15, async () => {
      await delay(125);
      return "ok";
    }),
    /late probe timed out after 15 ms/,
  );
});

test("A5: a predicate that never settles is bounded by the deadline", async () => {
  const settled = await watchdog(waitUntil("stuck probe", 15, () => new Promise(() => {})), 500);
  assert.match(settled.error?.message ?? String(settled), /stuck probe timed out after 15 ms/);
});

test("A5: onTimeout diagnostics are bounded", async () => {
  const settled = await watchdog(
    waitUntil("diagnosed probe", 15, () => false, { onTimeout: () => new Promise(() => {}) }),
    ph.DIAGNOSTIC_MS + 1500,
  );
  assert.match(settled.error?.message ?? String(settled), /diagnosed probe timed out[\s\S]*diagnostics timed out/);
});

test("A6: EPERM from a group with live members is an error", {
  skip: sandboxed ? false : "requires macOS sandbox-exec",
}, async (t) => {
  const worker = nodeWorker(`
    import { spawn } from "node:child_process";
    import { HarnessSignalError, signalProcessGroup } from ${JSON.stringify(harnessUrl)};
    const child = spawn("sleep", ["30"], { detached: true, stdio: "ignore" });
    console.log(child.pid);
    child.unref();
    try {
      console.log("RESULT", signalProcessGroup(child.pid, "SIGTERM"));
    } catch (error) {
      console.log(error instanceof HarnessSignalError ? "ERROR" : "OTHER", error.message);
    }
  `, { wrapper: SANDBOX_DENY_SIGNALS });
  const fixture = Number(await worker.firstLine());
  t.after(() => forceKill(fixture));
  await worker.closed;
  assert.match(worker.output.stdout, /ERROR cannot signal process group \d+ \(EPERM/, worker.output.stderr);
  assert.ok(alive(fixture));
});

test("A8: importing on Windows fails", () => {
  const result = spawnSync(process.execPath, ["--input-type=module", "-e", `
    Object.defineProperty(process, "platform", { value: "win32" });
    await import(${JSON.stringify(harnessUrl)});
  `], { encoding: "utf8", timeout: 10_000 });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /POSIX hosts only/);
});

test("a callback that throws null is still a failure", async () => {
  await assert.rejects(ph.withHarness(async () => {
    throw null;
  }), (error) => error === null);
});

test("withTimeout only accepts a function that starts the work", async () => {
  await assert.rejects(ph.withTimeout("eager operation", 100, Promise.resolve(1)), TypeError);
});

test("lines end at a newline, the EOF remainder is separate and decoding is strict", async () => {
  await ph.withHarness("lines", async (harness) => {
    const child = harness.spawn("writer", process.execPath, [
      "-e", "process.stdout.write(Buffer.from([0xff, 0x0a])); process.stdout.write('partial')",
    ]);
    await assert.rejects(child.readLine("bad line", 5000), TypeError);
    assert.equal(await child.readLineBytes("truncated line", 5000), null);
    assert.deepEqual(child.stdoutRemainder(), Buffer.from("partial"));
  });
});

test("noisy output cannot extend a shared deadline", async () => {
  await ph.withHarness("noise", async (harness) => {
    const child = harness.spawn("noisy", process.execPath, ["-e", "setInterval(() => console.log('noise'), 1)"]);
    const deadline = new ph.Deadline("marker", 200);
    const started = performance.now();
    await assert.rejects((async () => {
      for (;;) await child.readLine("marker", deadline);
    })(), ph.HarnessTimeoutError);
    assert.ok(performance.now() - started < 400);
  });
});

test("stderrLimit keeps only the tail of a noisy stream", async () => {
  await ph.withHarness("tail", async (harness) => {
    const child = harness.spawn("noisy", process.execPath, ["-e", "process.stderr.write('e'.repeat(100_000) + 'END')"], {
      stderrLimit: 8000,
    });
    await child.waitForExit("noisy exit", 5000);
    assert.equal(child.err.length, 8000);
    assert.ok(child.err.endsWith("END"));
  });
});

// -- second review (4098b74) ------------------------------------------------------------------------

test("a signal exits with 128 + signal even when the script listens for it too", { skip: process.platform === "win32" }, async () => {
  const result = spawnSync(process.execPath, ["--input-type=module", "-e", `
    import { withHarness, sleep } from ${JSON.stringify(harnessUrl)};
    process.on("SIGTERM", () => console.log("listener ran"));
    await withHarness(async (h) => {
      const c = h.spawn("helper", "sleep", ["30"], { stdio: "ignore" });
      console.log("PID", c.pid);
      process.kill(process.pid, "SIGTERM");
      await sleep(300);
      console.log("continued");
    });
  `], { env: cleanEnv(), encoding: "utf8", timeout: 10_000, killSignal: "SIGKILL" });
  const pid = Number(/PID (\d+)/.exec(result.stdout)?.[1]);
  try {
    assert.equal(result.status, 128 + osConstants.signals.SIGTERM, result.stdout + result.stderr);
    assert.doesNotMatch(result.stdout, /continued/);
    assert.ok(await waitGone(pid), `helper ${pid} survived`);
  } finally {
    if (pid > 1) try { process.kill(pid, "SIGKILL"); } catch {}
  }
});

test("work that outlives its deadline cannot spawn once cleanup started", async () => {
  let late;
  let refused;
  await assert.rejects(
    ph.withHarness((h) => ph.withTimeout("startup", 20, async () => {
      await delay(80);
      try {
        late = h.spawn("late", "sleep", ["30"], { stdio: "ignore" });
      } catch (error) {
        refused = error;
      }
      try {
        h.onCleanup("late", () => {});
      } catch (error) {
        refused = refused && error;
      }
    })),
    /startup timed out after 20 ms/,
  );
  await delay(150);
  try {
    assert.equal(late, undefined, `a late child ${late?.pid} was started`);
    assert.match(String(refused?.message), /after cleanup started/);
  } finally {
    if (late?.pid > 1) try { process.kill(late.pid, "SIGKILL"); } catch {}
  }
});

test("a group that cannot be probed does not stop the cleanup of the others", async () => {
  const harness = new ph.ProcessHarness("probe");
  const blind = harness.spawn("blind", "sleep", ["30"], { stdio: "ignore" });
  const other = harness.spawn("other", "sleep", ["30"], { stdio: "ignore" });
  await Promise.all([blind.waitForSpawn("spawn", 5_000), other.waitForSpawn("spawn", 5_000)]);
  blind._checkGone = () => {
    throw new ph.HarnessSignalError(`cannot list process group ${blind.pgid}: simulated`);
  };
  try {
    await assert.rejects(harness.reapAll({ graceMs: 100 }), (error) =>
      error instanceof ph.HarnessCleanupError && /simulated/.test(error.message));
    assert.ok(await waitGone(other.pid), "the probe failure stopped the other group's cleanup");
  } finally {
    try { process.kill(-blind.pgid, "SIGKILL"); } catch {}
  }
});

test("stderrLimit 0 keeps nothing", async () => {
  await ph.withHarness(async (h) => {
    const c = h.spawn("noisy", process.execPath, ["-e", "process.stderr.write('x'.repeat(1000))"], { stderrLimit: 0 });
    await c.waitForExit("exit", 5_000);
    assert.equal(c.err, "");
  });
});

test("Chrome startup near its deadline times out with the operation name", { skip: process.platform === "win32" }, async () => {
  const dir = await mkdtemp(join(tmpdir(), "nb-chrome-slow-"));
  const browser = join(dir, "slow-chrome");
  // Answers the target list with no page, so startup polls until its deadline.
  await writeFile(browser, `#!/usr/bin/env node
const http = require("node:http");
const fs = require("node:fs");
const profile = process.argv.find((arg) => arg.startsWith("--user-data-dir=")).split("=")[1];
const server = http.createServer((req, res) => res.end("[]"));
server.listen(0, "127.0.0.1", () => fs.writeFileSync(profile + "/DevToolsActivePort", server.address().port + "\\n"));
`, { mode: 0o755 });
  try {
    const result = spawnSync(process.execPath, ["--input-type=module", "-e", `
      import { withChromePage } from ${JSON.stringify(chromePageUrl)};
      await withChromePage(process.env.TEST_CHROME, () => {}, 1_000, { startupMs: 2_500 });
    `], { env: { ...cleanEnv(), TMPDIR: dir, TEST_CHROME: browser }, encoding: "utf8", timeout: 30_000, killSignal: "SIGKILL" });
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /Chrome startup timed out after 2500 ms/);
    assert.doesNotMatch(result.stderr, /ERR_OUT_OF_RANGE/);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});
