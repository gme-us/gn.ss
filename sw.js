// GN.SS Chat service worker: shows notifications even when the chat tab is closed.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", e => e.waitUntil(self.clients.claim()));

self.addEventListener("push", e => {
  let d = {};
  try { d = e.data.json(); } catch (err) {}
  e.waitUntil((async () => {
    // If you're already looking at the chat, don't pop up a notification.
    const tabs = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    if (tabs.some(t => t.focused && t.url.includes("chat.html"))) return;
    await self.registration.showNotification(d.title || "New message", {
      body: d.body || "",
      tag: d.tag,
      renotify: true,
      icon: "favicon.ico",
      data: { url: d.url || "chat.html" }
    });
  })());
});

// Clicking the notification opens the chat (or switches to it if it's already open).
self.addEventListener("notificationclick", e => {
  e.notification.close();
  const url = new URL(e.notification.data.url, self.registration.scope).href;
  e.waitUntil((async () => {
    const tabs = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    const chat = tabs.find(t => t.url.includes("chat.html"));
    if (chat) { await chat.focus(); chat.postMessage({ open: url }); }
    else await self.clients.openWindow(url);
  })());
});
