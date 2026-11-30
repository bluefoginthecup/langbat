'use strict';

const {createHash, timingSafeEqual} = require('node:crypto');
const {getAuth} = require('firebase-admin/auth');
const {initializeApp} = require('firebase-admin/app');
const {getFirestore, FieldValue} = require('firebase-admin/firestore');
const {getStorage} = require('firebase-admin/storage');
const {onRequest} = require('firebase-functions/v2/https');
const {mergeRecord, mergeOrder} = require('./merge');
const {applyGarden} = require('./garden');

initializeApp();
const db = getFirestore();
const keyPattern = /^[a-f0-9-]{36}$/;
const tables = new Set([
  'terms', 'flashcard_sets', 'flashcard_set_items', 'set_order', 'study_sessions',
  'study_events', 'flashcard_study_events', 'flashcard_study_history', 'app_settings', 'preferences',
  'point_logs', 'media_files', 'assets',
]);
const hash = (value) => createHash('sha256').update(value).digest('hex');
const time = (value) => value?.toDate().toISOString() ?? null;

class ApiError extends Error {
  constructor(status, code) {
    super(code);
    this.status = status;
  }
}

function checkDevice(doc, token) {
  const device = doc.data();
  if (!device || device.revokedAt || typeof token !== 'string' ||
      !timingSafeEqual(Buffer.from(device.secretHash), Buffer.from(hash(token)))) {
    throw new ApiError(403, 'device-disconnected');
  }
}

function deviceName(name) {
  if (typeof name !== 'string' || !name.trim() || name.trim().length > 60) {
    throw new ApiError(400, 'invalid-name');
  }
  return name.trim();
}

function freshLogin(auth) {
  if (!Number.isFinite(auth.auth_time) || Date.now() / 1000 - auth.auth_time > 600) {
    throw new ApiError(401, 'reauthenticate');
  }
}

function publicDevices(list) {
  return list.docs.filter(doc => !doc.get('revokedAt')).map(doc => ({
    id: doc.id, name: doc.get('name'), platform: doc.get('platform'),
    registeredAt: time(doc.get('registeredAt')),
    lastSyncAt: time(doc.get('lastSyncAt')),
  }));
}

