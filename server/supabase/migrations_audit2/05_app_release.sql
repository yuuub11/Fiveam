-- Longevity plan, session 1: the newest release per platform.
-- The app reads one row (its platform) at most once a day and shows an
-- "update available" dialog. Nothing here is secret: anyone may read it,
-- also without signing in. Only the owner changes it (dashboard / service
-- key): there is no insert, update or delete policy.
--
-- Columns:
--   platform     'android', 'windows-x64', 'windows-arm64' or 'web'
--   latest       version name shown to the user, for example '1.2.0'
--   latest_build build number of that version (pubspec "+N")
--   min_build    builds below this must update before they sync again
--                (0 = every build may sync)
--   url          what the Update button opens (a direct file link); the
--                link lives here, so it can move without a new app version
--   notes_uk / notes_en  one or two lines about the release (optional)

create table if not exists public.app_release (
  platform text primary key
    check (platform in ('android', 'windows-x64', 'windows-arm64', 'web')),
  latest text not null,
  latest_build integer not null check (latest_build > 0),
  min_build integer not null default 0 check (min_build >= 0),
  url text not null default '',
  notes_uk text not null default '',
  notes_en text not null default '',
  updated_at timestamptz not null default now(),
  constraint app_release_min_le_latest check (min_build <= latest_build)
);

alter table public.app_release enable row level security;

drop policy if exists "read releases" on public.app_release;
create policy "read releases" on public.app_release
  for select to anon, authenticated using (true);

grant select on public.app_release to anon, authenticated;
revoke insert, update, delete on public.app_release from anon, authenticated;

-- Starting rows: the current release, nobody is forced to update.
-- url stays empty until the download place is chosen (public GitHub repo
-- or Cloudflare): with an empty url Android and Windows do not show the
-- dialog. The web row needs no url: Update reloads the page.
insert into public.app_release (platform, latest, latest_build, min_build, url)
values
  ('android', '1.0.0', 1, 0, ''),
  ('windows-x64', '1.0.0', 1, 0, ''),
  ('windows-arm64', '1.0.0', 1, 0, ''),
  ('web', '1.0.0', 1, 0, '')
on conflict (platform) do nothing;
