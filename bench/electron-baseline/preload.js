const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("nbBench", {
  reportFirstPaint: (payload) => ipcRenderer.send("bench-first-paint", payload),
  reportResult: (payload) => ipcRenderer.send("bench-result", payload),
});
