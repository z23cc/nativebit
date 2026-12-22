// Loaded as a classic script so the document and its revision travel together.
(() => {
  const revision = Number(document.currentScript.dataset.revision);
  const updates = new EventSource("/__nativebit_updates");
  let message;
  updates.onmessage = event => {
    const state = JSON.parse(event.data);
    if (state.revision !== revision) {
      updates.close();
      location.reload();
      return;
    }
    if (!state.error) return;
    if (!message) {
      const host = document.createElement("div");
      host.id = "nativebit-dev-error";
      host.toggleAttribute("data-initial", !revision);
      const root = host.attachShadow({ mode: "open" });
      root.innerHTML = `
        <style>
          :host {
            all: initial; position: fixed; z-index: 2147483647;
            bottom: 16px; left: 16px; width: min(600px, 100vw - 32px);
            font: 14px/1.5 system-ui, sans-serif; color: #f5f7fa;
          }
          :host([data-initial]) {
            bottom: 50%; left: 50%; transform: translate(-50%, 50%);
          }
          details {
            background: #191e27; border: 1px solid #48505e; border-radius: 10px;
            box-shadow: 0 5px 22px #0003;
          }
          summary { padding: 10px 15px; font-weight: 600; color: #ffb6a8; cursor: pointer }
          summary:focus-visible { outline: 2px solid #9dcaff; border-radius: 8px }
          span { float: right; color: #abb6c7; font-weight: 500 }
          pre {
            white-space: pre-wrap; overflow-wrap: anywhere; max-height: 30vh;
            overflow: auto; margin: 0; padding: 10px 15px; border-block: 1px solid #363e4b;
            font: 13px/1.55 ui-monospace, monospace;
          }
          p { margin: 9px 15px; font-size: 13px; color: #c0c9d7 }
        </style>
        <details open>
          <summary>Build failed <span>NativeBit</span></summary>
          <pre role="status" aria-live="polite" aria-atomic="true"></pre>
          <p></p>
        </details>`;
      root.querySelector("p").textContent = revision
        ? "Showing the last working build. Save a fix to reload."
        : "Save a fix to start the app here. See the terminal for details.";
      message = root.querySelector("pre");
      document.body.append(host);
    }
    message.textContent = state.error;
  };
})();
