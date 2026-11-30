'use strict';

const prices = {rose: 50, tree: 100, bench: 80};
const growthCosts = [10, 20, 30];
const slots = {
  bed_left: ['rose'], bed_right: ['rose'],
  lawn_back: ['bench'], lawn_front: ['bench'], lawn_corner: ['rose', 'tree'],
};
const typeOf = (type) => type === 'flower_pot' ? 'rose' : type;
const idOf = (item) => item.zoneId == null
  ? `grid/${item.row}/${item.col}` : `${item.zoneId}/${item.slotId}`;

function applyGarden(garden, points, command, fail) {
  const state = {
    inventory: structuredClone(garden?.inventory ?? (garden == null ? {rose: 1, bench: 1} : {})),
    storedGrowth: structuredClone(garden?.storedGrowth ?? {}),
    garden: structuredClone(garden?.garden ?? []),
  };
  if (state.inventory.flower_pot != null) {
    state.inventory.rose = (state.inventory.rose ?? 0) + state.inventory.flower_pot;
    delete state.inventory.flower_pot;
  }
  const add = (type) => state.inventory[type] = (state.inventory[type] ?? 0) + 1;
  const spend = (amount) => {
    if (points < amount) fail('insufficient-points');
    points -= amount;
  };
  const at = (id) => {
    const index = state.garden.findIndex(item => idOf(item) === id);
    if (index === -1) fail('garden-item-missing');
    return index;
  };
  const {kind, type, itemId, slotId} = command;
  if (kind === 'buy') {
    if (!Object.hasOwn(prices, type)) fail('garden-invalid-item');
    spend(prices[type]);
    add(type);
  } else if (kind === 'place') {
    if (command.zoneId !== 'first_yard' || !Object.hasOwn(slots, slotId) ||
        !slots[slotId].includes(type) ||
        state.garden.some(item => idOf(item) === `first_yard/${slotId}`)) {
      fail('garden-slot-unavailable');
    }
    let growth;
    if (itemId == null) {
      if ((state.inventory[type] ?? 0) <= 0) fail('garden-insufficient-stock');
      state.inventory[type]--;
      growth = state.storedGrowth[type]?.pop() ?? 0;
    } else {
      const index = at(itemId);
      if (typeOf(state.garden[index].type) !== type) fail('garden-item-missing');
      growth = state.garden.splice(index, 1)[0].growth ?? 0;
    }
    state.garden.push({zoneId: 'first_yard', slotId, type, growth});
  } else if (kind === 'store' || kind === 'grow') {
    const index = at(itemId);
    const item = state.garden[index];
    const growth = item.growth ?? 0;
    if (command.expectedType !== typeOf(item.type) ||
        command.expectedGrowth !== growth) fail('garden-item-changed');
    if (kind === 'store') {
      state.garden.splice(index, 1);
      const type = typeOf(item.type);
      add(type);
      if (growth > 0) (state.storedGrowth[type] ??= []).push(growth);
    } else {
      if (!Number.isInteger(growth) || growth < 0 || growth >= growthCosts.length) {
        fail('garden-max-growth');
      }
      spend(growthCosts[growth]);
      item.growth = growth + 1;
    }
  } else {
    fail('garden-unknown-command');
  }
  return {garden: state, points};
}

module.exports = {applyGarden};
