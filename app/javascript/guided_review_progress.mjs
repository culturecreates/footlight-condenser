export function createReviewProgress(count) {
  const marks=new Map();
  const valid=i=>Number.isInteger(i)&&i>=0&&i<count;
  return {
    mark(i,kind){if(!valid(i)||!['timed','manual','flagged'].includes(kind))throw Error('Invalid review mark');marks.set(i,kind);},
    clear(i){marks.delete(i);},
    // A transport failure cannot revoke an explicit operator flag.
    invalidateEvidence(i){if(marks.get(i)!=='flagged')marks.delete(i);},
    get(i){return marks.get(i);},
    next(i){for(let n=1;n<=count;n++){const j=(i+n)%count;if(!marks.has(j))return j;}return null;},
    outcome(){return count>0&&marks.size===count?(Array.from(marks.values()).includes('flagged')?'flagged':'reviewed'):null;},
    get size(){return marks.size;}
  };
}
