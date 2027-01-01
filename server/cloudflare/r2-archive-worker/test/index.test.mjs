import assert from 'node:assert/strict';
import { beforeEach, test } from 'node:test';
import { gunzipSync, gzipSync } from 'node:zlib';
import worker from '../src/index.js';

class FakeBucket {
  constructor() {
    this.map = new Map();
    this.n = 0;
  }
  set(key, bytes) {
    this.map.set(key, { bytes: Buffer.from(bytes), etag: `e${++this.n}`, uploaded: new Date() });
  }
  async list({ prefix, cursor, limit }) {
    const keys = [...this.map.keys()].filter((k) => k.startsWith(prefix)).sort();
    const from = Number(cursor ?? 0);
    const size = Math.min(limit, 2);
    return {
      objects: keys.slice(from, from + size).map((key) => {
        const o = this.map.get(key);
        return { key, size: o.size ?? o.bytes.length, etag: o.etag, uploaded: o.uploaded };
      }),
      truncated: from + size < keys.length,
      cursor: String(from + size),
    };
  }
  async get(key) {
    const o = this.map.get(key);
    return o ? { ...o, body: new Blob([o.bytes]).stream(), httpEtag: o.etag } : null;
  }
  async put(key, bytes, { onlyIf } = {}) {
    const o = this.map.get(key);
    if (onlyIf?.etagMatches && o?.etag !== onlyIf.etagMatches) return null;
    if (onlyIf?.etagDoesNotMatch && o) return null;
    this.set(key, bytes);
    return this.map.get(key);
  }
  async delete(keys) {
    for (const k of [keys].flat()) this.map.delete(k);
  }
}

let bucket;
let env;
globalThis.fetch = async (_url, init) => {
  const token = init.headers.Authorization.slice('Bearer '.length);
  let uid = token;
  const parts = token.split('.');
  if (parts.length === 3) {
    try {
      const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
      uid = typeof payload?.sub === 'string' ? payload.sub : '';
    } catch {
      uid = '';
    }
  }
  return uid.startsWith('u')
    ? new Response(JSON.stringify({ id: uid }))
    : new Response('', { status: 401 });
};

const makeJwt = (sub, iatSec) => {
  const h = Buffer.from(JSON.stringify({ alg: 'HS256', typ: 'JWT' })).toString('base64url');
  const p = Buffer.from(
    JSON.stringify({ sub, iat: iatSec, exp: Math.floor(Date.now() / 1000) + 3600 }),
  ).toString('base64url');
  return `${h}.${p}.sig`;
};

beforeEach(() => {
  bucket = new FakeBucket();
  env = { ARCHIVE_BUCKET: bucket, SUPABASE_URL: 'https://s.test', SUPABASE_ANON_KEY: 'k' };
});

const call = (method, path, body, user = 'u1') =>
  worker.fetch(
    new Request(`https://w.test${path}`, {
      method,
      headers: { Authorization: `Bearer ${user}` },
      body: body === undefined ? undefined : JSON.stringify(body),
    }),
    env,
  );
const put = (id, ids, user) =>
  call('PUT', `/archive/${id}`, { items: ids.map((i) => ({ id: i })) }, user);
const idsOf = (key) =>
  JSON.parse(gunzipSync(bucket.map.get(key).bytes)).items.map((e) => e.id);

test('DELETE /account removes only the own archive, over all pages', async () => {
  for (const m of ['01', '02', '03', '04', '05']) await put(`slot_2026-${m}`, ['a']);
  await put('slot_2026-01', ['b'], 'u2');
  const res = await call('DELETE', '/account');
  assert.deepEqual(await res.json(), { deleted: 5 });
  assert.deepEqual([...bucket.map.keys()].sort(), [
    'archives/u1/_wiped.json',
    'archives/u2/slot_2026-01.json.gz',
  ]);
});

