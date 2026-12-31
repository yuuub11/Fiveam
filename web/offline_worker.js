const CACHE_NAME = 'fiveam-shell-v3';
const SHELL_URLS = ['/', '/manifest.json'];
const ONLINE_ONLY = ['/download/', '/kpi/'];

async function keep(cache, request, response) {
  const file = response.headers.get('content-disposition') || '';
  const usable =
    response.ok &&
    response.type === 'basic' &&
    !response.redirected &&
    !file.toLowerCase().includes('attachment');
  if (usable) await cache.put(request, response);
}

const notKept = (e) => console.warn('No offline copy:', e);

async function keepAll(urls) {
  const cache = await caches.open(CACHE_NAME);
  await Promise.allSettled(
    urls.map(async (url) => keep(cache, url, await fetch(url)))
  );
}

function isOurFile(address) {
  const url = new URL(address, self.location.origin);
  return (
    url.origin === self.location.origin &&
    !ONLINE_ONLY.some((path) => url.pathname.startsWith(path))
  );
}

self.addEventListener('install', (event) => {
  event.waitUntil(keepAll(SHELL_URLS).then(() => self.skipWaiting()));
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key !== CACHE_NAME) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

self.addEventListener('message', (event) => {
  const urls = event.data && event.data.keep;
  if (Array.isArray(urls)) event.waitUntil(keepAll(urls.filter(isOurFile)));
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET' || !isOurFile(request.url)) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE_NAME);
    try {
      const fresh = await fetch(request);
      event.waitUntil(keep(cache, request, fresh.clone()).catch(notKept));
      return fresh;
    } catch (offline) {
      const saved =
        (await cache.match(request, { ignoreVary: true })) ||
        (request.mode === 'navigate' && (await cache.match('/')));
      if (saved) return saved;
      throw offline;
    }
  })());
});
