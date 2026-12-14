import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../../app/javascript/guided_review.js',import.meta.url),'utf8');
const start=source.indexOf("window.addEventListener('keydown'");
const end=source.indexOf('\nconst poll=',start);
assert.ok(start>=0&&end>start);
function press(result,{repeat=false,busy=false,finished=false,tagName='BODY',ctrlKey=false}={}){
 let handler,confirmed=0,prevented=0;
 vm.runInNewContext(source.slice(start,end),{
  window:{addEventListener:(name,fn)=>handler=fn},events:[{}],busy,finished,
  outcome:()=>result,confirm:()=>confirmed++
 });
 handler({key:'Enter',code:'Enter',repeat,ctrlKey,target:{tagName},preventDefault:()=>prevented++});
 return {confirmed,prevented};
}
test('Enter confirms either highlighted completion action',()=>{
 for(const result of ['reviewed','flagged'])assert.deepEqual(press(result),{confirmed:1,prevented:1});
});
test('Enter does not confirm unfinished, repeated or busy sequences or editable controls',()=>{
 assert.equal(press(null).confirmed,0);
 assert.equal(press('flagged',{repeat:true}).confirmed,0);
 assert.equal(press('reviewed',{busy:true}).confirmed,0);
 assert.equal(press('flagged',{finished:true}).confirmed,0);
 assert.equal(press('flagged',{tagName:'INPUT'}).confirmed,0);
 assert.equal(press('reviewed',{ctrlKey:true}).confirmed,0);
});
