// NEST scheduled reminders. Only the server's random scheduler secret can invoke this function.
import webpush from "npm:web-push@3.6.7";
import {timingSafeEqual} from "node:crypto";
const reply=(body:unknown,status=200)=>Response.json(body,{status,headers:{"Cache-Control":"no-store"}});
function allowedEndpoint(raw:string){
 try{const u=new URL(raw);return u.protocol==="https:"&&!u.username&&!u.password&&!u.port&&!u.hash&&(u.hostname==="web.push.apple.com"||u.hostname.endsWith(".push.apple.com")||u.hostname==="fcm.googleapis.com"||u.hostname==="updates.push.services.mozilla.com")}catch{return false}
}
async function rpc(name:string,body:unknown={}){
 const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
 if(!url||!key)throw Error("Server credentials missing");
 const r=await fetch(url+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify(body),signal:AbortSignal.timeout(10000)});
 if(!r.ok)throw Error("Database RPC "+name+" HTTP "+r.status);
 return r.status===204?null:await r.json();
}
Deno.serve(async(req)=>{
 if(req.method!=="POST")return reply({error:"Method not allowed"},405);
 const secret=Deno.env.get("NEST_CRON_SECRET")||"",provided=req.headers.get("x-nest-cron-secret")||"";
 const enc=new TextEncoder(),a=enc.encode(secret),b=enc.encode(provided);
 if(!/^[a-f0-9]{64}$/.test(secret)||a.length!==b.length||!timingSafeEqual(a,b))return reply({error:"Unauthorized"},401);
 const pub=Deno.env.get("NEST_VAPID_PUBLIC"),priv=Deno.env.get("NEST_VAPID_PRIVATE");
 if(!pub||!priv)return reply({error:"Push keys missing"},503);
 try{
  const body=await req.json();
  if(body.mode==="check")return reply({ok:true,mode:"check"});
  if(body.mode!=="run")return reply({error:"Invalid mode"},400);
  const rows=await rpc("nest_claim_reminders");
  const alerts=await rpc("nest_claim_task_alerts").catch(e=>{console.error("Task alerts unavailable",e.message);return []});
  if(Array.isArray(alerts)&&Array.isArray(rows))rows.push(...alerts);
  if(!Array.isArray(rows))throw Error("Invalid claim response");
  let accepted=0,failed=0,unrecorded=0;
  // Limit parallel requests while keeping the batch within Edge execution limits.
  for(let i=0;i<rows.length;i+=10)await Promise.all(rows.slice(i,i+10).map(async(row)=>{
   let ok=false;
   try{
    if(!allowedEndpoint(row.subscription?.endpoint))throw Error("Invalid endpoint");
    await webpush.sendNotification(row.subscription,JSON.stringify({
     title:"NEST",body:(({task:"Задача: ",event:"Событие: ",assigned:"Вам назначена задача: ",completed:"Выполнена задача: ",created_task:"Новая задача: ",created_event:"Новое событие: "} as Record<string,string>)[row.kind]||"Напоминание: ")+String(row.item_title||"Напоминание").slice(0,150),
     tag:"nest-reminder-"+row.log_id
    }),{TTL:600,urgency:"high",timeout:8000,vapidDetails:{
     subject:"https://stralevl87-web.github.io/nest-family/",publicKey:pub,privateKey:priv
    }});
    ok=true;accepted++;
   }catch(e){failed++;console.error("Push failed",row.log_id,(e as {statusCode?:number}).statusCode||"transport");}
   try{await rpc("nest_finish_reminder",{p_id:row.log_id,p_ok:ok})}catch{unrecorded++;}
  }));
  return reply({claimed:rows.length,accepted,failed,unrecorded});
 }catch(e){console.error("Reminder dispatch failed",e instanceof Error?e.message:"unknown");return reply({error:"Dispatch failed"},500)}
});
