'use strict';

const {isDeepStrictEqual: equal} = require('node:util');

function mergeRecord(base, local, remote) {
  if (equal(local, remote) || equal(base, remote)) return {value: local};
  if (equal(base, local)) return {value: remote};
  if (local === null || remote === null) {
    return {value: null, conflict: {base, local, remote}};
  }
  const fields = new Set([
    ...Object.keys(base ?? {}), ...Object.keys(local), ...Object.keys(remote),
  ]);
  const value = {};
  const conflicts = [];
  for (const field of fields) {
    const before = base?.[field];
    const incoming = local[field];
    const current = remote[field];
    let chosen = current;
    if (field === 'updated_at') {
      chosen = [incoming, current].filter(value => typeof value === 'string').sort().at(-1);
    } else if (field === 'deleted_at' && incoming != null && current != null) {
      chosen = [incoming, current].sort().at(-1);
    } else if (equal(before, current)) {
      chosen = incoming;
    } else if (!equal(before, incoming) && !equal(incoming, current)) {
      conflicts.push(field);
    }
    if (chosen !== undefined) Object.defineProperty(value, field, {
      value: chosen, enumerable: true, configurable: true, writable: true,
    });
  }
  const deleting = base?.deleted_at == null &&
    (local.deleted_at != null || remote.deleted_at != null);
  const editedWhileDeleting = deleting &&
    [...fields].some((field) => !['updated_at', 'deleted_at'].includes(field) &&
      !equal(base?.[field], (local.deleted_at != null ? remote : local)[field]));
  return conflicts.length || editedWhileDeleting
    ? {value, conflict: {base, local, remote}}
    : {value};
}

function mergeOrder(base, local, remote) {
  if (!base || !local || !remote || equal(base, local) || equal(base, remote)) {
    return mergeRecord(base, local, remote);
  }
  const parse = (value) => JSON.parse(value.items);
  const before = parse(base);
  const incoming = parse(local);
  const current = parse(remote);
  const common = new Set(before.filter(id => incoming.includes(id) && current.includes(id)));
  const core = before.filter(id => common.has(id));
  const localCore = incoming.filter(id => common.has(id));
  const remoteCore = current.filter(id => common.has(id));
  const localMoved = !equal(localCore, core);
  const remoteMoved = !equal(remoteCore, core);
  const localFirst = localMoved && !remoteMoved;
  const order = [...new Set(localFirst ? [...incoming, ...current] : [...current, ...incoming])]
    .filter(id => !before.includes(id) || common.has(id));
  const value = {...remote, items: JSON.stringify(order)};
  return localMoved && remoteMoved && !equal(localCore, remoteCore)
    ? {value, conflict: {base, local, remote}}
    : {value};
}

module.exports = {mergeRecord, mergeOrder};
