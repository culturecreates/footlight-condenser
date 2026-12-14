export function reviewSeconds(seconds,base,pace){return seconds*pace/base;}
export function alignmentOffset(publisherTop,valueTop,limit){const offset=publisherTop-valueTop;return Math.max(0,Math.min(Math.max(0,limit),Number.isFinite(offset)?offset:0));}
export function changePace(pace,direction){return Math.max(1,Math.min(6,pace+direction*0.5));}
