import test from 'node:test';
import assert from 'node:assert/strict';
import { selectedReviewCount, initializeEventReviews } from '../../app/javascript/event_reviews.js';

test('selection counts only explicitly enabled inspected values', () => {
  const root = { querySelectorAll: () => [{ checked: true, disabled: false }, { checked: true, disabled: true }, { checked: false, disabled: false }] };
  assert.equal(selectedReviewCount(root), 1);
});

test('unrelated pages never initialize a review workspace', () => {
  assert.doesNotThrow(() => initializeEventReviews({ querySelector: () => null }));
});
