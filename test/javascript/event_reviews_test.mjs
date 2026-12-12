import test from 'node:test';
import assert from 'node:assert/strict';
import { selectedReviewCount, initializeEventReviews, nextReviewLink } from '../../app/javascript/event_reviews.js';

test('next comparison stays inside the rendered population and never wraps or invents a target', () => {
  const links = [{ id: 1 }, { id: 2 }];
  assert.equal(nextReviewLink(links, links[0]), links[1]);
  assert.equal(nextReviewLink(links, links[1]), null);
  assert.equal(nextReviewLink(links, {}), null);
});

test('selection counts only explicitly enabled inspected values', () => {
  const root = { querySelectorAll: () => [{ checked: true, disabled: false }, { checked: true, disabled: true }, { checked: false, disabled: false }] };
  assert.equal(selectedReviewCount(root), 1);
});

test('unrelated pages never initialize a review workspace', () => {
  assert.doesNotThrow(() => initializeEventReviews({ querySelector: () => null }));
});
