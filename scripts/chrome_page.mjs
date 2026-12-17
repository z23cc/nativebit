import assert from "node:assert/strict";
import { closeSync, openSync } from "node:fs";
import { mkdtemp, open, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { waitUntil, withHarness, withTimeout } from "./proc_harness.mjs";

// A cold Chrome on a hosted runner can take longer than the page assertion deadline.
async function waitForPage(chrome, profile, startupMs) {
  const start = performance.now();
  let port;
  let stage = "DevToolsActivePort";
  return await waitUntil(
    "Chrome startup",
    startupMs,
    async (deadline) => {
      if (chrome.exited) {
        throw new Error(`Chrome exited (${chrome.signalCode ?? chrome.exitCode}) waiting for ${stage}`);
      }
      if (!port) {
        const file = await readFile(join(profile, "DevToolsActivePort"), "utf8")
          .catch((error) => { if (error.code !== "ENOENT") throw error; });
        port = file?.match(/^(\d+)\r?\n/)?.[1];
      }
      if (port) {
        stage = "Chrome page target";
        try {
          const response = await fetch(`http://127.0.0.1:${port}/json/list`, {
            signal: AbortSignal.timeout(Math.max(1, Math.ceil(Math.min(3000, deadline.remaining())))),
          });
          if (!response.ok) throw new Error(`Chrome target list returned HTTP ${response.status}`);
          const targets = await response.json();
          const page = targets.find((target) => target.type === "page" && target.webSocketDebuggerUrl);
          if (page) {
            console.log(`Chrome page ready in ${Math.round(performance.now() - start)} ms`);
            return page.webSocketDebuggerUrl;
          }
        } catch (error) {
          if (error.cause?.code !== "ECONNREFUSED" && error.name !== "TimeoutError") throw error;
          stage = `Chrome target list (${error.cause?.code ?? error.name})`;
        }
      }
      return null;
    },
    { intervalMs: 100, onTimeout: () => `stage: ${stage}` },
  );
}

async function openSocket(endpoint) {
  const socket = new WebSocket(endpoint);
  try {
    await withTimeout("CDP socket connect", 5_000, () => new Promise((resolve, reject) => {
      socket.addEventListener("open", () => resolve(), { once: true });
      socket.addEventListener("error", () => reject(new Error("CDP socket failed to connect")), { once: true });
      socket.addEventListener("close", () => reject(new Error("CDP socket closed during connect")), { once: true });
    }));
  } catch (error) {
    socket.close();
    throw error;
  }
  return socket;
}

function cdp(socket, commandTimeout) {
  let nextId = 0;
  const pending = new Map();
  socket.addEventListener("message", ({ data }) => {
    const response = JSON.parse(data);
    pending.get(response.id)?.(response);
  });
  return function call(method, params = {}) {
    assert.equal(socket.readyState, WebSocket.OPEN, `CDP disconnected before ${method}`);
    const id = ++nextId;
    return withTimeout(`CDP ${method}`, commandTimeout, () => new Promise((resolve, reject) => {
      pending.set(id, (response) => {
        pending.delete(id);
        if (response.error) reject(new Error(`${method}: ${response.error.message}`));
        else resolve(response.result);
      });
      socket.send(JSON.stringify({ id, method, params }));
    })).finally(() => pending.delete(id));
  };
}

const STDERR_TAIL = 8000;

async function tail(path) {
  const file = await open(path, "r").catch(() => null);
  if (!file) return "";
  try {
    const { size } = await file.stat();
    const length = Math.min(size, STDERR_TAIL);
    const { buffer } = await file.read(Buffer.alloc(length), 0, length, size - length);
    return buffer.toString("utf8");
  } finally {
    await file.close();
  }
}

export async function withChromePage(binary, exercise, commandTimeout = 10_000, { startupMs = 45_000 } = {}) {
  const profile = await mkdtemp(join(tmpdir(), "nativebit-chrome-"));
  // Chrome's output goes to a file, not a pipe: Chrome can start helpers in their own session
  // (macOS GoogleUpdater) that inherit its stderr, and a pipe held outside the group fails
  // the harness cleanup.
  const log = join(profile, "chrome-stderr.log");
  try {
    return await withHarness("chrome-page", async (harness) => {
      const fd = openSync(log, "w");
      let chrome;
      try {
        chrome = harness.spawn(
          "chrome",
          binary,
          [
            "--headless", "--remote-debugging-address=127.0.0.1", "--remote-debugging-port=0",
            `--user-data-dir=${profile}`, "--no-first-run", "--no-default-browser-check",
            ...(process.platform === "linux" ? ["--no-sandbox"] : []), "about:blank",
          ],
          { stdio: ["ignore", fd, fd] },
        );
      } finally {
        closeSync(fd);
      }
      await chrome.waitForSpawn("Chrome spawn", 10_000);
      const socket = await openSocket(await waitForPage(chrome, profile, startupMs));
      harness.onCleanup("CDP socket", () => socket.close());
      return await exercise(cdp(socket, commandTimeout));
    });
  } catch (error) {
    const stderr = await tail(log);
    if (stderr) console.error(stderr);
    throw error;
  } finally {
    await rm(profile, { force: true, recursive: true, maxRetries: 3 });
  }
}
