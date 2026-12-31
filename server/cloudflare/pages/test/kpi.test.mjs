import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { afterEach, test } from 'node:test';

const source = await readFile(new URL('../../../../web/_worker.js', import.meta.url), 'utf8');
const worker = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`);
const { default: site, kpiPage } = worker;

const realFetch = globalThis.fetch;
afterEach(() => { globalThis.fetch = realFetch; });

const ask = (path, headers = { 'Sec-Fetch-Site': 'same-origin' }, method = 'GET') =>
  site.fetch(new Request(`https://app.test${path}`, { headers, method }), {
    ASSETS: { fetch: async () => new Response('file') },
  });

const kpiAnswers = (status, body) => {
  const asked = [];
  globalThis.fetch = async (url) => {
    asked.push(url);
    return new Response(body, { status });
  };
  return asked;
};

test('only the two schedule pages and a plain group number pass', () => {
  const page = (path) => kpiPage(new URL(path, 'https://app.test'));
  assert.equal(page('/kpi/lessons'), 'https://schedule.kpi.ua/');
  assert.equal(page('/kpi/lessons?groupId=6342'), 'https://schedule.kpi.ua/?groupId=6342');
  assert.equal(page('/kpi/exams?groupId=6342&x=1'), 'https://schedule.kpi.ua/sessions?groupId=6342');
  assert.equal(page('/kpi/lessons?groupId='), null);
  assert.equal(page('/kpi/lessons?groupId=1%26a%3D2'), null);
  assert.equal(page('/kpi/admin?groupId=1'), null);
});

test('the KPI page comes back as plain text that cannot run', async () => {
  const asked = kpiAnswers(200, '<script>1</script>');
  const r = await ask('/kpi/lessons?groupId=6342');
  assert.equal(r.status, 200);
  assert.equal(await r.text(), '<script>1</script>');
  assert.match(r.headers.get('Content-Type'), /^text\/plain/);
  assert.equal(r.headers.get('X-Content-Type-Options'), 'nosniff');
  assert.match(r.headers.get('Content-Security-Policy'), /sandbox/);
  assert.deepEqual(asked, ['https://schedule.kpi.ua/?groupId=6342']);
});

test('other sites, direct visits and other methods do not reach KPI', async () => {
  const asked = kpiAnswers(200, 'page');
  assert.equal((await ask('/kpi/lessons', { 'Sec-Fetch-Site': 'cross-site' })).status, 403);
  assert.equal((await ask('/kpi/lessons', {})).status, 403);
  assert.equal((await ask('/kpi/lessons', undefined, 'POST')).status, 405);
  assert.equal((await ask('/kpi/other')).status, 404);
  assert.deepEqual(asked, []);
});

test('an old browser without Sec-Fetch-Site is known by the page address', async () => {
  const asked = kpiAnswers(200, 'page');
  assert.equal((await ask('/kpi/lessons', { Referer: 'https://app.test/' })).status, 200);
  assert.equal((await ask('/kpi/lessons', { Referer: 'https://app.test.evil.com/' })).status, 403);
  assert.equal(asked.length, 1);
});

test('a refusal or a dead KPI gives an error that is not cached', async () => {
  kpiAnswers(403, 'no');
  const refused = await ask('/kpi/exams?groupId=6342');
  assert.equal(refused.status, 502);
  assert.equal(refused.headers.get('Cache-Control'), 'no-store');
  globalThis.fetch = async () => { throw new Error('timeout'); };
  assert.equal((await ask('/kpi/exams?groupId=6342')).status, 504);
});

test('every other address is a file of the site', async () => {
  assert.equal(await (await ask('/index.html')).text(), 'file');
});
