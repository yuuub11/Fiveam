const PAGES = {
  '/kpi/lessons': 'https://schedule.kpi.ua/',
  '/kpi/exams': 'https://schedule.kpi.ua/sessions',
};
const GROUP_ID = /^[0-9a-f-]{1,40}$/i;
const CACHE_SECONDS = 1800;
const TIMEOUT_MS = 10000;
const BROWSER =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/131.0 Safari/537.36 Fiveam/1.0';

const answer = (status, body, cacheControl = 'no-store') =>
  new Response(body, {
    status,
    headers: {
      'Content-Type': 'text/plain; charset=utf-8',
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': "default-src 'none'; sandbox",
      'Cache-Control': cacheControl,
    },
  });

export function kpiPage(url) {
  const page = PAGES[url.pathname];
  if (!page) return null;
  const groupId = url.searchParams.get('groupId');
  if (groupId === null) return page;
  return GROUP_ID.test(groupId) ? `${page}?groupId=${groupId}` : null;
}

function fromOurPage(request, origin) {
  const site = request.headers.get('Sec-Fetch-Site');
  if (site) return site === 'same-origin';
  return (request.headers.get('Referer') || '').startsWith(`${origin}/`);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (!url.pathname.startsWith('/kpi/')) return env.ASSETS.fetch(request);
    if (request.method !== 'GET') return answer(405, 'GET only');
    if (!fromOurPage(request, url.origin)) {
      return answer(403, 'Only for the Fiveam site');
    }
    const page = kpiPage(url);
    if (!page) return answer(404, 'No such page');
    try {
      const kpi = await fetch(page, {
        headers: { Accept: 'text/html', 'User-Agent': BROWSER },
        redirect: 'manual',
        signal: AbortSignal.timeout(TIMEOUT_MS),
        cf: {
          cacheEverything: true,
          cacheTtlByStatus: { '200-299': CACHE_SECONDS, '300-599': 0 },
        },
      });
      if (kpi.status !== 200) return answer(502, `KPI answered ${kpi.status}`);
      return answer(200, kpi.body, 'private, max-age=300');
    } catch {
      return answer(504, 'KPI did not answer');
    }
  },
};
