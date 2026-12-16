'use strict';
const {planRecovery}=require('../recovery.js');
function recoveryTests(){
 const a='00000000-0000-4000-8000-000000000001',b='00000000-0000-4000-8000-000000000002',c='00000000-0000-4000-8000-000000000003',d='00000000-0000-4000-8000-000000000004';
 const t={id:a,type:'task',title:'Task',date:'2026-12-16',reminderTime:'10:00',done:true,rev:42},l={id:b,type:'list',title:'List'},e={id:c,type:'entry',title:'Entry',parent:b},del={id:d,type:'task',title:'Deleted',deleted:true};
 let n=0;function check(ok,label){if(!ok)throw Error('FAIL '+label);n++}function fails(fn,label){let failed=false;try{fn()}catch{failed=true}check(failed,label)}
 const raw={items:{[a]:t,[b]:l,[c]:e,[d]:del},queue:{bad:true},backup:{bad:true}};
 let p=planRecovery(raw,{});check(p.items.length===3,'adds only active');check(p.skipped.deleted===1,'skips tombstones');check(p.items[0].reminderTime===''&&p.items[0].reminderOffsets.length===0,'no push');check(!('rev'in p.items[0])&&!('queue'in p.items[0]),'no metadata');check(p.items[0].done,'preserve completion');
 p=planRecovery(raw,{[a]:{...t,title:'new'},[b]:{...l,deleted:true}});check(p.items.length===0&&p.skipped.existing===2&&p.skipped.orphan===1,'no overwrite or resurrect');
 p=planRecovery(raw,{},[{id:a,data:t},{id:b,data:{...l,deleted:true}}]);check(p.items.length===0&&p.skipped.orphan===1,'remote existing and trash');
 p=planRecovery(raw,Object.fromEntries(planRecovery(raw,{}).items.map(x=>[x.id,x])));check(p.items.length===0,'idempotent reimport');
 p=planRecovery({items:{[c]:e}},{});check(p.skipped.orphan===1,'orphan');
 p=planRecovery({items:{[c]:e}},{[b]:l});check(p.items.length===1,'existing parent');
 fails(()=>planRecovery({items:[]},{}),'bad envelope');fails(()=>planRecovery({items:{[a]:{...t,date:'2026-02-30'}}},{}),'invalid date');fails(()=>planRecovery({items:{[a]:{...t,done:'true'}}},{}),'invalid flag');fails(()=>planRecovery({items:{[a]:{...t,id:b}}},{}),'mismatched id');fails(()=>planRecovery({items:{'__proto__':t,evil:t}},{}),'invalid key');fails(()=>planRecovery({items:{[a]:{...t,repeat:'weekly',subtasks:[{title:'A'}]}}},{}),'recurring subtasks');fails(()=>planRecovery({items:{[c]:{...e,parent:'bad'}}},{}),'invalid parent');fails(()=>planRecovery({items:{[a]:{...t,title:' '}}},{}),'blank title');fails(()=>planRecovery({items:{[a]:{...t,notes:'x'.repeat(3001)}}},{}),'long note');check(raw.items[a].reminderTime==='10:00','input unchanged');return n;
}
console.log('Recovery checks passed: '+recoveryTests());
