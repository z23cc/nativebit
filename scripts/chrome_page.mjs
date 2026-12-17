import assert from "node:assert/strict";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { waitUntil, withHarness, withTimeout } from "./proc_harness.mjs";

// A cold Chrome on a hosted runner can take longer than the page assertion deadline.
async function waitForPage(chrome, profile) {
  const start = performance.now();
  let port;
  let stage = "DevToolsActivePort";
  return await waitUntil(
    "Chrome startup",
    45_000,
    async () => {
      if (chrome.exitCode !== null || chrome.signalCode !== null) {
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
            signal: AbortSignal.timeout(3000),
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
    await withTimeout(
      "CDP socket connect",
      5_000,
      new Promise((resolve, reject) => {
        socket.addEventListener("open", () => resolve(), { once: true });
        socket.addEventListener("error", () => reject(new Error("CDP socket failed to connect")), { once: true });
        socket.addEventListener("close", () => reject(new Error("CDP socket closed during connect")), { once: true });
      }),
    );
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
    const reply = new Promise((resolve, reject) => {
      pending.set(id, (response) => {
        pending.delete(id);
        if (response.error) reject(new Error(`${method}: ${response.error.message}`));
        else resolve(response.result);
      });
      socket.send(JSON.stringify({ id, method, params }));
    });
    return withTimeout(`CDP ${method}`, commandTimeout, reply).catch((err) => {
      pending.delete(id);
      throw err;
    });
  };
}

export async function withChromePage(binary, exercise, commandTimeout = 10_000) {
  const profile = await mkdtemp(join(tmpdir(), "nativebit-chrome-"));
  let chrome;
  try {
    return await withHarness("chrome-page", async (harness) => {
      chrome = harness.spawn(
        "chrome",
        binary,
        [
          "--headless", "--remote-debugging-address=127.0.0.1", "--remote-debugging-port=0",
          `--user-data-dir=${profile}`, "--no-first-run", "--no-default-browser-check",
          ...(process.platform === "linux" ? ["--no-sandbox"] : []), "about:blank",
        ],
        { stdio: ["ignore", "ignore", "pipe"] },
      );
      await chrome.waitForSpawn("Chrome spawn", 10_000);
      const socket = await openSocket(await waitForPage(chrome, profile));
      harness.onCleanup("cdp socket", () => socket.close());
      return await exercise(cdp(socket, commandTimeout));
    });
  } catch (error) {
    if (chrome?.err) console.error(chrome.err.slice(-8000));
    throw error;
  } finally {
    await rm(profile, { force: true, recursive: true, maxRetries: 3 });
  }
}
