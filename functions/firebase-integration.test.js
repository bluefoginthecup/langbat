'use strict';

const assert = require('node:assert/strict');
const {randomBytes, randomUUID} = require('node:crypto');
const {EventEmitter} = require('node:events');
const test = require('node:test');

const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
const project = process.env.GCLOUD_PROJECT || 'demo-langbat';

test('device cap, revocation, replay and wallet transactions', {
  skip: !authHost || !firestoreHost || !project.startsWith('demo-'),
}, async () => {
  process.env.GCLOUD_PROJECT = project;
  const {langbatSync} = require('./index');
  const {getFirestore} = require('firebase-admin/firestore');
  const authResponse = await fetch(
    `http://${authHost}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake`,
    {method: 'POST', headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({email: `${randomUUID()}@example.test`,
        password: randomUUID(), returnSecureToken: true})},
  );
  assert.equal(authResponse.status, 200);
  const {idToken, localId} = await authResponse.json();
  const identity = () => ({deviceId: randomUUID(), secret: randomBytes(32).toString('hex')});
  async function request(device, action, body = {}) {
    const req = {method: 'POST', get: name => name === 'authorization' ? `Bearer ${idToken}` : null,
      body: {...device, action, ...body}};
    const result = {status: 200, body: null};
    await langbatSync(req, Object.assign(new EventEmitter(), {
      set() {},
      status(value) { result.status = value; return this; },
      json(value) { result.body = value; return this; },
    }));
    return result;
  }
  const devices = Array.from({length: 4}, identity);
  const attempts = await Promise.all(devices.map((device, index) =>
    request(device, 'register', {name: `Device ${index}`})));
  assert.deepEqual(attempts.map(item => item.status).sort(), [200, 200, 200, 409]);
  const active = devices.filter((_, index) => attempts[index].status === 200);
  const denied = devices[attempts.findIndex(item => item.status === 409)];
  const [phone, tablet, revoked] = active;
  assert.equal((await request(phone, 'revoke', {target: revoked.deviceId})).status, 200);
  assert.equal((await request(revoked, 'pull', {cursor: 0})).status, 403);
  assert.equal((await request(denied, 'register', {name: 'Replacement'})).status, 200);
  assert.equal((await request(phone, 'devices')).body.devices.length, 3);

  const value = {id: randomUUID(), amount: 50, type: '플래시카드 학습', description: '학습'};
  const changes = [{table: 'point_logs', key: value.id, id: randomUUID(), base: null, value}];
  const accepted = await request(phone, 'push', {changes});
  assert.equal(accepted.status, 200);
  assert.deepEqual(await request(phone, 'push', {changes}), accepted);
  const award = {id: value.id, amount: 50};
  const awards = await Promise.all([request(phone, 'award', {award}), request(tablet, 'award', {award})]);
  assert.deepEqual(awards.map(item => item.status), [200, 200]);
  const buys = await Promise.all([phone, tablet].map(device => request(device, 'gardenAction', {
    command: {id: randomUUID(), kind: 'buy', type: 'rose'},
  })));
  assert.deepEqual(buys.map(item => item.status).sort(), [200, 409]);
  const wallet = await getFirestore().collection('users').doc(localId).get();
  assert.equal(wallet.get('points'), 0);
  assert.equal((await request(tablet, 'pull', {cursor: 0})).body.events.length, 1);
});
