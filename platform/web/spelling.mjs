// Browsers do not return their spelling results. Only the app supplies canvas annotations.
function pack(result, suggestions, length) {
  if (!Array.isArray(result)) return "";
  if (suggestions) return result.slice(0, 32).filter(word =>
    typeof word === "string" && word.length > 0 && word.length <= 256 && !/[\0\r\n]/.test(word)).join("\n");
  let ranges = "";
  for (const pair of result.slice(0, 1024)) {
    if (!Array.isArray(pair)) continue;
    const [a, b] = pair;
    if (Number.isInteger(a) && Number.isInteger(b) && a >= 0 && a < b && b <= length && b <= 65535) {
      ranges += String.fromCharCode(a, b);
    }
  }
  return ranges;
}

export function connectSpelling(context, { setup, check, suggest, learn } = {}) {
  const { mirror, wake } = context, hooks = setup?.(context) ?? {};
  const fields = new Set(), jobs = new Map(), replies = [];
  let serial = 0;
  const element = key => mirror.querySelector(`textarea[data-nb-id="${key}"]`);
  return {
    ...hooks,
    imports: {
      ...hooks.imports,
      spell_field(index, generation, on) {
        const key = (generation >>> 0) + ":" + (index >>> 0);
        if (on) fields.add(key);
        else {
          fields.delete(key);
          const el = element(key);
          if (el) el.spellcheck = false;
        }
      },
      spell_request(suggestions, text, language, emit) {
        const id = ++serial, controller = new AbortController();
        jobs.set(id, controller);
        const { signal } = controller;
        Promise.resolve().then(() => {
          if (!signal.aborted) return (suggestions ? suggest : check)?.(text, language, signal);
        }).then(result => pack(result, suggestions, text.length)).catch(() => "").then(data => {
          if (signal.aborted) return;
          replies.push(() => { if (jobs.delete(id)) emit(id, data); });
          wake();
        });
        return id;
      },
      spell_cancel(id) {
        jobs.get(id)?.abort();
        jobs.delete(id);
      },
      spell_learn(word, language) {
        Promise.resolve().then(() => learn?.(word, language)).catch(() => {});
      },
    },
    beforeStep() {
      hooks.beforeStep?.();
      for (const deliver of replies.splice(0)) deliver();
    },
    afterStep() {
      hooks.afterStep?.();
      for (const key of fields) {
        const el = element(key);
        if (el && !el.spellcheck) el.spellcheck = true;
      }
    },
    dispose() {
      for (const job of jobs.values()) job.abort();
      jobs.clear();
      fields.clear();
      replies.length = 0;
      hooks.dispose?.();
    },
  };
}