exports.langbatSync = onRequest({region: 'asia-northeast3', cors: false}, async (req, res) => {
  res.set('Cache-Control', 'no-store');
  try {
    if (req.method !== 'POST') throw new ApiError(405, 'method');
    const idToken = req.get('authorization')?.match(/^Bearer (.+)$/)?.[1];
    if (!idToken) throw new ApiError(401, 'sign-in');
    const auth = await getAuth().verifyIdToken(idToken, true).catch(() => {
      throw new ApiError(401, 'sign-in');
    });
    const {action, deviceId, secret, name, platform, target, cursor, changes} = req.body ?? {};
    if (!keyPattern.test(deviceId ?? '')) throw new ApiError(400, 'invalid-device');
    const root = db.collection('langbatSyncAccounts').doc(auth.uid);
    const devices = root.collection('devices');
    const device = devices.doc(deviceId);

    if (action === 'register') {
      freshLogin(auth);
      if (typeof secret !== 'string' || !/^[a-f0-9]{64}$/.test(secret)) {
        throw new ApiError(400, 'invalid-device-secret');
      }
      await db.runTransaction(async (tx) => {
        const [previous] = await tx.getAll(device, root);
        if (previous.exists) {
          checkDevice(previous, secret);
          return;
        }
        const active = await tx.get(devices.where('revokedAt', '==', null).limit(3));
        if (active.size >= 3) throw new ApiError(409, 'device-limit');
        tx.set(root, {devicesChangedAt: FieldValue.serverTimestamp()}, {merge: true});
        tx.create(device, {
          name: deviceName(name),
          platform: String(platform ?? '').slice(0, 30),
          secretHash: hash(secret),
          registeredAt: FieldValue.serverTimestamp(),
          revokedAt: null,
        });
      });
      return res.json({ok: true});
    }

    if (action === 'rename' || action === 'revoke' || action === 'recoverRevoke') {
      if (!keyPattern.test(target ?? '')) throw new ApiError(400, 'invalid-device');
      if (action === 'recoverRevoke') freshLogin(auth);
      await db.runTransaction(async (tx) => {
        const targetRef = devices.doc(target);
        const [caller, selected] = await tx.getAll(device, targetRef);
        if (action !== 'recoverRevoke') checkDevice(caller, secret);
        if (!selected.exists || selected.get('revokedAt')) {
          throw new ApiError(404, 'device-not-found');
        }
        tx.update(targetRef, action === 'rename'
          ? {name: deviceName(name)}
          : {revokedAt: FieldValue.serverTimestamp()});
        if (action !== 'rename') {
          tx.set(root, {devicesChangedAt: FieldValue.serverTimestamp()}, {merge: true});
        }
      });
      return res.json({ok: true});
    }

    if (action === 'devices' || action === 'recoverDevices') {
      if (action === 'recoverDevices') freshLogin(auth);
      else checkDevice(await device.get(), secret);
      return res.json({devices: publicDevices(await devices.get())});
    }

    if (action === 'finish') {
      await db.runTransaction(async (tx) => {
        const current = await tx.get(device);
        checkDevice(current, secret);
        const last = current.get('lastSyncAt');
        if (!last || Date.now() - last.toMillis() > 60000) {
          tx.update(device, {lastSyncAt: FieldValue.serverTimestamp()});
        }
      });
      return res.json({ok: true});
    }

    if (action === 'pull') {
      if (!Number.isSafeInteger(cursor) || cursor < 0) throw new ApiError(400, 'invalid-cursor');
      const events = await db.runTransaction(async (tx) => {
        const current = await tx.get(device);
        checkDevice(current, secret);
        const page = await tx.get(root.collection('changes')
          .orderBy('revision').startAfter(cursor).limit(100));
        return page.docs.map(doc => doc.data());
      });
      return res.json({events});
    }

    if (action === 'assetUrl') {
      checkDevice(await device.get(), secret);
      const {digest, direction} = req.body;
      if (typeof digest !== 'string' || !/^[0-9a-f]{64}$/.test(digest) ||
          !['read', 'write'].includes(direction)) throw new ApiError(400, 'invalid-asset');
      const file = getStorage().bucket().file(`langbatSyncMedia/${auth.uid}/${digest}`);
      if (direction === 'write' && (await file.exists())[0]) return res.json({exists: true});
      const [url] = await file.getSignedUrl({
        version: 'v4',
        action: direction,
        expires: Date.now() + 300000,
        ...(direction === 'write' ? {contentType: 'application/octet-stream',
          extensionHeaders: {'x-goog-if-generation-match': '0'}} : {}),
      });
      return res.json({url});
    }

    if (action === 'award' || action === 'garden' || action === 'gardenAction') {
      const user = db.collection('users').doc(auth.uid);
      const garden = user.collection('gardens').doc('main');
      const award = req.body.award;
      const command = req.body.command;
      if (action === 'award' &&
          (!keyPattern.test(award?.id ?? '') || !Number.isSafeInteger(award.amount) ||
            award.amount < 1 || award.amount > 10000)) {
        throw new ApiError(400, 'invalid-award');
      }
      if (action === 'gardenAction' && !keyPattern.test(command?.id ?? '')) {
        throw new ApiError(400, 'invalid-command');
      }
      const result = await db.runTransaction(async (tx) => {
        const [caller, wallet, plot] = await tx.getAll(device, user, garden);
        checkDevice(caller, secret);
        const points = wallet.get('points') ?? 0;
        if (action === 'garden') return {garden: plot.data() ?? null, points};
        if (action === 'award') {
          const receipt = root.collection('pointAwards').doc(award.id);
          const log = user.collection('pointLogs').doc(award.id);
          const previous = await tx.get(receipt);
          if (previous.exists) return {ok: true};
          const learning = await tx.get(root.collection('records').doc(hash('point_logs:' + award.id)));
          const entry = learning.get('value');
          if (entry?.type !== '플래시카드 학습' || entry.amount !== award.amount) {
            throw new ApiError(409, 'award-log-missing');
          }
          tx.create(receipt, {amount: award.amount, createdAt: FieldValue.serverTimestamp()});
          tx.set(log, {amount: award.amount, type: entry.type,
            description: entry.description, timestamp: new Date().toISOString()});
          tx.set(user, {points: points + award.amount}, {merge: true});
          return {ok: true};
        }
        const receipt = root.collection('gardenCommands').doc(command.id);
        const previous = await tx.get(receipt);
        if (previous.exists) return {garden: plot.data() ?? null, points};
        const changed = applyGarden(plot.data(), points, command, (code) => {
          throw new ApiError(409, code);
        });
        tx.create(receipt, {createdAt: FieldValue.serverTimestamp()});
        tx.set(garden, changed.garden, {mergeFields: ['inventory', 'storedGrowth', 'garden']});
        if (changed.points !== points) tx.set(user, {points: changed.points}, {merge: true});
        return changed;
      });
      return res.json(result);
    }

    if (action === 'push') {
      if (!Array.isArray(changes) || !changes.length || changes.length > 25 ||
          Buffer.byteLength(JSON.stringify(changes)) > 1000000 ||
          changes.some(change => !change || !tables.has(change.table) ||
            !keyPattern.test(change.id ?? '') ||
            typeof change.key !== 'string' || change.key.length > 500 ||
            Buffer.byteLength(JSON.stringify(change)) > 150000 ||
            ![change.base, change.value].every(item =>
              item === null || (item && typeof item === 'object' && !Array.isArray(item) &&
                Object.values(item).every(field => field === null ||
                  ['number', 'string', 'boolean'].includes(typeof field))))) ||
          new Set(changes.map(change => change.table + ':' + change.key)).size !== changes.length ||
          new Set(changes.map(change => change.id)).size !== changes.length) {
        throw new ApiError(400, 'invalid-change');
      }
      const records = changes.map(change =>
        root.collection('records').doc(hash(change.table + ':' + change.key)));
      const receipts = changes.map(change => root.collection('receipts').doc(change.id));
      const events = await db.runTransaction(async (tx) => {
        const [caller, account, ...snapshots] =
          await tx.getAll(device, root, ...records, ...receipts);
        checkDevice(caller, secret);
        const baseRevision = account.get('revision') ?? 0;
        let revision = baseRevision;
        const saved = changes.map((change, index) => {
          const repeated = snapshots[index + changes.length];
          if (repeated.exists) return repeated.data();
          const existing = snapshots[index];
          const merge = change.table === 'set_order' ? mergeOrder : mergeRecord;
          const result = merge(change.base, change.value, existing.get('value') ?? null);
          const event = {revision: ++revision, table: change.table, key: change.key,
            value: result.value, deviceId, opId: change.id,
            conflict: result.conflict ?? null};
          tx.set(records[index], {value: result.value});
          tx.create(root.collection('changes').doc(String(revision)), event);
          tx.create(receipts[index], event);
          return event;
        });
        if (revision !== baseRevision) tx.set(root, {revision}, {merge: true});
        return saved;
      });
      return res.json({events});
    }
    throw new ApiError(400, 'unknown-action');
  } catch (error) {
    if (!(error instanceof ApiError)) console.error('langbatSync', error.code ?? error.name);
    return res.status(error.status ?? 500).json({error: error.status ? error.message : 'server-error'});
  }
});
