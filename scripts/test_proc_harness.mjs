import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { access, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { constants } from "node:fs";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import { test } from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { signalProcessGroup, waitUntil } from "./proc_harness.mjs";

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
          await withTimeout("fixture operation", 25, new Promise(() => {}));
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

test("Darwin zombie-group EPERM is treated as an empty group", {
  skip: process.platform !== "darwin",
}, (t) => {
  const kill = t.mock.method(process, "kill", () => {
    throw Object.assign(new Error("zombie-only process group"), { code: "EPERM" });
  });
  assert.equal(signalProcessGroup(123, "SIGTERM"), false);
  assert.deepEqual(kill.mock.calls[0].arguments, [-123, "SIGTERM"]);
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

  for (const [fault, error] of [
    ["fail_after_spawn:chrome", /HarnessFaultError: injected harness fault \(fail_after_spawn\): chrome/],
    ["timeout:Chrome", /HarnessTimeoutError: Chrome spawn timed out/],
    ...(usingRealChrome
      ? [["timeout:CDP Page.enable", /HarnessTimeoutError: CDP Page.enable timed out/]]
      : []),
  ]) {
    await t.test(fault, async () => {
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
    });
  }
});
