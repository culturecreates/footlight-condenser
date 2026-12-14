import {displayDate} from './guided_review_layout.mjs';
export function stepText(step,event){
 const p=step.presentation||{};
 if(p.summary)return [p.summary,...(p.schedules||[]).map(s=>`${s.range} · ${s.times} · ${s.performances} performances`)].join('\n');
 if(p.entities?.length)return p.entities.map(e=>e.name+(e.suspicious?' · possible name / biography mixture':'')).join('\n');
 const value=step.values.map(v=>step.label==='Dates'?displayDate(v,step.language||event.language):v).join('\n\n');
 return (p.field_label?p.field_label+': ':'')+(value||(step.required?'No saved required value':'Expected alternative / optional absence'));
}
export function inputSpec(step,input,url,language){
 return {label:step.label,values:step.values,manual:step.manual,required:step.required,missing_value:step.missing_value,url,language,selectors:input?[]:step.selectors,notes:[...(step.notes||[]),...(input?['Recorded additional document: selector stage is unverified; value correspondence is supplementary.']:[])]};
}
