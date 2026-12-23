/**
 * Fiveam Cloudflare R2 Archive Worker.
 *
 * Stores gzip-compressed monthly archive chunks (`archives/<uid>/<kind>_<YYYY-MM>.json.gz`)
 * with strict per-user isolation verified against Supabase Auth (local ES256 JWKS with
 * `/auth/v1/user` fallback) and server-side deduplication by item `id`
 * (latest `updatedAt` / `updated_at` wins) using R2 conditional ETags to prevent lost updates.
 */

const ARCHIVE_ID_RE = /^(task|slot|subject)_\d{4}-\d{2}$/;
const LOCALHOST_ORIGIN_RE = /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/;
const MAX_UPLOAD_BYTES = 2 * 1024 * 1024; // 2 MB uncompressed per month
const MAX_USER_BYTES = 20 * 1024 * 1024; // 20 MB compressed per account
const MAX_DELETE_IDS = 1000;
const FIRST_YEAR = 2020;
const TOKEN_CACHE_TTL_MS = 60_000;
const JWKS_CACHE_TTL_MS = 3_600_000;
const MAX_MERGE_RETRIES = 3;

/** @type {Map<string, { uid: string, expiresAt: number }>} */
const tokenCache = new Map();

/** @type {{ keys: Map<string, CryptoKey>, expiresAt: number, url: string }} */
let jwksCache = { keys: new Map(), expiresAt: 0, url: '' };

function isOriginAllowed(origin, allowedList) {
  if (!origin) return true;
  for (const entry of allowedList) {
    if (entry === 'http://localhost' || entry === 'http://127.0.0.1') {
      if (LOCALHOST_ORIGIN_RE.test(origin)) return true;
    } else if (origin === entry) {
      return true;
    }
  }
  return false;
}

function corsHeaders(request, env) {
  const origin = request.headers.get('Origin') || '';
  const allowed = (env.ALLOWED_ORIGINS || '')
    .split(',')
    .map((s) => s.trim().replace(/\/+$/, ''))
    .filter(Boolean);
  const allowOrigin = isOriginAllowed(origin, allowed)
    ? origin || '*'
    : allowed[0] || '*';
  return {
    'Access-Control-Allow-Origin': allowOrigin,
    'Access-Control-Allow-Methods': 'GET, PUT, DELETE, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type, Content-Encoding, If-None-Match',
    'Access-Control-Expose-Headers': 'ETag, X-Updated-At',
    'Access-Control-Max-Age': '86400',
    Vary: 'Origin',
  };
}

function jsonResponse(body, status, headers = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'X-Content-Type-Options': 'nosniff',
      ...headers,
    },
  });
}

async function sha256Hex(text) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

function base64UrlDecode(str) {
  const padded = str.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (str.length % 4)) % 4);
  const bin = atob(padded);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function getJwksKeys(supabaseUrl) {
  const now = Date.now();
  if (jwksCache.url === supabaseUrl && jwksCache.expiresAt > now && jwksCache.keys.size > 0) {
    return jwksCache.keys;
  }
  const jwksUrl = `${supabaseUrl}/auth/v1/.well-known/jwks.json`;
  const res = await fetch(jwksUrl, { cf: { cacheTtl: 3600, cacheEverything: true } });
  if (!res.ok) return null;
  const data = await res.json();
  const keys = new Map();
  for (const jwk of Array.isArray(data?.keys) ? data.keys : []) {
    if (jwk?.kty === 'EC' && jwk?.crv === 'P-256' && jwk?.kid) {
      try {
        const key = await crypto.subtle.importKey(
          'jwk',
          jwk,
          { name: 'ECDSA', namedCurve: 'P-256' },
          false,
          ['verify'],
        );
        keys.set(jwk.kid, key);
      } catch {
        // Ignore unsupported key
      }
    }
  }
  jwksCache = { keys, expiresAt: now + JWKS_CACHE_TTL_MS, url: supabaseUrl };
  return keys;
}

async function verifyJwtLocally(token, supabaseUrl) {
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  let header, payload;
  try {
    header = JSON.parse(new TextDecoder().decode(base64UrlDecode(parts[0])));
    payload = JSON.parse(new TextDecoder().decode(base64UrlDecode(parts[1])));
  } catch {
    return null;
  }
  if (header?.alg !== 'ES256' || !header?.kid) return null;
  const nowSec = Math.floor(Date.now() / 1000);
  if (typeof payload?.exp !== 'number' || payload.exp <= nowSec) return null;
  if (typeof payload?.nbf === 'number' && payload.nbf > nowSec + 30) return null;
  if (typeof payload?.sub !== 'string' || !payload.sub) return null;
  if (payload?.iss !== `${supabaseUrl}/auth/v1`) return null;
  if (payload?.aud && payload.aud !== 'authenticated' &&
      !(Array.isArray(payload.aud) && payload.aud.includes('authenticated'))) {
    return null;
  }

  const keys = await getJwksKeys(supabaseUrl);
  const key = keys?.get(header.kid);
  if (!key) return null;

  const sig = base64UrlDecode(parts[2]);
  const data = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  const ok = await crypto.subtle.verify(
    { name: 'ECDSA', hash: 'SHA-256' },
    key,
    sig,
    data,
  );
  return ok ? { uid: payload.sub, expMs: payload.exp * 1000 } : null;
}

