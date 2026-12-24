self.addEventListener("notificationclick", event => {
  const id = event.notification.data?.id;
  if (!id || event.notification.tag !== "nb:" + id) return;
  const nbNotice = id + (event.action ? "/" + event.action : "");
  event.notification.close();
  event.waitUntil((async () => {
    const url = new URL("./index.html", self.registration.scope);
    for (const client of await self.clients.matchAll({type:"window"})) {
      if (new URL(client.url).pathname !== url.pathname) continue;
      client.postMessage({nbNotice});
      return client.focus();
    }
    url.searchParams.set("nb-notice", nbNotice);
    return self.clients.openWindow(url.href);
  })());
});
