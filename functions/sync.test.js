'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');
const {applyGarden} = require('./garden');
const {mergeRecord, mergeOrder} = require('./merge');

test('different card fields merge even when update timestamps differ', () => {
  const base = {front_text: 'old', back_text: 'old', updated_at: '2026-01-01'};
  const local = {...base, front_text: 'phone', updated_at: '2026-01-02'};
  const remote = {...base, back_text: 'tablet', updated_at: '2026-01-03'};
  assert.deepEqual(mergeRecord(base, local, remote), {
    value: {front_text: 'phone', back_text: 'tablet', updated_at: '2026-01-03'},
  });
});

test('different edits to the same reading setting preserve both versions', () => {
  const base = {key: 'repeatCount', payload: '1'};
  const local = {...base, payload: '2'};
  const remote = {...base, payload: '3'};
  assert.deepEqual(mergeRecord(base, local, remote), {
    value: remote, conflict: {base, local, remote},
  });
});

test('a deleted card stays deleted and a concurrent edit can be recovered', () => {
  const base = {front_text: 'a', deleted_at: null};
  const local = {...base, front_text: 'b'};
  const remote = {...base, deleted_at: '2026-01-01'};
  const merged = mergeRecord(base, local, remote);
  assert.equal(merged.value.deleted_at, remote.deleted_at);
  assert.equal(merged.conflict.local.front_text, 'b');
});

test('different cards added to a set merge without a reorder conflict', () => {
  const order = (...ids) => ({id: 'set', items: JSON.stringify(ids)});
  assert.deepEqual(mergeOrder(order('a'), order('a', 'b'), order('a', 'c')), {
    value: order('a', 'c', 'b'),
  });
});

test('two distinct reorders retain both choices', () => {
  const order = (...ids) => ({id: 'set', items: JSON.stringify(ids)});
  const base = order('a', 'b', 'c');
  const local = order('b', 'a', 'c');
  const remote = order('c', 'a', 'b');
  assert.deepEqual(mergeOrder(base, local, remote), {
    value: remote, conflict: {base, local, remote},
  });
});

test('the same seed cannot be planted in two places', () => {
  const fail = (code) => { throw Error(code); };
  const first = applyGarden(null, 0, {
    kind: 'place', zoneId: 'first_yard', slotId: 'bed_left', type: 'rose',
  }, fail);
  assert.throws(() => applyGarden(first.garden, first.points, {
    kind: 'place', zoneId: 'first_yard', slotId: 'bed_right', type: 'rose',
  }, fail), /garden-insufficient-stock/);
});

test('the same balance cannot buy two items when only one is affordable', () => {
  const fail = (code) => { throw Error(code); };
  const command = {kind: 'buy', type: 'rose'};
  const first = applyGarden(null, 50, command, fail);
  assert.equal(first.points, 0);
  assert.throws(() => applyGarden(first.garden, first.points, command, fail),
    /insufficient-points/);
});
