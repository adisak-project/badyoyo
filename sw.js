// v3 2026-12-22: lets phones install the app, always uses the network for fresh data, and shows notifications.
// On Android the number on the app icon is the number of notifications still showing; iPhone and desktop use setAppBadge.
self.addEventListener('install',()=>self.skipWaiting());
self.addEventListener('activate',e=>e.waitUntil(self.clients.claim()));
self.addEventListener('fetch',()=>{});
async function badge(){if(!self.navigator.setAppBadge)return;const n=(await self.registration.getNotifications()).length;try{await(n?navigator.setAppBadge(n):navigator.clearAppBadge())}catch(e){}}
self.addEventListener('push',e=>e.waitUntil((async()=>{
  let m={};try{m=e.data.json()}catch(x){}
  await self.registration.showNotification(m.title||'ก๊วนตีแบดโยโย',{body:m.body||'',tag:m.tag||'info',data:{url:m.url||'./'},icon:'icon-192.png?v=3',badge:'badge-96.png',lang:'th'});
  await badge();
})()));
self.addEventListener('notificationclick',e=>{e.notification.close();e.waitUntil((async()=>{
  const url=new URL(e.notification.data?.url||'./',self.registration.scope).href;
  const open=(await self.clients.matchAll({type:'window',includeUncontrolled:true})).find(c=>c.url.startsWith(self.registration.scope));
  if(open){await open.focus();open.postMessage({go:new URL(url).hash})}else await self.clients.openWindow(url);
  await badge();
})())});
self.addEventListener('notificationclose',e=>e.waitUntil(badge()));
