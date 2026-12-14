export function createReviewProgress(count) {
  const marks=new Map();
  const valid=i=>Number.isInteger(i)&&i>=0&&i<count;
  return {
    mark(i,kind){if(!valid(i)||!['timed','manual','trusted','absence','flagged'].includes(kind))throw Error('Invalid review mark');marks.set(i,kind);},
    clear(i){marks.delete(i);},
    // A transport failure cannot revoke an explicit operator flag.
    invalidateEvidence(i){if(marks.get(i)!=='flagged')marks.delete(i);},
    get(i){return marks.get(i);},
    next(i){for(let n=1;n<=count;n++){const j=(i+n)%count;if(!marks.has(j))return j;}return null;},
    outcome(){return count>0&&marks.size===count?(Array.from(marks.values()).includes('flagged')?'flagged':'reviewed'):null;},
    get size(){return marks.size;}
  };
}

export function manualReviewChoice(step,diagnostic){
 if(!step||!diagnostic)return null;
 // Missing guidance is not a proof of absence. Permit an explicit human
 // decision only on the requested, available publisher page.
 if(diagnostic.stop&&!diagnostic.stop.startsWith('No useful visible guidance')&&!diagnostic.stop.startsWith('No saved value'))return null;
 if(step.missing_value||!step.values.length)return {kind:'absence',label:'Confirm absence →'};
 if(step.manual)return {kind:'trusted',label:'Trust manual value →'};
 return {kind:'manual',label:'Checked manually →'};
}
