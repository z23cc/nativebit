import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

// A cold Chrome on a hosted runner can take longer than the page assertion deadline.
async function waitForPage(chrome, profile) {
  const start = performance.now();
  const deadline = start + 45_000;
  let port;
  let stage = "DevToolsActivePort";
  while (performance.now() < deadline) {
    if (chrome.exitCode !== null || chrome.signalCode !== null) {
      throw new Error(`Chrome exited (${chrome.signalCode ?? chrome.exitCode}) waiting for ${stage}`);
    }
    if (!port) {
      const file = await readFile(join(profile, "DevToolsActivePort"), "utf8")
        .catch(error => { if (error.code !== "ENOENT") throw error; });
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
        const page = targets.find(target => target.type === "page" && target.webSocketDebuggerUrl);
        if (page) {
          console.log(`Chrome page ready in ${Math.round(performance.now() - start)} ms`);
          return page.webSocketDebuggerUrl;
        }
      } catch (error) {
        if (error.cause?.code !== "ECONNREFUSED" && error.name !== "TimeoutError") throw error;
        stage = `Chrome target list (${error.cause?.code ?? error.name})`;
      }
    }
    await delay(100);
  }
  throw new Error(`Chrome startup timed out after 45 s waiting for ${stage}`);
}

async function openSocket(endpoint) {
  const socket = new WebSocket(endpoint);
  try {
    await new Promise((resolve, reject) => {
      const complete = (error) => {
        clearTimeout(timer);
        if (error) reject(error);
        else resolve();
      };
      const timer = setTimeout(() => complete(new Error("CDP socket connection timed out")), 5000);
      socket.addEventListener("open", () => complete(), { once: true });
      socket.addEventListener("error", () => complete(new Error("CDP socket failed to connect")), { once: true });
      socket.addEventListener("close", () => complete(new Error("CDP socket closed during connect")), { once: true });
    });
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
    return new Promise((resolve, reject) => {
      const id = ++nextId;
      // Capture the caller before the timer loses the test's stack.
      const deadlineError = new Error(`${method} timed out after ${commandTimeout} ms`);
      const timeout = setTimeout(() => {
        pending.delete(id);
        reject(deadlineError);
      }, commandTimeout);
      pending.set(id, response => {
        pending.delete(id);
        clearTimeout(timeout);
        if (response.error) reject(new Error(`${method}: ${response.error.message}`));
        else resolve(response.result);
      });
      socket.send(JSON.stringify({ id, method, params }));
    });
  };
}

export async function withChromePage(binary, exercise, commandTimeout = 10_000) {
  const profile = await mkdtemp(join(tmpdir(), "nativebit-chrome-"));
  const chrome = spawn(binary, [
    "--headless", "--remote-debugging-address=127.0.0.1", "--remote-debugging-port=0",
    `--user-data-dir=${profile}`, "--no-first-run", "--no-default-browser-check",
    ...(process.platform === "linux" ? ["--no-sandbox", "--disable-dev-shm-usage"] : []),
    "about:blank",
  ], { stdio: ["ignore", "ignore", "pipe"] });
  let stderr = "";
  chrome.stderr.on("data", chunk => { stderr = (stderr + chunk).slice(-8000); });
  const closed = new Promise(resolve => chrome.once("close", resolve));
  let socket;
  try {
    await once(chrome, "spawn");
    socket = await openSocket(await waitForPage(chrome, profile));
    await exercise(cdp(socket, commandTimeout));
  } catch (error) {
    if (stderr) console.error(stderr);
    throw error;
  } finally {
    socket?.close();
    chrome.kill();
    const force = setTimeout(() => chrome.kill("SIGKILL"), 3000);
    await closed;
    clearTimeout(force);
    await rm(profile, { force: true, recursive: true, maxRetries: 3 });
  }
}
