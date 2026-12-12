const params = new URLSearchParams(window.location.search);
const workload = params.get("workload") || "W0";
const role = params.get("role") || "peer-a";
const windowsBench = params.has("windowsBench");

const TOTAL_ROWS = 100000;
const ROW_H = 22;
const vl = document.getElementById("vl");
const spacer = document.getElementById("vl-spacer");
const search = document.getElementById("search");
const editor = document.getElementById("editor");
const card = document.getElementById("spring-card");
spacer.style.height = `${TOTAL_ROWS * ROW_H}px`;

function renderWindow(scrollTop) {
  const first = Math.max(0, Math.floor(scrollTop / ROW_H) - 2);
  const count = Math.ceil(vl.clientHeight / ROW_H) + 6;
  const end = Math.min(TOTAL_ROWS, first + count);
  const frag = document.createDocumentFragment();
  for (let i = first; i < end; i++) {
    const d = document.createElement("div");
    d.className = "vl-row";
    d.style.top = `${i * ROW_H}px`;
    d.textContent = `Row #${i} — NativeBit benchmark baseline payload`;
    frag.appendChild(d);
  }
  spacer.replaceChildren(frag);
}

function pct(arr, p) {
  if (!arr.length) return 0;
  const s = [...arr].sort((a, b) => a - b);
  const idx = Math.min(s.length - 1, Math.max(0, Math.floor(((s.length - 1) * p) / 100)));
  return Number(s[idx].toFixed(3));
}

function viewport(progress, samples_ms) {
  return {
    width_px: Math.round(innerWidth * devicePixelRatio),
    height_px: Math.round(innerHeight * devicePixelRatio),
    scale: devicePixelRatio,
    progress,
    samples_ms,
  };
}

renderWindow(0);

// Keep the existing double-rAF startup marker for both harnesses.
const t0 = performance.now();
function firstFrame(callback) {
  if (windowsBench && !document.hasFocus()) {
    window.addEventListener("focus", () => requestAnimationFrame(callback), { once: true });
  } else {
    requestAnimationFrame(callback);
  }
}
firstFrame(() => {
  requestAnimationFrame(() => {
    const rafMs = Number((performance.now() - t0).toFixed(3));
    if (workload === "W0" || workload === "W1") {
      window.nbBench.reportFirstPaint({
        raf_ms: rafMs,
        ...(windowsBench && { viewport: viewport(0, []) }),
      });
      return;
    }

    if (workload === "W2" || (workload === "W7" && role === "peer-a")) {
      const frames = workload === "W7" ? 120 : 240;
      const samples = [];
      let i = 0;
      let scrolled = true;
      function step() {
        const s0 = performance.now();
        const sy = 4000 + i * 420;
        vl.scrollTop = sy;
        renderWindow(sy);
        requestAnimationFrame(() => {
          samples.push(performance.now() - s0);
          if (windowsBench && (!document.hasFocus() || Math.abs(vl.scrollTop - sy) > 1)) {
            scrolled = false;
          }
          i++;
          if (i < frames) {
            step();
          } else {
            window.nbBench.reportResult({
              role,
              frames,
              ...(windowsBench && viewport(scrolled ? sy : -1, samples)),
              p50_ms: pct(samples, 50),
              p95_ms: pct(samples, 95),
              p99_ms: pct(samples, 99),
            });
          }
        });
      }
      step();
      return;
    }

    if (workload === "W3" || (workload === "W7" && role === "peer-b")) {
      const frames = 120;
      const samples = [];
      let i = 0;
      let seqA = 1;
      let seqR = 1;
      function step() {
        const s0 = performance.now();
        if (workload === "W3") {
          // Mirror NativeBit W3 stream flood: 8 append log chunks + 4 replace status updates per frame.
          let chunk = "";
          for (let k = 0; k < 8; k++) {
            chunk += `[log #${seqA++}] token stream payload\n`;
          }
          for (let r = 0; r < 4; r++) {
            card.textContent = `diag rev=${seqR++}`;
          }
          search.value = chunk.slice(-64);
        }
        editor.value += i % 2 === 0 ? "a" : "b";
        requestAnimationFrame(() => {
          samples.push(performance.now() - s0);
          i++;
          if (i < frames) {
            step();
          } else {
            window.nbBench.reportResult({
              role,
              frames,
              p50_ms: pct(samples, 50),
              p95_ms: pct(samples, 95),
              p99_ms: pct(samples, 99),
            });
          }
        });
      }
      step();
      return;
    }

    if (workload === "W6") {
      // Mirror NativeBit W6: active IME composition preserved while continuously scrolling 100k list.
      const frames = 60;
      const samples = [];
      let discarded = 0;
      let composing = true;
      editor.focus();
      editor.addEventListener("compositionend", () => {
        if (composing) discarded += 1;
      });
      editor.dispatchEvent(new CompositionEvent("compositionstart", { data: "" }));
      editor.dispatchEvent(new CompositionEvent("compositionupdate", { data: "zhongwen" }));
      let i = 0;
      function step() {
        const s0 = performance.now();
        const sy = (i + 1) * 120;
        vl.scrollTop = sy;
        renderWindow(sy);
        requestAnimationFrame(() => {
          samples.push(performance.now() - s0);
          i++;
          if (i < frames) {
            step();
          } else {
            composing = false;
            window.nbBench.reportResult({
              role,
              frames,
              p50_ms: pct(samples, 50),
              p95_ms: pct(samples, 95),
              discard_ime: discarded,
              marked_preserved: discarded === 0,
            });
          }
        });
      }
      step();
      return;
    }

    if (workload === "W4") {
      const frames = 240;
      const samples = [];
      let i = 0;
      let prev = performance.now();
      function step(now) {
        if (i > 0) samples.push(now - prev);
        prev = now;
        const phase = (i % 40) / 40;
        card.style.transform = `translate3d(${(phase * 24).toFixed(2)}px, 0, 0) scale(${(
          0.95 +
          0.05 * phase
        ).toFixed(4)})`;
        card.style.opacity = `${(0.5 + 0.5 * phase).toFixed(3)}`;
        i++;
        if (i <= frames) {
          requestAnimationFrame(step);
        } else {
          window.nbBench.reportResult({
            role,
            frames,
            p50_ms: pct(samples, 50),
            p95_ms: pct(samples, 95),
            p99_ms: pct(samples, 99),
          });
        }
      }
      requestAnimationFrame(step);
      return;
    }

    if (workload === "W5") {
      const frames = 60;
      const samples = [];
      const alpha = ["e", "t", "a", "o", "i", "n", "s", "r"];
      if (windowsBench) search.focus();
      const before = search.value;
      let edited = true;
      let i = 0;
      function step() {
        const s0 = performance.now();
        search.value += alpha[i % alpha.length];
        requestAnimationFrame(() => {
          samples.push(performance.now() - s0);
          if (windowsBench && (!document.hasFocus() || search.value.length !== before.length + i + 1)) {
            edited = false;
          }
          i++;
          if (i < frames) {
            step();
          } else {
            window.nbBench.reportResult({
              role,
              frames,
              ...(windowsBench && viewport(edited ? search.value.length - before.length : -1, samples)),
              p50_ms: pct(samples, 50),
              p95_ms: pct(samples, 95),
              p99_ms: pct(samples, 99),
            });
          }
        });
      }
      step();
    }
  });
});
