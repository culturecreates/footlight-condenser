import test from 'node:test';import assert from 'node:assert/strict';
import {stepText,inputSpec} from '../../app/javascript/guided_review_presentation.mjs';
test('schedule presentation preserves grouped counts while exact values stay unchanged',()=>{
 const values=['2027-05-01T20:00:00-04:00'];const step={label:'Dates',values,presentation:{summary:'2 performances',schedules:[{range:'May1',times:'20:00 ×2',performances:2}]}};
 assert.match(stepText(step,{}),/2 performances\nMay1 · 20:00 ×2/);assert.deepEqual(step.values,values);
});
test('entity names are separate from biographies and offer qualifiers remain human-readable',()=>{
 assert.equal(stepText({values:['Name and bio'],presentation:{entities:[{name:'Verified Hall'}]}},{}),'Verified Hall');
 assert.equal(stepText({values:['Taxes included'],presentation:{field_label:'Price qualifier'}},{}),'Price qualifier: Taxes included');
});
test('additional documents cannot inherit selectors from an unestablished execution stage',()=>{
 const step={selectors:[{kind:'xpath',expression:'//p'}],notes:[],values:['Retained']};
 assert.equal(inputSpec(step,null,'https://event.example','fr').selectors,step.selectors);
 const spec=inputSpec(step,{url:'https://tickets.example'},'https://tickets.example','fr');
 assert.deepEqual(spec.selectors,[]);assert.match(spec.notes.join(),/supplementary/);assert.equal(step.selectors.length,1);
});

test('publisher guidance receives only presentation inputs, never diagnostic provenance or review records',()=>{
 const spec=inputSpec({label:'Title',values:['Title'],selectors:[],notes:[],evidence:{private:'record'},additional_inputs:[{provenance:'private'}]},null,'https://event.example','fr');
 assert.equal(spec.evidence,undefined);assert.equal(spec.additional_inputs,undefined);assert.deepEqual(spec.values,['Title']);
});
