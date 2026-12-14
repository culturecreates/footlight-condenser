export function reviewSeconds(seconds,base,pace){return seconds*pace/base;}
export function alignmentOffset(publisherTop,valueTop,limit){const offset=publisherTop-valueTop;return Math.max(0,Math.min(Math.max(0,limit),Number.isFinite(offset)?offset:0));}
export function changePace(pace,direction){return Math.max(.5,Math.min(6,pace+direction*0.5));}
export function retainedSteps(steps,progress,active){const complete=!!progress.outcome();return steps.flatMap((step,index)=>{const mark=progress.get(index);return mark&&(complete||index!==active)?[{step,index,mark}]:[];});}
export function displayDate(value,language){
 const m=/^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2})(?::(\d{2})(\.\d+)?)?(Z|[+-]\d{2}:\d{2})?)?$/.exec(value);
 if(!m)return value;
 const [,y,mo,d,h,mi,s,f,zone]=m;
 const dt=new Date(0);dt.setUTCFullYear(Number(y),Number(mo)-1,Number(d));dt.setUTCHours(0,0,0,0);
 if(dt.getUTCFullYear()!==Number(y)||dt.getUTCMonth()!==Number(mo)-1||dt.getUTCDate()!==Number(d)||Number(h)>23||Number(mi)>59||Number(s)>59)return value;
 const french=/^fr(?:[-_]|$)/i.test(language||'');
 const day=new Intl.DateTimeFormat(french?'fr-CA':'en-GB',{weekday:'short',day:'numeric',month:'long',year:'numeric',timeZone:'UTC'}).format(dt);
 if(h===undefined)return day;
 const seconds=s&&(s!=='00'||f)?':'+s+(f||''):'';
 return day+' · '+h+(french?' h ':':')+mi+seconds+(zone?' · UTC'+(zone==='Z'?'+00:00':zone):'');
}
