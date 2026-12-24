import {strict as assert} from "node:assert";
import {connectNotifications} from "../notify.mjs";
import {connectIndicators} from "../indicators.mjs";

let requests = 0, message, clicks, client, cold, focused = 0;
const shown = new Map(), badges = [];
const Notification = {
  permission: "default", maxActions: 1,
  async requestPermission() { requests++; return this.permission; },
};
const navigator = {
  serviceWorker: {
    addEventListener(type, fn) { assert.equal(type,"message"); message = fn; },
    removeEventListener(_, fn) { assert.equal(message, fn); message = null; },
  },
  userActivation: {isActive: false},
  async setAppBadge(n) { badges.push(n); }, async clearAppBadge() { badges.push(0); },
};
const view = {Notification, navigator, location:new URL("https://example.test/app/index.html")};
const ctx = {canvas:{ownerDocument:{defaultView:view}}, wake() {}};
const registration = {
  active: true, scope:"https://example.test/app/",
  async showNotification(title, opts) {
    shown.set(opts.tag, {title, ...opts, close:()=>shown.delete(opts.tag)});
  },
  async getNotifications({tag} = {}) { return !tag ? [...shown.values()] : shown.has(tag) ? [shown.get(tag)] : []; },
};
const api = connectNotifications(ctx,registration);
const send = (op, value = "") => new Promise(resolve => api.imports.notify_send(op, value, resolve));
const payload = "abc\0<plain>\0hello \u0026 你好\0b\0open\0Show";
assert.equal(api.imports.notify_supported(),1);
assert.equal(await send(0),0);
assert.equal(await send(2,payload),0);
assert.equal(requests,0);
assert.equal(await send(1),4);
assert.equal(requests,0);
navigator.userActivation.isActive = true;
Notification.permission = "denied";
assert.equal(await send(1),2);
assert.equal(await send(2,payload),2);
assert.equal(requests,1);
assert.equal(shown.size,0);
Notification.permission = "granted";
assert.equal(await send(2,payload + "\0b\0second\0Other"),3);
assert.equal(await send(2,payload),1);
assert.equal(shown.get("nb:abc").title,"<plain>");
assert.deepEqual(shown.get("nb:abc").actions,[{action:"open",title:"Show"}]);
await send(2,payload.replace("<plain>","again"));
assert.equal(shown.size,1);
assert.equal(shown.get("nb:abc").title,"again");
await send(3,"abc");
assert.equal(shown.size,0);
await send(2,payload);
await send(2,payload.replace("abc","def"));
await send(4);
assert.equal(shown.size,0);

assert.equal(await send(6,payload),3);
Object.defineProperty(Notification,"prototype",{value:{silent:false}});
assert.equal(await send(6,payload),1);
assert.equal(shown.get("nb:abc").silent,true);
await registration.showNotification("old",{tag:"nb:old"});
await registration.showNotification("other",{tag:"other"});
await send(4);
assert.equal(await send(9),1);
assert.equal(api.imports.notify_ids(),"old");
await send(7);
assert.deepEqual([...shown.keys()],["other"]);
shown.clear();

globalThis.self = {
  registration, addEventListener(name,f) { assert.equal(name,"notificationclick"); clicks = f; },
  clients: {async matchAll() { return client ? [client] : []; }, async openWindow(url) { cold = url; }},
};
await import("../notify-worker.mjs");
async function fire(action) {
  await send(2,payload);
  let event;
  clicks({notification: shown.get("nb:abc"),action, waitUntil(p) { event = p; }});
  await event;
  assert.equal(shown.size,0);
}
client = {url:view.location.href, postMessage(data) { message({data}); }, focus() { focused++; }};
await fire("open");
assert.equal(focused,1);
assert.equal(api.imports.launch_take(),"nabc\0open");
message({data:{nbNotice:"abc/open/unsafe"}});
assert.equal(api.imports.launch_take(),"");
client = null;
await fire("");
assert.equal(cold,view.location.href+"?nb-notice=abc");
await send(2,payload);
api.dispose();
await new Promise(resolve=>setImmediate(resolve));
assert.equal(shown.size,0);
assert.equal(message,null);
view.location = new URL(cold);
const next = connectNotifications(ctx);
assert.equal(next.imports.launch_take(),"nabc");
assert.equal(next.imports.notify_supported(),0);
next.dispose();

const badge = connectIndicators(ctx);
assert.equal(badge.imports.badge_supported(),1);
await badge.imports.badge_send(9,4,(id,code)=>assert.deepEqual([id,code],[9,0]));
badge.dispose();
assert.deepEqual(badges,[4,0]);
delete navigator.setAppBadge;
assert.equal(connectIndicators(ctx).imports.badge_supported(),0);
console.log("NOTIFY_WEB_PASS");
