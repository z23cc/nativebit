const { app, BrowserWindow, ipcMain } = require("electron");
const path = require("path");

function getArg(flag, fallback) {
  const idx = process.argv.indexOf(flag);
  if (idx !== -1 && idx + 1 < process.argv.length) {
    return process.argv[idx + 1];
  }
  return fallback;
}

const workload = getArg("--workload", "W0");
const windowsBench = process.argv.includes("--windows-bench");
const idleMs = Number(getArg("--idle-ms", "10000"));
const entryHrNs = process.hrtime.bigint();

function createWindow(width, height, role) {
  const win = new BrowserWindow({
    width,
    height,
    ...(windowsBench && { frame: false, useContentSize: true }),
    show: true,
    backgroundColor: "#0d111a",
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  win.loadFile(path.join(__dirname, "index.html"), {
    query: { workload, role, ...(windowsBench && { windowsBench: "1" }) },
  });
  return win;
}

function windowsInfo() {
  if (!windowsBench) return {};
  return {
    electron_version: process.versions.electron,
    chromium_version: process.versions.chrome,
    gpu_compositing: app.getGPUFeatureStatus().gpu_compositing,
  };
}

app.whenReady().then(() => {
  if (workload === "W0") {
    const win = createWindow(1080, 700, "peer-a");
    // The second rAF is a renderer milestone. It cannot confirm scanout.
    ipcMain.once("bench-first-paint", (_ev, payload) => {
      const doneHrNs = process.hrtime.bigint();
      const entryMs = Number(doneHrNs - entryHrNs) / 1e6;
      const line =
        "BENCH_JSON:" +
        JSON.stringify({
          workload: "W0",
          engine: "electron",
          electron_version: process.versions.electron,
          chromium_version: process.versions.chrome,
          entry_to_first_paint_ms: Number(entryMs.toFixed(3)),
          renderer_raf_ms: payload.raf_ms,
          ...(windowsBench && { ...windowsInfo(), ...payload.viewport }),
        }) +
        "\n";
      process.stdout.write(line, () => {
        win.close();
        app.quit();
      });
    });
    return;
  }

  if (workload === "W1") {
    const win = createWindow(1080, 700, "peer-a");
    ipcMain.once("bench-first-paint", (_ev, payload) => {
      setTimeout(() => {
        console.log("BENCH_IDLE_READY");
        setTimeout(() => {
          console.log(
            "BENCH_JSON:" +
              JSON.stringify({
                workload: "W1",
                engine: "electron",
                idle_ms: idleMs,
                ...(windowsBench && { ...windowsInfo(), ...payload.viewport }),
              })
          );
          win.close();
          app.quit();
        }, idleMs);
      }, 250);
    });
    return;
  }

  if (workload === "W7") {
    const wA = createWindow(1080, 700, "peer-a");
    const wB = createWindow(900, 600, "peer-b");
    const wI = createWindow(420, 620, "inspector");
    const results = {};
    ipcMain.on("bench-result", (_ev, data) => {
      results[data.role] = data;
      if (results["peer-a"] && results["peer-b"]) {
        console.log(
          "BENCH_JSON:" +
            JSON.stringify({
              workload: "W7",
              engine: "electron",
              peer_a_scroll_p95_ms: results["peer-a"].p95_ms,
              peer_b_input_p95_ms: results["peer-b"].p95_ms,
            })
        );
        wI.close();
        wB.close();
        wA.close();
        app.quit();
      }
    });
    return;
  }

  const dims = workload === "W5" ? [2560, 1440] : [1080, 700];
  const win = createWindow(dims[0], dims[1], "peer-a");
  ipcMain.once("bench-result", (_ev, data) => {
    const result = { workload, engine: "electron", ...windowsInfo(), ...data };
    process.stdout.write("BENCH_JSON:" + JSON.stringify(result) + "\n", () => {
      win.close();
      app.quit();
    });
  });
});

app.on("window-all-closed", () => {
  app.quit();
});
