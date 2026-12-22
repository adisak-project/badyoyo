// v2 2026-12-09: minimal service worker: lets phones install the app; always uses the network for fresh data
self.addEventListener('install',e=>self.skipWaiting());
self.addEventListener('activate',e=>self.clients.claim());
self.addEventListener('fetch',()=>{});
