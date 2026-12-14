import test from 'node:test';
import assert from 'node:assert/strict';
import {createReviewProgress,manualReviewChoice} from '../../app/javascript/guided_review_progress.mjs';
test('only complete sequences are confirmable; skipped Properties remain pending',()=>{
 const p=createReviewProgress(5);assert.equal(p.outcome(),null);
 for(const i of [0,1,3,4])p.mark(i,'timed');
 assert.equal(p.next(4),2);assert.equal(p.outcome(),null);
 p.mark(2,'timed');assert.equal(p.next(2),null);assert.equal(p.outcome(),'reviewed');
});
test('manual completion is explicit; flags remain distinct; reinspection invalidates confirmation',()=>{
 const p=createReviewProgress(2);p.mark(0,'timed');assert.equal(p.outcome(),null);
 p.mark(1,'flagged');assert.equal(p.outcome(),'flagged');
 p.clear(1);assert.equal(p.outcome(),null);p.mark(1,'manual');assert.equal(p.outcome(),'reviewed');
 assert.equal(createReviewProgress(0).outcome(),null);
});

test('publisher monitoring cannot erase an explicit flag',()=>{
 const p=createReviewProgress(2);p.mark(0,'timed');p.mark(1,'flagged');
 p.invalidateEvidence(1);assert.equal(p.outcome(),'flagged');assert.equal(p.get(1),'flagged');
 p.invalidateEvidence(0);assert.equal(p.outcome(),null);assert.equal(p.get(1),'flagged');
});

test('manual provenance and expected absence require explicit decisions, never bypass unavailable pages',()=>{
 const absent={values:[],missing_value:true},protectedValue={values:['2025-09-01'],manual:true},extracted={values:['2025-09-01']};
 const noMatch={stop:'No useful visible guidance — inspect manually'};
 assert.equal(manualReviewChoice(protectedValue,noMatch).kind,'trusted');
 assert.equal(manualReviewChoice(absent,noMatch).kind,'absence');
 assert.equal(manualReviewChoice(extracted,noMatch).kind,'manual');
 assert.equal(manualReviewChoice(protectedValue,{stop:'Publisher content appears unavailable'}),null);
 assert.equal(manualReviewChoice(absent,{stop:'Publisher evidence may be covered by a dialog'}),null);
 assert.equal(manualReviewChoice(protectedValue,null),null);
 const p=createReviewProgress(2);p.mark(0,'trusted');p.mark(1,'absence');assert.equal(p.outcome(),'reviewed');
 p.mark(0,'flagged');assert.equal(p.outcome(),'flagged');
});
