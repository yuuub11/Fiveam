# Fiveam Cloudflare R2 Archive Worker

Stores gzip-compressed monthly archive chunks (`archives/<uid>/<kind>_<YYYY-MM>.json.gz`) in Cloudflare R2 (10 GB free storage, \$0 egress) with Supabase JWT verification and server-side deduplication by item `id`.

Limits: 2 MB per month, 20 MB per account, months from 2020 to the next one.

| Route | What it does |
|---|---|
| `GET /manifest?since=` | months changed after a time |
| `GET`, `PUT /archive/<kind>_<YYYY-MM>` | read a month, merge items into it |
| `DELETE /items` `{kind, ids}` | remove deleted records from every month |
| `DELETE /account` | remove everything of the signed-in user |

Tests: `node --test server/cloudflare/r2-archive-worker/test/index.test.mjs`

Deploy the Worker before an app build that needs a new route: without
`DELETE /account` the app refuses to delete an account.

## Setup (4 commands)

```bash
cd server/cloudflare/r2-archive-worker

# 1. Create the R2 bucket (once)
npx wrangler r2 bucket create fiveam-archives

# 2. Set the Supabase anon key secret (for /auth/v1/user token verification)
npx wrangler secret put SUPABASE_ANON_KEY

# 3. Deploy the Worker
npx wrangler deploy
```

4. Copy the deployed Worker URL (e.g. `https://fiveam-r2-archive.<subdomain>.workers.dev`) into:
   - local `config/secrets.json` as `"R2_ARCHIVE_URL": "https://..."`
   - GitHub repository secret `R2_ARCHIVE_URL` (a build without it reads only Supabase `study_os_archive` and cannot delete the R2 copy with the account).
