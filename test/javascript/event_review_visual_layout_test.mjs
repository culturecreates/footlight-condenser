import test from 'node:test';
import assert from 'node:assert/strict';
import {reviewPaneShare,reviewContentBudget} from '../../app/javascript/event_review_visual_layout.js';

test('resized preferences are bounded for both panes and invalid preferences fall back safely',()=>{
  assert.equal(reviewPaneShare(NaN,1920),42);
  assert.equal(reviewPaneShare(Infinity,3840),35);
  assert.equal(reviewPaneShare(-100,1920),600/1920*100);
  assert.equal(reviewPaneShare(100,1920),65);
  assert.ok(1101*(1-reviewPaneShare(99,1101)/100)>=480);
});
test('larger vertical space exposes more content without shrinking the minimum readable presentation',()=>{
  assert.deepEqual(reviewContentBudget(780),{lines:2,photo:65,tall:false});
  const large=reviewContentBudget(1880);
  assert.equal(large.lines,14);assert.equal(large.photo,300);assert.equal(large.tall,true);
  assert.deepEqual(reviewContentBudget(10000),large);
});
