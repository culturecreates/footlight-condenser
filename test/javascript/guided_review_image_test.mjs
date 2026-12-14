import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../../browser/guided_review/highlight.js',import.meta.url),'utf8');
const start=source.indexOf(' function srcsetUrls('),end=source.indexOf("\n if(spec.label==='Image'){",start);
assert.ok(start>=0&&end>start);
const {srcsetUrls,imageMatch,chooseImage}=vm.runInNewContext(source.slice(start,end)+'\n({srcsetUrls,imageMatch,chooseImage})');
const path='/app/uploads/2026/06/RealBeland_Commecheznous_Visuel_1080x1080_Siteweb-1.jpg';
const saved='https://cultur3r.stereodev.ca'+path,original='https://www.culture3r.com'+path,variant=original.replace('.jpg','-1024x1024.jpg');
const parse=value=>{try{const u=new URL(value);return ['http:','https:'].includes(u.protocol)?u:null;}catch{return null;}};
test('Culture 3R original in srcset corroborates the displayed resized poster across hosts',()=>{
 const urls=srcsetUrls(variant+' 1024w, '+original+' 1080w');
 assert.equal(urls.join('|'),[variant,original].join('|'));
 assert.equal(imageMatch(saved,[variant,...urls],parse),1);
 assert.equal(imageMatch(original,[variant,...urls],parse),2);
 assert.equal(chooseImage([{rank:1,area:74**2,id:'thumbnail'},{rank:1,area:595**2,id:'poster'}]).id,'poster');
});
test('unrelated files, uncorroborated resize suffixes and changed queries do not match',()=>{
 assert.equal(imageMatch(saved,[variant],parse),0);
 assert.equal(imageMatch(saved,[original.replace('/2026/06/','/2025/06/')],parse),0);
 assert.equal(imageMatch(saved,[original+'?v=2'],parse),0);
 assert.equal(imageMatch(saved,['javascript:alert(1)'],parse),0);
 assert.equal(chooseImage([{rank:0,area:10000}]),null);
});
