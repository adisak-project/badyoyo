// v4 2026-12-22: minimal service worker: lets phones install the app; always uses the network for fresh data
self.addEventListener('install',e=>self.skipWaiting());
self.addEventListener('activate',e=>e.waitUntil((async()=>{
  await self.clients.claim();
  // notifications were removed: phones that had turned them on are signed off here
  const quiet=f=>f().catch(()=>{});
  await quiet(async()=>(await self.registration.getNotifications()).forEach(n=>n.close()));
  await quiet(async()=>{if(self.navigator.clearAppBadge)await self.navigator.clearAppBadge()});
  await quiet(async()=>{const s=await self.registration.pushManager.getSubscription();if(s)await s.unsubscribe()});
})()));
self.addEventListener('fetch',()=>{});