test('DELETE /items removes the ids from every month of the kind', async () => {
  await put('slot_2026-01', ['a', 'b']);
  await put('slot_2026-02', ['a']);
  await put('task_2026-01', ['a']);
  await put('slot_2026-01', ['a'], 'u2');
  const res = await call('DELETE', '/items', { kind: 'slot', ids: ['a'] });
  assert.deepEqual(await res.json(), { removed: 2, corrupt: 0 });
  assert.deepEqual(idsOf('archives/u1/slot_2026-01.json.gz'), ['b']);
  assert.deepEqual(idsOf('archives/u1/slot_2026-02.json.gz'), []);
  assert.deepEqual(idsOf('archives/u1/task_2026-01.json.gz'), ['a']);
  assert.deepEqual(idsOf('archives/u2/slot_2026-01.json.gz'), ['a']);
});

test('an unreadable month is kept by PUT and skipped by DELETE /items', async () => {
  const key = 'archives/u1/slot_2026-01.json.gz';
  bucket.set(key, gzipSync('{broken "a"'));
  const before = bucket.map.get(key).etag;
  await put('slot_2026-02', ['a']);
  assert.equal((await put('slot_2026-01', ['x'])).status, 500);
  const res = await call('DELETE', '/items', { kind: 'slot', ids: ['a'] });
  assert.deepEqual(await res.json(), { removed: 1, corrupt: 1 });
  assert.equal(bucket.map.get(key).etag, before);
});

test('months outside the range and a full account are refused', async () => {
  for (const m of ['2019-12', '2026-13', '2026-00', '9999-01']) {
    assert.equal((await put(`slot_${m}`, ['a'])).status, 400, m);
  }
  bucket.set('archives/u1/task_2026-01.json.gz', 'x');
  bucket.map.get('archives/u1/task_2026-01.json.gz').size = 20 * 1024 * 1024;
  assert.equal((await put('slot_2026-01', ['a'])).status, 413);
});

test('no sign-in and bad bodies are refused', async () => {
  assert.equal((await call('DELETE', '/account', undefined, 'bad')).status, 401);
  assert.equal((await call('DELETE', '/items', { kind: 'kv', ids: [] })).status, 400);
  const many = Array.from({ length: 1001 }, (_, i) => `${i}`);
  assert.equal((await call('DELETE', '/items', { kind: 'task', ids: many })).status, 413);
});

test('DELETE /account writes _wiped.json, rejects pre-wipe JWT, allows post-wipe JWT, and manifest ignores it', async () => {
  const nowSec = Math.floor(Date.now() / 1000);
  const preWipeToken = makeJwt('u1', nowSec - 60);
  const postWipeToken = makeJwt('u1', nowSec + 60);

  assert.equal((await put('slot_2026-01', ['a'], preWipeToken)).status, 200);
  const del = await call('DELETE', '/account', undefined, preWipeToken);
  assert.equal(del.status, 200);
  assert.ok(bucket.map.has('archives/u1/_wiped.json'));

  const rejectedPut = await put('slot_2026-01', ['b'], preWipeToken);
  assert.equal(rejectedPut.status, 401);
  assert.deepEqual(await rejectedPut.json(), { error: 'session_invalidated' });

  const rejectedDel = await call('DELETE', '/items', { kind: 'slot', ids: ['a'] }, preWipeToken);
  assert.equal(rejectedDel.status, 401);
  assert.deepEqual(await rejectedDel.json(), { error: 'session_invalidated' });

  const manifestBefore = await call('GET', '/manifest', undefined, postWipeToken);
  assert.equal(manifestBefore.status, 200);
  assert.deepEqual(await manifestBefore.json(), { objects: [] });

  const allowedPut = await put('slot_2026-02', ['c'], postWipeToken);
  assert.equal(allowedPut.status, 200);

  const manifestAfter = await call('GET', '/manifest', undefined, postWipeToken);
  assert.equal(manifestAfter.status, 200);
  const manifestBody = await manifestAfter.json();
  assert.deepEqual(manifestBody.objects.map((o) => o.id), ['slot_2026-02']);
});
