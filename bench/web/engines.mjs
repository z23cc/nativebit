// The browsers a check runs in. NATIVEBIT_BROWSER names one of them, CI runs the two on different machines.
const { chromium, webkit } = await import(process.env.PLAYWRIGHT_MODULE || "playwright");
const only = process.env.NATIVEBIT_BROWSER;

export const engines = [webkit, chromium].filter(engine => !only || engine.name() === only);
// A mirrored text is a textarea where the browser has no EditContext.
export const fieldText = field => field.evaluate(el => el.value ?? el.textContent);
if (!engines.length) throw new Error(`NATIVEBIT_BROWSER is ${only}, not chromium or webkit`);
