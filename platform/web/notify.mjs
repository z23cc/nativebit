import {connectLaunch} from "./launch.mjs";

export function connectNotifications(ctx, registration) {
  const launch = connectLaunch(ctx);
  const view = ctx.canvas.ownerDocument.defaultView;
  const api = view.Notification;
  const worker = view.navigator.serviceWorker;
  const supported = !!(api && registration?.active && registration.showNotification);
  const live = new Set();
  let closed = false;
  const message = ({data}) => {
    if (!closed && typeof data?.nbNotice === "string") launch.notice(data.nbNotice);
  };
  worker?.addEventListener("message", message);
  async function remove(id) {
    for (const item of await registration.getNotifications({tag: "nb:" + id})) item.close();
    live.delete(id);
  }
  async function run(op, s) {
    if (op === 5) {
      closed = true;
      worker?.removeEventListener("message", message);
    }
    if (op >= 4) { await Promise.all([...live].map(remove)); return 1; }
    if (op === 3) { await remove(s); return 1; }
    if (op === 1 && !view.navigator.userActivation?.isActive) return 4;
    const state = op === 1 ? await api.requestPermission() : api.permission;
    if (state !== "granted") return state === "denied" ? 2 : 0;
    if (op !== 2) return 1;
    const [id, title, body, ...fields] = s.split("\0");
    const actions = [];
    for (let i = 0; i < fields.length; i += 3)
      actions.push({action: fields[i+1], title: fields[i+2]});
    if (actions.length > (api.maxActions ?? 0)) return 3;
    await registration.showNotification(title, {body, actions, tag:"nb:" + id, data:{id}});
    live.add(id);
    if (closed) await remove(id);
    return 1;
  }
  return {
    ...launch,
    imports: {
      ...launch.imports,
      notify_supported: () => Number(supported),
      notify_send(op, s, done) {
        run(op, s).catch(() => -1).then(code => { if (!closed) { done(code); ctx.wake(); } });
      },
    },
    dispose() { run(5, "").catch(() => {}); launch.dispose(); },
  };
}
