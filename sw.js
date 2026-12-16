const CACHE='nest-shell-v100-rc3';
const SHELL=['./','./index.html','./style.css','./style.css?v=1.0.0-rc3','./app.js','./app.js?v=1.0.0-rc3','./recovery.js','./recovery.js?v=1.0.0-rc3','./manifest.webmanifest','./icon-192.png','./icon-512.png'];
self.addEventListener('install',e=>e.waitUntil((async()=>{
 const c=await caches.open(CACHE);
 await c.addAll(SHELL.map(url=>new Request(new URL(url,self.location.href),{cache:'reload'})));
 await self.skipWaiting();
})()));
self.addEventListener('activate',e=>e.waitUntil((async()=>{
 const keys=await caches.keys();
 await Promise.all(keys.filter(k=>k.startsWith('nest-shell-')&&k!==CACHE&&k!=='nest-shell-v100-rc2').map(k=>caches.delete(k)));
 await self.clients.claim();
})()));
self.addEventListener('fetch',e=>{
 const u=new URL(e.request.url);
 if(e.request.method!=='GET'||u.origin!==self.location.origin)return;
 if(e.request.mode==='navigate'){
  e.respondWith(caches.open(CACHE).then(c=>c.match('./index.html')).then(r=>r||fetch(e.request,{cache:'no-cache'})));return;
 }
 if(SHELL.some(x=>new URL(x,self.location.href).href===u.href)){
  e.respondWith(caches.open(CACHE).then(c=>c.match(e.request)).then(r=>r||fetch(e.request)));return;
 }
 if(['app.js','style.css','recovery.js'].some(x=>new URL(x,self.location.href).pathname===u.pathname)&&u.search==='?v=1.0.0-rc2')e.respondWith(caches.open('nest-shell-v100-rc2').then(c=>c.match(e.request)).then(r=>r||fetch(e.request)));
});

self.addEventListener('push',e=>{
 let payload={};
 try{payload=e.data?e.data.json():{}}catch{}
 e.waitUntil(self.registration.showNotification('NEST',{
  body:typeof payload.body==='string'?payload.body.slice(0,200):'Новое уведомление',
  icon:'./icon-192.png',tag:typeof payload.tag==='string'?payload.tag.slice(0,100):'nest-test',data:{url:self.registration.scope}
 }));
});
self.addEventListener('notificationclick',e=>{
 e.notification.close();
 e.waitUntil((async()=>{
  const target=self.registration.scope;
  const windows=await self.clients.matchAll({type:'window',includeUncontrolled:true});
  for(const client of windows){if(client.url.startsWith(target)&&'focus'in client)return client.focus()}
  return self.clients.openWindow(target);
 })());
});

self.addEventListener('message',e=>{if(e.data?.type==='NEST_SHELL_VERSION'&&e.ports?.[0])e.ports[0].postMessage({version:CACHE})});
