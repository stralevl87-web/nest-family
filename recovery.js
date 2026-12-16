'use strict';
function planRecovery(raw,existing,remote=[]){
 const obj=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
 const own=(x,k)=>Object.prototype.hasOwnProperty.call(x,k);
 const uuid=x=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
 const str=(v,max,def='')=>{if(v===undefined||v===null)return def;if(typeof v!=='string'||v.length>max)throw Error('Некорректное текстовое поле');return v};
 const bool=v=>{if(v===undefined)return false;if(typeof v!=='boolean')throw Error('Некорректное логическое поле');return v};
 const date=v=>{v=str(v,10);if(!v)return '';if(!/^\d{4}-\d{2}-\d{2}$/.test(v)||!Number.isFinite(Date.parse(v+'T00:00:00Z'))||new Date(v+'T00:00:00Z').toISOString().slice(0,10)!==v)throw Error('Некорректная дата');return v};
 const time=v=>{v=str(v,5);if(v&&!/^([01]\d|2[0-3]):[0-5]\d$/.test(v))throw Error('Некорректное время');return v};
 if(!obj(raw)||!obj(raw.items))throw Error('Это не резервная копия NEST');
 const keys=Object.keys(raw.items);if(keys.length>5000)throw Error('Слишком много записей (максимум 5000)');
 const validated=[];
 for(const id of keys){
  const x=raw.items[id];if(!uuid(id)||!obj(x)||x.id!==id||!['task','event','list','entry'].includes(x.type))throw Error('Некорректный идентификатор или тип записи');
  const title=str(x.title,180).trim();if(!title)throw Error('Пустое название');
  const y={id,type:x.type,title,done:bool(x.done),deleted:bool(x.deleted),parent:null};
  if(x.type==='entry'){if(!uuid(x.parent))throw Error('Некорректный родитель списка');y.parent=x.parent}
  if(x.type==='task'||x.type==='event'){
   y.owner=['a','d','g'].includes(x.owner)?x.owner:'g';y.date=date(x.date);y.notes=str(x.notes,3000);y.repeat=str(x.repeat,12,'none')||'none';
   if(!['none','daily','weekdays','weekly','biweekly','monthly','yearly'].includes(y.repeat))throw Error('Некорректное повторение');
   y.repeatUntil=date(x.repeatUntil);
   if(y.repeat==='none')y.repeatUntil='';
   if((x.type==='event'||y.repeat!=='none')&&!y.date)throw Error('Отсутствует дата');
   if(y.repeatUntil&&y.repeatUntil<y.date)throw Error('Некорректный конец серии');
   // Recovery deliberately does not re-enable push for historical records.
   y.reminderTime='';y.reminderOffsets=[];y.reminderTz=str(x.reminderTz,100);
  }
  if(x.type==='event'){y.time=time(x.time);y.end=time(x.end);if(y.end&&(!y.time||y.end<y.time))throw Error('Некорректное окончание события')}
  if(x.type==='task'){
   y.priority=x.priority==='high'?'high':'normal';
   const ds=x.completedDates??[];if(!Array.isArray(ds)||ds.length>5000)throw Error('Некорректная история выполнения');
   y.completedDates=[...new Set(ds.map(d=>{if(!d)throw Error('Пустая дата выполнения');return date(d)}))].sort();
   const sub=x.subtasks??[];if(!Array.isArray(sub)||sub.length>30)throw Error('Некорректные подзадачи');
   y.subtasks=sub.map(t=>{if(!obj(t))throw Error('Некорректная подзадача');const title=str(t.title,120).trim();if(!title)throw Error('Пустая подзадача');return {title,done:bool(t.done)}});
   if(new Set(y.subtasks.map(t=>t.title)).size!==y.subtasks.length||y.repeat!=='none'&&y.subtasks.length)throw Error('Некорректный набор подзадач');
  }
  const size=[...JSON.stringify(y)].reduce((n,c)=>n+(c.codePointAt(0)<=127?1:c.codePointAt(0)<=2047?2:c.codePointAt(0)<=65535?3:4),0);
  if(size>22500)throw Error('Слишком большая запись');
  validated.push(y);
 }
 const known=new Map(Object.entries(existing));for(const row of remote){if(!obj(row)||!uuid(row.id)||!obj(row.data))throw Error('Некорректный ответ облака');if(!known.has(row.id))known.set(row.id,row.data);else if(row.data.deleted)known.set(row.id,{...known.get(row.id),deleted:true})}
 const items=[],skipped={existing:0,deleted:0,orphan:0};
 for(const y of validated){if(known.has(y.id)||own(existing,y.id)){skipped.existing++;continue}if(y.deleted){skipped.deleted++;continue}items.push(y)}
 const parents=new Map(known);for(const y of items)if(y.type==='list')parents.set(y.id,y);
 return {items:items.filter(y=>{if(y.type!=='entry')return true;const p=parents.get(y.parent);if(p?.type==='list'&&!p.deleted)return true;skipped.orphan++;return false}),skipped};
}
if(typeof module!=='undefined'&&module.exports)module.exports={planRecovery};