async function authenticate(request, env) {
  const auth = request.headers.get('Authorization') || '';
  if (!auth.startsWith('Bearer ')) return null;
  const token = auth.slice(7).trim();
  if (!token) return null;

  const key = await sha256Hex(token);
  const now = Date.now();
  const cached = tokenCache.get(key);
  if (cached && cached.expiresAt > now) return cached.uid;

  const supabaseUrl = (env.SUPABASE_URL || '').replace(/\/+$/, '');
  if (!supabaseUrl) return null;

  // Fast path: <1ms local ES256 JWKS verification at the edge.
  const local = await verifyJwtLocally(token, supabaseUrl).catch(() => null);
  let uid = local?.uid ?? null;
  let expiresAt = local ? Math.min(now + TOKEN_CACHE_TTL_MS, local.expMs) : now + TOKEN_CACHE_TTL_MS;

  // Fallback: verify with Supabase Auth (legacy HS256 / key rotation); skip clearly expired JWTs.
  if (!uid) {
    const parts = token.split('.');
    if (parts.length === 3) {
      try {
        const p = JSON.parse(new TextDecoder().decode(base64UrlDecode(parts[1])));
        const nowSec = Math.floor(Date.now() / 1000);
        if (typeof p?.exp === 'number' && p.exp <= nowSec) return null;
        if (typeof p?.exp === 'number') expiresAt = Math.min(expiresAt, p.exp * 1000);
      } catch {
        return null;
      }
    }
    const anonKey = env.SUPABASE_ANON_KEY || '';
    if (!anonKey) return null;
    const res = await fetch(`${supabaseUrl}/auth/v1/user`, {
      headers: {
        Authorization: `Bearer ${token}`,
        apikey: anonKey,
      },
    });
    if (!res.ok) return null;
    const user = await res.json();
    uid = typeof user?.id === 'string' ? user.id : null;
    if (!uid) return null;
  }

  if (tokenCache.size > 500) tokenCache.clear();
  tokenCache.set(key, { uid, expiresAt });
  return uid;
}

