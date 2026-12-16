'use strict';
const fs=require('node:fs'),path=require('node:path');
function appHarness(source,recoverySource){
 const map=new Map();let failStorage=false,seq=0,confirmAnswer=false,formEntries=[];
 const localStorage={getItem:k=>map.get(k)??null,setItem:(k,v)=>{if(failStorage)throw Error('quota');map.set(k,v)},removeItem:k=>map.delete(k)};
 const dialog={open:false,close(){this.open=false},showModal(){this.open=true}};
 const el={querySelectorAll:()=>[],textContent:'',innerHTML:'',style:{}};
 const document={querySelector:s=>s==='#modal'?dialog:el};
 const window={addEventListener:()=>{}},navigator={onLine:false};
 const crypto={randomUUID:()=>`00000000-0000-4000-8000-${String(++seq).padStart(12,'0')}`};
 const structuredClone=x=>JSON.parse(JSON.stringify(x)),TextEncoder=class{encode(s){return [...s]}},FormData=class{entries(){return formEntries[Symbol.iterator]()}},confirm=()=>confirmAnswer;
 const i=source.indexOf("$('#status').onclick=");if(i<0)throw Error('missing bootstrap anchor');
 return new Function('localStorage','document','window','navigator','crypto','structuredClone','TextEncoder','FormData','confirm','controls','console',recoverySource+'\n'+source.slice(0,i)+`
 return (async()=>{
 let count=0;
 const check=(v,label)=>{if(!v)throw Error('FAIL '+label);count++};
 const reset=()=>{store=blank();cfg={};auth=null;cloudError='';syncing=false;controls.clear();diskRaw=null;storageIssue='';editorBaseline=null;modalBusy=false;controls.dialog.open=false;render=()=>{};status=()=>{};toast=()=>{}};
 reset();
 const id='00000000-0000-4000-8000-000000000111',id2='00000000-0000-4000-8000-000000000222';
 const item={id,type:'task',title:'one',date:'2026-12-16',done:false,deleted:false};
 check(put(item),'save local');check(store.items[id].title==='one','saved title');check(Object.keys(store.queue).length===0,'local no queue');
 controls.fail(true);check(!put({...item,title:'lost'}),'quota rejected');check(store.items[id].title==='one','old state intact');controls.fail(false);
 check(captureSnapshot(true),'snapshot saved');check(snapshots().length>=1,'snapshot readable');
 cfg={url:'mock'};auth={email:'test'};check(put({...item,title:'offline'}),'offline write');check(store.queue[id].base===0,'queued base');await sync();check(store.items[id].title==='offline'&&Object.keys(store.queue).length===1,'offline survives');
 navigator.onLine=true;rpc=async()=>{throw Error('network')};await sync();check(store.queue[id]&&store.items[id].title==='offline','network error retains queue');
 rpc=async(name)=>name==='nest_write'?{conflict:false,rev:1}:[{id,rev:1,data:{...store.items[id]}}];await sync();check(!store.queue[id]&&store.items[id].rev===1,'ack clears pending');
 navigator.onLine=false;put({...store.items[id],title:'mine'});navigator.onLine=true;
 const remote={...item,title:'theirs',rev:2};rpc=async(name)=>name==='nest_write'?{conflict:true,rev:2,item:remote}:[{id,rev:2,data:remote}];await sync();check(store.items[id].title==='mine'&&store.backup[id].remote.title==='theirs','conflict retains both');check(store.queue[id]&&cloudError==='Есть конфликт','conflict visible');
 reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=false;put(item);navigator.onLine=true;
 let writes=0,serverItem;rpc=async(name,body)=>{if(name==='nest_write'){writes++;serverItem=body.p_data;if(writes===1)put({...store.items[id],title:'edited in flight'});return {conflict:false,rev:writes}}return [{id,rev:writes,data:serverItem}]};
 await sync();check(store.items[id].title==='edited in flight'&&store.queue[id].base===1,'edit during request survives');await sync();check(!store.queue[id]&&store.items[id].rev===2&&store.items[id].title==='edited in flight','next sync sends latest');
 reset();store.items[id]={...item,type:'list',deleted:true};store.items[id2]={id:id2,type:'entry',title:'child',parent:id};check(all('entry').length===0,'deleted parent hides entries');store.items[id].deleted=false;check(all('entry').length===1,'restore parent shows entries');
 const monthly={...item,date:'2024-01-31',repeat:'monthly'};check(occursOn(monthly,'2024-02-29')&&occursOn(monthly,'2024-03-31')&&!occursOn(monthly,'2024-03-30'),'month end repeat');check(occursOn({...item,date:'2024-02-29',repeat:'yearly'},'2025-02-28'),'leap year repeat');check(!occursOn({...monthly,repeatUntil:'2024-02-01'},'2024-02-29'),'repeat end');
 reset();controls.dialog.open=true;controls.entries([['title','old']]);editorBaseline=editorSignature();check(!editorDirty(),'clean editor');controls.entries([['title','new']]);check(editorDirty(),'dirty editor');check(!close()&&controls.dialog.open,'cancel discard stays');controls.confirm(true);check(close()&&!controls.dialog.open,'confirmed discard closes');
 controls.dialog.open=true;controls.entries([['title','draft']]);editorBaseline='different';controls.confirm(false);check(close(true)&&!controls.dialog.open,'successful save bypasses discard');
 controls.dialog.open=true;modalBusy=true;check(!close()&&controls.dialog.open,'cannot close pending submit');modalBusy=false;close(true);
 check(planRecovery({items:{[id]:item}},{}).items.length===1,'planner available to app');
 reset();put(item);const missing={...item,id:id2,title:'Missing'};const raw={items:{[id]:{...item,title:'old copy'},[id2]:missing}};
 let submitRecovery;modal=(title,body,actions,handler)=>{modalSerial++;controls.dialog.open=true;submitRecovery=handler};backups=()=>{};
 controls.dialog.open=true;await recoveryPreview(raw,modalSerial);check(typeof submitRecovery==='function','preview registers confirmation');
 await submitRecovery(new Set(['family-confirm']));check(store.items[id].title==='one'&&store.items[id2].title==='Missing','add only missing data');
 check(store.items[id2].rev===0&&store.items[id2].reminderTime==='','restore resets revision and reminders');
 check(snapshots().some(s=>!s.store.items[id2]&&s.store.items[id]),'pre-import snapshot');
 await recoveryPreview(raw,modalSerial);let rejected=false;try{await submitRecovery(new Set())}catch{rejected=true}check(rejected,'requires family confirmation');
 reset();controls.dialog.open=true;await recoveryPreview({items:{[id]:item}},modalSerial);controls.fail(true);rejected=false;try{await submitRecovery(new Set(['family-confirm']))}catch{rejected=true}check(rejected&&!store.items[id]&&!syncing,'quota failure leaves recovery unchanged');controls.fail(false);
 reset();controls.dialog.open=true;await recoveryPreview({items:{[id]:item}},modalSerial);put({...item,title:'new after preview'});rejected=false;try{await submitRecovery(new Set(['family-confirm']))}catch{rejected=true}check(rejected&&store.items[id].title==='new after preview','stale preview rejected');
 reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=false;rejected=false;try{await recoveryPlan({items:{[id]:item}})}catch{rejected=true}check(rejected&&!syncing,'cloud recovery requires online');
 reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=true;rpc=async(name)=>{if(name==='nest_read')return [{id,rev:1,data:item}];throw Error('unexpected write')};
 const preview=await recoveryPlan({items:{[id]:item,[id2]:missing}});check(preview.items.length===1&&preview.items[0].id===id2,'cloud recovery skips remote ID');


reset();store.items[id]={...item,title:'Buy milk',owner:'a'};store.items[id2]={id:id2,type:'event',title:'Buy flowers',owner:'d',date:'2026-12-17'};check(searchMatches('buy','task','a').length===1,'search type and owner');check(searchMatches('buy','event','a').length===0,'search owner exclusion');check(searchMatches('BUY','all','all').length===2,'case insensitive search');
reset();store.items[id]={...item,type:'list',title:'Groceries'};store.items[id2]={id:id2,type:'entry',title:'Milk',parent:id};check(searchMatches('groceries','entry','g').length===1,'search by parent list');store.items[id].deleted=true;check(searchMatches('milk').length===0,'exclude deleted parent');
reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=true;store.items[id]={...item,rev:4};rpc=async()=>[{id,rev:3,data:{...item,title:'stale'}}];await sync();check(store.items[id].rev===4&&store.items[id].title==='one','ignore stale cloud revision');
reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=false;put(item);store.backup={[id]:{local:item,remote:{...item,title:'remote'},rev:2}};navigator.onLine=true;let conflictWrites=0;rpc=async(name)=>{if(name==='nest_write'){conflictWrites++;throw Error('unexpected retry')}return [{id,rev:2,data:{...item,title:'remote'}}]};await sync();check(conflictWrites===0&&store.queue[id]&&cloudError==='Есть конфликт','conflict not retried automatically');

 reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=false;put(item);store.backup={[id]:{local:item,remote:item,rev:0}};check(!activeConflict(id),'historical backup is not active conflict');navigator.onLine=true;rpc=async(name)=>name==='nest_write'?{conflict:false,rev:1}:[{id,rev:1,data:item}];await sync();check(!store.queue[id]&&!store.backup[id],'historical conflict does not block sync');

 reset();put(item);const original=store.items[id].title;localStorage.setItem(KEY,JSON.stringify({items:{[id]:{...item,title:'other tab'}},queue:{},backup:null}));check(!put({...item,title:'stale tab'}),'other tab blocks stale write');check(JSON.parse(localStorage.getItem(KEY)).items[id].title==='other tab'&&store.items[id].title===original,'other tab data preserved');
 reset();localStorage.setItem(KEY,'{broken');store=loadStore();check(storageIssue&&Object.keys(store.items).length===0,'corrupt store detected');check(!put(item)&&localStorage.getItem(KEY)==='{broken','corrupt bytes never overwritten');
 reset();localStorage.setItem(KEY,JSON.stringify({items:{[id]:item},queue:{[id2]:{base:0,nonce:'bad'}},backup:null}));store=loadStore();check(!!storageIssue,'orphan queue rejected');
 reset();put(item);const previous=localStorage.getItem(KEY);cfg={url:'mock'};auth={email:'test'};navigator.onLine=true;rpc=async()=>[{id,rev:2,data:{id,type:'task'}}];await sync();check(localStorage.getItem(KEY)===previous&&cloudError==='Облако недоступно','invalid cloud row not applied');
 reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=false;put(item);store.backup={[id]:{local:item,remote:{...item,title:'other'},rev:2}};put({...item,title:'new local conflict edit'});check(store.backup[id].local.title==='new local conflict edit','conflict shows current local changes');
 reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=false;put(item);navigator.onLine=true;rpc=async()=>{localStorage.setItem(KEY,JSON.stringify({items:{[id]:{...item,title:'parallel tab'}},queue:{},backup:null}));return {conflict:false,rev:1}};await sync();check(storageIssue&&JSON.parse(localStorage.getItem(KEY)).items[id].title==='parallel tab','concurrent storage write during RPC preserved');

 reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=false;put(item);navigator.onLine=true;rpc=async()=>({conflict:false,rev:0});await sync();check(store.queue[id]&&store.items[id].title==='one','invalid ACK retains queue');
 check(validWriteReply({conflict:false,rev:2},id,1),'valid ACK');check(!validWriteReply({conflict:false,rev:'2'},id,1),'reject string revision');check(!validWriteReply({conflict:true,rev:2,item:{...item,id:id2}},id,1),'reject mismatched conflict id');check(validWriteReply({conflict:true,rev:0,item:null},id,1),'missing server row conflict');
 reset();cfg={url:'mock'};auth={email:'test'};navigator.onLine=false;put(item);navigator.onLine=true;rpc=async()=>({conflict:true,rev:2,item:{...item,id:id2}});await sync();check(store.queue[id]&&!store.backup,'bad conflict does not corrupt state');
 reset();const many={};for(let i=0;i<2000;i++){const k='00000000-0000-4000-8000-'+String(i+1000).padStart(12,'0');many[k]={id:k,type:'task',title:'Test '+i,owner:i%2?'a':'d',date:'2026-12-16'}}store.items=many;check(searchMatches('Test','task','a').length===1000,'search 2000 records');check(all('task').length===2000,'all 2000 records retained');

 reset();controls.dialog.open=true;pushBusy=true;let prevented=0;check(requestModalClose({preventDefault(){prevented++},stopPropagation(){prevented++}})&&!controls.dialog.open&&prevented===2,'close works during background push check');pushBusy=false;
 controls.dialog.open=true;modalBusy=true;check(!requestModalClose()&&controls.dialog.open,'explicit save retains dialog');modalBusy=false;check(requestModalClose()&&!controls.dialog.open,'close after save');
 controls.dialog.open=true;controls.entries([['title','dirty']]);editorBaseline='old';controls.confirm(false);check(!requestModalClose()&&controls.dialog.open,'dirty task still protected');controls.confirm(true);check(requestModalClose()&&!controls.dialog.open,'confirmed close');

 reset();pushBusy=false;check(publishedShell("const CACHE='nest-shell-v100-rc3';")===SHELL_VERSION,'published shell parser');check(publishedShell('<html>error</html>')===null,'reject invalid version response');check(updateCanReload(),'safe update gate');syncing=true;check(!updateCanReload(),'block reload during sync');syncing=false;pushBusy=true;check(!updateCanReload(),'block reload during push registration');pushBusy=false;modalBusy=true;check(!updateCanReload(),'block reload during save');modalBusy=false;controls.dialog.open=true;controls.entries([['title','dirty']]);editorBaseline='old';check(!updateCanReload(),'block reload with dirty form');
 return count;
 })();
 `)(localStorage,document,window,navigator,crypto,structuredClone,TextEncoder,FormData,confirm,{clear:()=>{map.clear();failStorage=false;confirmAnswer=false},fail:v=>failStorage=v,dialog,entries:v=>formEntries=v,confirm:v=>confirmAnswer=v},{warn:()=>{}});
}
appHarness(fs.readFileSync(path.join(__dirname,'../app.js'),'utf8'),fs.readFileSync(path.join(__dirname,'../recovery.js'),'utf8')).then(n=>console.log('App checks passed: '+n)).catch(e=>{console.error(e);process.exitCode=1});
