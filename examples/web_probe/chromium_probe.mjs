import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { readFile, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

const [binary, url] = process.argv.slice(2);
const profile = await mkdtemp(join(tmpdir(), "nativebit-chrome-"));
const chrome = spawn(binary, [
  "--headless", "--remote-debugging-address=127.0.0.1", "--remote-debugging-port=0",
  `--user-data-dir=${profile}`, "--no-first-run", "--no-default-browser-check",
  ...(process.platform === "linux" ? ["--no-sandbox"] : []),
  "about:blank",
], { stdio: ["ignore", "ignore", "pipe"] });
let stderr = "";
chrome.stderr.on("data", chunk => { stderr = (stderr + chunk).slice(-8000); });
const closed = new Promise(resolve => {
  chrome.once("exit", resolve);
  chrome.once("error", error => { stderr += error.message; resolve(); });
});

async function eventually(read, name) {
  const deadline = Date.now() + 15_000;
  while (Date.now() < deadline) {
    const result = await read();
    if (result) return result;
    await delay(50);
  }
  throw new Error(`Timed out waiting for ${name}`);
}

let socket;
try {
  const port = await eventually(async () => {
    const file = await readFile(join(profile, "DevToolsActivePort"), "utf8")
      .catch(error => { if (error.code !== "ENOENT") throw error; });
    return file?.split("\n")[0];
  }, "Chrome debugging port");
  const endpoint = `http://127.0.0.1:${port}`;
  const [version, tabs] = await Promise.all(["version", "list"].map(async path =>
    (await fetch(`${endpoint}/json/${path}`, { signal: AbortSignal.timeout(3000) })).json()));
  const target = tabs.find(tab => tab.type === "page");
  assert(target, "Chrome opened no page target");
  socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => {
    const timeout = setTimeout(() => reject(new Error("CDP socket open timeout")), 5000);
    socket.addEventListener("open", () => { clearTimeout(timeout); resolve(); }, { once: true });
    socket.addEventListener("error", () => {
      clearTimeout(timeout);
      reject(new Error("CDP socket open error"));
    }, { once: true });
  });

  let nextId = 0;
  const pending = new Map();
  socket.addEventListener("message", ({ data }) => {
    const response = JSON.parse(data);
    pending.get(response.id)?.(response);
  });

  function call(method, params = {}) {
    return new Promise((resolve, reject) => {
      const id = ++nextId;
      const timeout = setTimeout(() => {
        pending.delete(id);
        reject(new Error(`${method} timed out`));
      }, 12_000);
      pending.set(id, response => {
        pending.delete(id);
        clearTimeout(timeout);
        if (response.error) reject(new Error(`${method}: ${response.error.message}`));
        else resolve(response.result);
      });
      socket.send(JSON.stringify({ id, method, params }));
    });
  }

  async function evaluate(expression) {
    const result = await call("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
    if (result.exceptionDetails) {
      throw new Error(result.exceptionDetails.exception?.description ?? result.exceptionDetails.text);
    }
    return result.result.value;
  }

  await call("Page.navigate", { url });
  await eventually(() => evaluate("Boolean(globalThis.probe)"), "probe module");
  await evaluate("probe.ready");
  assert.equal(await evaluate('typeof EditContext === "function"'), true, "EditContext unavailable");

  async function compose(path, between, after) {
    await evaluate(`probe.focus(${JSON.stringify(path)})`);
    await call("Input.imeSetComposition", { text: "ni", selectionStart: 2, selectionEnd: 2 });
    if (between) await evaluate(between);
    await call("Input.insertText", { text: "ni" });
    if (after) await evaluate(after);
  }
  await compose("EditContext", "probe.duringComposition()", "probe.afterComposition()");
  await compose("textarea");
  console.log(`P-WEB-2 ${version.Browser} / CDP ${version["Protocol-Version"]}`);
  const result = await evaluate("probe.finish()");
  const { nodes } = await call("Accessibility.getFullAXTree");
  const textbox = nodes.find(node => node.role?.value === "textbox" && node.name?.value === "Probe editor");
  assert(textbox && !textbox.ignored, "Chrome AX tree does not expose the Accepted ARIA mirror");
  console.log(JSON.stringify({ ...result, chromeAx: { role: textbox.role.value, name: textbox.name.value } }, null, 2));
  console.log("WEB_PROBE_PASS");
} catch (error) {
  console.error(stderr);
  throw error;
} finally {
  socket?.close();
  chrome.kill();
  let deadline;
  await Promise.race([closed, new Promise(resolve => {
    deadline = setTimeout(() => { chrome.kill("SIGKILL"); resolve(); }, 3000);
  })]);
  clearTimeout(deadline);
  await closed;
  await rm(profile, { force: true, recursive: true, maxRetries: 3 });
}