async function gzipBytes(str) {
  const stream = new Blob([str]).stream().pipeThrough(new CompressionStream('gzip'));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

/**
 * Reads a (possibly gzipped) request stream with a strict uncompressed byte limit
 * to prevent gzip-bomb OOM attacks. Returns `null` if the limit is exceeded.
 */
async function readStreamWithLimit(body, maxBytes, isGzip) {
  if (!body) return '';
  const stream = isGzip ? body.pipeThrough(new DecompressionStream('gzip')) : body;
  const reader = stream.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        return null;
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const merged = new Uint8Array(total);
  let offset = 0;
  for (const c of chunks) {
    merged.set(c, offset);
    offset += c.byteLength;
  }
  return new TextDecoder().decode(merged);
}

async function gunzipToString(body) {
  const stream = body.pipeThrough(new DecompressionStream('gzip'));
  return await new Response(stream).text();
}

function itemTimestamp(item) {
  const raw = item?.updatedAt || item?.updated_at || '';
  const ms = Date.parse(String(raw));
  return Number.isNaN(ms) ? 0 : ms;
}

/**
 * Deduplicates items by `id`, keeping the newest `updatedAt` / `updated_at`.
 */
function mergeItemsById(existing, incoming) {
  const byId = new Map();
  for (const item of existing) {
    if (item && typeof item === 'object' && item.id) {
      byId.set(String(item.id), item);
    }
  }
  for (const item of incoming) {
    if (!item || typeof item !== 'object' || !item.id) continue;
    const id = String(item.id);
    const prev = byId.get(id);
    if (!prev || itemTimestamp(item) >= itemTimestamp(prev)) {
      byId.set(id, item);
    }
  }
  return [...byId.values()];
}

/** A real month from FIRST_YEAR to the next one: caps the objects per account. */
function isArchiveMonth(month, now = new Date()) {
  const [y, m] = month.split('-').map(Number);
  if (m < 1 || m > 12 || y < FIRST_YEAR) return false;
  return y * 12 + (m - 1) <= now.getUTCFullYear() * 12 + now.getUTCMonth() + 1;
}

async function listAll(bucket, prefix) {
  const out = [];
  let cursor;
  do {
    const page = await bucket.list({ prefix, cursor, limit: 500 });
    out.push(...page.objects);
    cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);
  return out;
}

/** Items of a stored month, or null when the object cannot be read. */
function parseItems(text) {
  try {
    const items = JSON.parse(text)?.items;
    return Array.isArray(items) ? items : null;
  } catch {
    return null;
  }
}

/** Removes [ids] from one object. 'ok' | 'corrupt' | 'conflict'. */
async function removeItems(bucket, key, ids) {
  for (let attempt = 0; attempt < MAX_MERGE_RETRIES; attempt++) {
    const obj = await bucket.get(key);
    if (!obj) return { status: 'ok', removed: 0 };
    const text = await gunzipToString(obj.body).catch(() => null);
    if (text === null) return { status: 'corrupt', removed: 0 };
    // Most months hold none of the ids: no JSON parse for them.
    if (![...ids].some((id) => text.includes(JSON.stringify(id)))) {
      return { status: 'ok', removed: 0 };
    }
    const before = parseItems(text);
    if (!before) return { status: 'corrupt', removed: 0 };
    const after = before.filter((e) => !ids.has(String(e?.id ?? '')));
    const removed = before.length - after.length;
    if (removed === 0) return { status: 'ok', removed: 0 };
    const [kind, month] = key.split('/').pop().slice(0, -'.json.gz'.length).split('_');
    const put = await bucket.put(
      key,
      await gzipBytes(JSON.stringify({ kind, month, items: after })),
      { httpMetadata: GZIP_JSON, onlyIf: { etagMatches: obj.etag } },
    );
    if (put) return { status: 'ok', removed };
  }
  return { status: 'conflict', removed: 0 };
}

const GZIP_JSON = {
  contentType: 'application/json; charset=utf-8',
  contentEncoding: 'gzip',
};

export default {
  async fetch(request, env) {
    const cors = corsHeaders(request, env);
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: cors });
    }

    const uid = await authenticate(request, env);
    if (!uid) {
      return jsonResponse({ error: 'unauthorized' }, 401, cors);
    }

    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, '');
    const prefix = `archives/${uid}/`;

    // GET /manifest?since=<ISO8601>
    if (request.method === 'GET' && path === '/manifest') {
      const sinceRaw = url.searchParams.get('since');
      const sinceMs = sinceRaw ? Date.parse(sinceRaw) : NaN;
      const objects = [];
      let cursor;
      do {
        const listed = await env.ARCHIVE_BUCKET.list({ prefix, cursor, limit: 500 });
        for (const obj of listed.objects) {
          if (!obj.key.endsWith('.json.gz')) continue;
          const id = obj.key.slice(prefix.length, -'.json.gz'.length);
          if (!ARCHIVE_ID_RE.test(id)) continue;
          const uploadedMs = obj.uploaded.getTime();
          if (!Number.isNaN(sinceMs) && uploadedMs <= sinceMs) continue;
          objects.push({
            id,
            updated_at: obj.uploaded.toISOString(),
            size: obj.size,
            etag: obj.etag,
          });
        }
        cursor = listed.truncated ? listed.cursor : undefined;
      } while (cursor);
      objects.sort((a, b) => a.updated_at.localeCompare(b.updated_at));
      return jsonResponse({ objects }, 200, { 'Cache-Control': 'no-store', ...cors });
    }

    // DELETE /account — every archive object of the signed-in user.
    if (request.method === 'DELETE' && path === '/account') {
      const keys = (await listAll(env.ARCHIVE_BUCKET, prefix)).map((o) => o.key);
      for (let i = 0; i < keys.length; i += 1000) {
        await env.ARCHIVE_BUCKET.delete(keys.slice(i, i + 1000));
      }
      return jsonResponse({ deleted: keys.length }, 200, cors);
    }

    // DELETE /items {kind, ids} — deleted records leave every month.
    if (request.method === 'DELETE' && path === '/items') {
      const raw = await readStreamWithLimit(request.body, MAX_UPLOAD_BYTES, false);
      let body = null;
      try {
        body = JSON.parse(raw ?? '');
      } catch {
        // Answered below.
      }
      const kind = body?.kind;
      if (!['task', 'slot', 'subject'].includes(kind) || !Array.isArray(body?.ids)) {
        return jsonResponse({ error: 'bad_request' }, 400, cors);
      }
      if (body.ids.length > MAX_DELETE_IDS) {
        return jsonResponse({ error: 'too_many_ids' }, 413, cors);
      }
      const ids = new Set(body.ids.map(String));
      let removed = 0;
      let corrupt = 0;
      for (const o of await listAll(env.ARCHIVE_BUCKET, `${prefix}${kind}_`)) {
        const res = await removeItems(env.ARCHIVE_BUCKET, o.key, ids);
        if (res.status === 'corrupt') {
          // Kept for repair by hand and it must not block the others, but
          // the owner has to know: a deleted record may still be in it.
          console.error('unreadable archive month, delete skipped', o.key);
          corrupt++;
          continue;
        }
        if (res.status === 'conflict') {
          return jsonResponse({ error: 'conflict_retry' }, 409, cors);
        }
        removed += res.removed;
      }
      return jsonResponse({ removed, corrupt }, 200, cors);
    }

    // Routes under /archive/:id
    if (path.startsWith('/archive/')) {
      const id = path.slice('/archive/'.length);
      if (!ARCHIVE_ID_RE.test(id)) {
        return jsonResponse({ error: 'invalid_archive_id' }, 400, cors);
      }
      const r2Key = `${prefix}${id}.json.gz`;

      // GET /archive/:id (supports conditional If-None-Match -> 304)
      if (request.method === 'GET') {
        const obj = await env.ARCHIVE_BUCKET.get(r2Key, { onlyIf: request.headers });
        if (!obj) return jsonResponse({ error: 'not_found' }, 404, cors);
        if (obj.body === null) {
          return new Response(null, {
            status: 304,
            headers: {
              ETag: obj.httpEtag,
              'X-Updated-At': obj.uploaded.toISOString(),
              'Cache-Control': 'private, no-cache',
              ...cors,
            },
          });
        }
        return new Response(obj.body, {
          status: 200,
          headers: {
            'Content-Type': 'application/json; charset=utf-8',
            'Content-Encoding': 'gzip',
            ETag: obj.httpEtag,
            'X-Updated-At': obj.uploaded.toISOString(),
            'Cache-Control': 'private, no-cache',
            ...cors,
          },
        });
      }

      // PUT /archive/:id — zero-duplicate merge by id with optimistic ETag concurrency
      if (request.method === 'PUT') {
        const isGzip = request.headers.get('Content-Encoding') === 'gzip';
        let rawText;
        try {
          rawText = await readStreamWithLimit(request.body, MAX_UPLOAD_BYTES, isGzip);
        } catch {
          return jsonResponse({ error: 'invalid_encoding' }, 400, cors);
        }
        if (rawText === null) {
          return jsonResponse({ error: 'payload_too_large' }, 413, cors);
        }
        let incoming;
        try {
          incoming = JSON.parse(rawText);
        } catch {
          return jsonResponse({ error: 'invalid_json' }, 400, cors);
        }
        if (!incoming || !Array.isArray(incoming.items)) {
          return jsonResponse({ error: 'missing_items_array' }, 400, cors);
        }
        const [kind, month] = id.split('_');
        if (!isArchiveMonth(month)) {
          return jsonResponse({ error: 'invalid_month' }, 400, cors);
        }
        const others = (await listAll(env.ARCHIVE_BUCKET, prefix))
          .filter((o) => o.key !== r2Key)
          .reduce((sum, o) => sum + o.size, 0);

        for (let attempt = 0; attempt < MAX_MERGE_RETRIES; attempt++) {
          let existingItems = [];
          const existingObj = await env.ARCHIVE_BUCKET.get(r2Key);
          if (existingObj) {
            const text = await gunzipToString(existingObj.body).catch(() => '');
            existingItems = parseItems(text);
            // Never written over: the old months may still be recoverable.
            if (!existingItems) {
              return jsonResponse({ error: 'corrupt_archive' }, 500, cors);
            }
          }

          const merged = mergeItemsById(existingItems, incoming.items);
          const payload = JSON.stringify({ kind, month, items: merged });
          if (new TextEncoder().encode(payload).byteLength > MAX_UPLOAD_BYTES) {
            return jsonResponse({ error: 'month_too_large' }, 413, cors);
          }
          const compressed = await gzipBytes(payload);
          if (others + compressed.byteLength > MAX_USER_BYTES) {
            return jsonResponse({ error: 'account_quota' }, 413, cors);
          }
          const putRes = await env.ARCHIVE_BUCKET.put(r2Key, compressed, {
            httpMetadata: GZIP_JSON,
            onlyIf: existingObj
              ? { etagMatches: existingObj.etag }
              : { etagDoesNotMatch: '*' },
          });
          if (putRes) {
            return jsonResponse(
              {
                id,
                count: merged.length,
                bytes: compressed.byteLength,
                updated_at: putRes.uploaded.toISOString(),
              },
              200,
              cors,
            );
          }
        }
        return jsonResponse({ error: 'conflict_retry' }, 409, cors);
      }
    }

    return jsonResponse({ error: 'not_found' }, 404, cors);
  },
};
