import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../../browser/guided_review/highlight.js',import.meta.url),'utf8');
const start=source.indexOf(' function findTextGuidance(');
const end=source.indexOf("\n if(['Title','Description','Location']",start);
assert.ok(start>=0&&end>start);
const find=vm.runInNewContext('('+source.slice(start,end).trim()+')');
const norm=v=>(v||'').normalize('NFKC').replace(/[’‘]/g,"'").replace(/\s+/g,' ').trim().toLowerCase();
const eq=(a,b)=>norm(a)===norm(b)||norm(a).replace(/\s/g,'')===norm(b).replace(/\s/g,'');
const match=(label,values,headings,pool=headings)=>find(label,values,headings,pool,norm,eq,x=>x,x=>x);
test('exact headings precede literal containment; complete publisher heading is retained',()=>{
 assert.equal(match('Title',['Bon jus'],['• Bon jus','Bon jus']).elements[0],'Bon jus');
 for(const title of ['• Bon jus','Arnaud Soly — Bon jus','« Bon jus »','Spectacle : Bon jus','Bon jus de pomme']){
  const r=match('Title',['Bon jus'],[title],['Bon jus']);assert.equal(r.partial,true);assert.equal(r.elements[0],title);
 }
});
test('contains is literal and normalized, not a regular expression',()=>{
 assert.equal(match('Title',['A+B (live)'],['Concert : A+B (live)']).partial,true);
 assert.equal(match('Title',['A+B (live)'],['AAAB live']).elements.length,0);
 assert.equal(match('Title',['L’été  arrive'],["L'été arrive"]).partial,false);
});
test('bounded matching rejects empty, very short and oversized unrelated text',()=>{
 assert.equal(match('Title',[''],['Other']).elements.length,0);
 assert.equal(match('Title',['Art'],['Cartography']).elements.length,0);
 assert.equal(match('Title',['Art'],['Art']).elements.length,1);
 assert.equal(match('Title',['Bon jus'],[],['x'.repeat(200)+' Bon jus']).elements.length,0);
});
test('the same fallback serves Location and Description',()=>{
 assert.equal(match('Location',['Salle André-Mathieu'],[],['Lieu : Salle André-Mathieu']).partial,true);
 assert.equal(match('Description',['a'.repeat(90)],[],['Intro '+'a'.repeat(90)+' fin']).partial,true);
});
