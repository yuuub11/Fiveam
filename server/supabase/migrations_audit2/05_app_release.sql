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

insert into public.app_release (platform, latest, latest_build, min_build, url)
values
  ('android', '1.0.0', 1, 0, ''),
  ('windows-x64', '1.0.0', 1, 0, ''),
  ('windows-arm64', '1.0.0', 1, 0, ''),
  ('web', '1.0.0', 1, 0, '')
on conflict (platform) do nothing;
