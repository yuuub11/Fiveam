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
    const size = Math.min(limit, 2); // small pages: paging is tested too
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
  const uid = init.headers.Authorization.slice('Bearer '.length);
  return uid.startsWith('u')
    ? new Response(JSON.stringify({ id: uid }))
    : new Response('', { status: 401 });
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
  assert.deepEqual([...bucket.map.keys()], ['archives/u2/slot_2026-01.json.gz']);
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
