// NEST v0.3 — authenticated test push, no scheduler yet.
import webpush from "npm:web-push@3.6.7";

const origin = "https://stralevl87-web.github.io";
const cors = {
  "Access-Control-Allow-Origin": origin,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const reply = (body: unknown, status=200) => new Response(JSON.stringify(body), {
  status, headers: {...cors, "Content-Type": "application/json", "Cache-Control": "no-store"}
});
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null,{status:204,headers:cors});
  if (req.method !== "POST") return reply({error:"Method not allowed"},405);
  try {
    const auth = req.headers.get("authorization") || "";
    if (!/^Bearer [^ ]+$/.test(auth)) return reply({error:"Sign in first"},401);
    const url = Deno.env.get("SUPABASE_URL")!;
    const apikey = Deno.env.get("SUPABASE_ANON_KEY") || req.headers.get("apikey") || "";
    // The existing RPC verifies the caller's signed JWT and NEST family membership.
    const member = await fetch(url+"/rest/v1/rpc/nest_read",{
      method:"POST", headers:{authorization:auth,apikey,"Content-Type":"application/json"},body:"{}"
    });
    if (!member.ok) return reply({error:"Family membership required"},403);
    await member.body?.cancel();
    const pub = Deno.env.get("NEST_VAPID_PUBLIC");
    const priv = Deno.env.get("NEST_VAPID_PRIVATE");
    if (!pub || !priv) return reply({error:"Push keys not configured"},503);
    const raw=await req.text();
    if(raw.length>12000) return reply({error:"Request too large"},413);
    const body=JSON.parse(raw);
    if(body.action==="key") return reply({publicKey:pub});
    if(body.action!=="test") return reply({error:"Invalid action"},400);
    const sub=body.subscription;
    if(!sub || typeof sub.endpoint!=="string" || sub.endpoint.length>4096) return reply({error:"Invalid subscription"},400);
    const endpoint=new URL(sub.endpoint);
    const host=endpoint.hostname;
    if(endpoint.protocol!=="https:" || endpoint.username || endpoint.password || endpoint.port || endpoint.hash ||
       !(host==="web.push.apple.com" || host.endsWith(".push.apple.com") || host==="fcm.googleapis.com" || host==="updates.push.services.mozilla.com"))
      return reply({error:"Unsupported push endpoint"},400);
    if(!/^[A-Za-z0-9_-]{87}$/.test(sub.keys?.p256dh||"") || !/^[A-Za-z0-9_-]{22}$/.test(sub.keys?.auth||""))
      return reply({error:"Invalid subscription keys"},400);
    const subscription={endpoint:sub.endpoint,keys:{p256dh:sub.keys.p256dh,auth:sub.keys.auth}};
    // Fixed, non-sensitive message. No arbitrary payloads or destinations.
    const task=(async()=>{
      await new Promise(resolve=>setTimeout(resolve,10000));
      try{
        const result=await webpush.sendNotification(subscription,JSON.stringify({
          title:"NEST",body:"Тестовое уведомление: связь с телефоном работает.",tag:"nest-test"
        }),{TTL:120,urgency:"high",timeout:15000,vapidDetails:{
          subject:"https://stralevl87-web.github.io/nest-family/",publicKey:pub,privateKey:priv
        }});
        console.log("NEST test push accepted",result.statusCode);
      }catch(e){console.error("NEST test push failed",(e as {statusCode?:number}).statusCode||"transport error");}
    })();
    EdgeRuntime.waitUntil(task);
    return reply({queued:true,delaySeconds:10},202);
  } catch(e) { console.error("NEST push request failed",e instanceof Error?e.name:"unknown");return reply({error:"Push request failed"},400); }
});
