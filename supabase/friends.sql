-- Strap HR friends: paste this whole file into Supabase's SQL Editor once and press Run.
-- Each phone signs in anonymously (no email or password). A phone can only change its own row,
-- and can only read the rows of people it's friends with. Friendships are made with a friend code.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null default 'Friend' check (char_length(name) between 1 and 24),
  code text unique not null,
  stats jsonb not null default '{}'::jsonb check (pg_column_size(stats) < 8000),
  updated_at timestamptz not null default now()
);

create table if not exists public.friends (
  a uuid not null references public.profiles(id) on delete cascade,
  b uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (a, b)
);

-- 8-character codes from 32 easy-to-read characters (no 0/O or 1/I): about a trillion possibilities.
create or replace function public.new_friend_code() returns text
language sql volatile set search_path = public as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + (get_byte(r, i) % 32), 1), '' order by i)
  from (select uuid_send(gen_random_uuid()) as r) x, generate_series(0, 7) as i
$$;
alter table public.profiles alter column code set default public.new_friend_code();

create or replace function public.touch_profile() returns trigger
language plpgsql set search_path = public as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists profiles_touch on public.profiles;
create trigger profiles_touch before update on public.profiles for each row execute function public.touch_profile();

alter table public.profiles enable row level security;
alter table public.friends enable row level security;

drop policy if exists "read self and friends" on public.profiles;
create policy "read self and friends" on public.profiles for select to authenticated
  using (id = auth.uid() or exists (select 1 from public.friends f where f.a = auth.uid() and f.b = profiles.id));
drop policy if exists "create own" on public.profiles;
create policy "create own" on public.profiles for insert to authenticated with check (id = auth.uid());
drop policy if exists "update own" on public.profiles;
create policy "update own" on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
drop policy if exists "delete own" on public.profiles;
create policy "delete own" on public.profiles for delete to authenticated using (id = auth.uid());
drop policy if exists "read own friendships" on public.friends;
create policy "read own friendships" on public.friends for select to authenticated using (a = auth.uid());

-- Only these columns can be written from the app; the code and id never change.
revoke all on public.profiles, public.friends from anon, authenticated;
grant select, delete on public.profiles to authenticated;
grant insert (id, name, stats) on public.profiles to authenticated;
grant update (name, stats) on public.profiles to authenticated;
grant select on public.friends to authenticated;

create or replace function public.add_friend(friend_code text) returns json
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); other uuid;
begin
  if me is null then raise exception 'Not signed in'; end if;
  select id into other from profiles where code = upper(regexp_replace(friend_code, '[^A-Za-z0-9]', '', 'g'));
  if other is null then raise exception 'No one has that code'; end if;
  if other = me then raise exception 'That is your own code'; end if;
  insert into friends (a, b) values (me, other), (other, me) on conflict do nothing;
  return json_build_object('id', other);
end $$;

create or replace function public.remove_friend(friend uuid) returns void
language sql security definer set search_path = public as $$
  delete from friends where (a = auth.uid() and b = friend) or (a = friend and b = auth.uid());
$$;

-- new_friend_code stays callable: it fills in the code when a phone creates its row.
revoke all on function public.add_friend(text), public.remove_friend(uuid) from public, anon;
grant execute on function public.add_friend(text), public.remove_friend(uuid) to authenticated;
