import { startWorkbench } from "../../platform/web/js/nb_web_host.mjs";

try {
  await startWorkbench(document.querySelector("#workbench"), document.querySelector("#mirror"),
    new URL("./web_workbench.wasm", import.meta.url), {
      forceTextarea: new URLSearchParams(location.search).get("forceTextarea") === "1",
    });
} catch (error) {
  const output = document.querySelector("#failure");
  output.hidden = false;
  output.textContent = "Workbench failed to start. " + error.message;
  throw error;
}
