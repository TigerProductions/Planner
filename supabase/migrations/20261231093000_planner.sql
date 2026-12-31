create schema if not exists planner;

create table planner.groups (
  id uuid primary key default gen_random_uuid(),
  organizer_id uuid not null references auth.users (id) on delete cascade,
  name text not null default 'Planner' check (char_length(btrim(name)) between 1 and 40),
  options_sent_at timestamptz,
  created_at timestamptz not null default now()
);

create table planner.members (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references planner.groups (id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 40),
  invite_token text not null unique check (char_length(invite_token) >= 22),
  user_id uuid references auth.users (id) on delete set null,
  is_organizer boolean not null default false,
  created_at timestamptz not null default now(),
  unique (group_id, name)
);

create table planner.busy_slots (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references planner.groups (id) on delete cascade,
  member_id uuid not null references planner.members (id) on delete cascade,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  check (starts_at < ends_at),
  unique (member_id, starts_at)
);

create table planner.options (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references planner.groups (id) on delete cascade,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  rank smallint not null check (rank between 1 and 3),
  check (starts_at < ends_at),
  unique (group_id, rank)
);

create table planner.votes (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references planner.groups (id) on delete cascade,
  option_id uuid not null references planner.options (id) on delete cascade,
  member_id uuid not null references planner.members (id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (group_id, member_id)
);

create table planner.events (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null unique references planner.groups (id) on delete cascade,
  option_id uuid not null references planner.options (id) on delete cascade,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  created_at timestamptz not null default now(),
  check (starts_at < ends_at)
);

create index planner_members_group_id_idx on planner.members (group_id);
create index planner_members_user_id_idx on planner.members (user_id);
create index planner_busy_slots_group_id_idx on planner.busy_slots (group_id);
create index planner_options_group_id_idx on planner.options (group_id);
create index planner_votes_group_id_idx on planner.votes (group_id);

create or replace function planner.is_group_organizer(p_group_id uuid)
returns boolean
language sql
stable
security definer
set search_path = planner
as $$
  select exists (
    select 1
    from planner.groups
    where id = p_group_id
      and organizer_id = auth.uid()
  );
$$;

create or replace function planner.is_group_member(p_group_id uuid)
returns boolean
language sql
stable
security definer
set search_path = planner
as $$
  select exists (
    select 1
    from planner.members
    where group_id = p_group_id
      and user_id = auth.uid()
  )
  or planner.is_group_organizer(p_group_id);
$$;

create or replace function planner.current_member_id(p_group_id uuid)
returns uuid
language sql
stable
security definer
set search_path = planner
as $$
  select id
  from planner.members
  where group_id = p_group_id
    and user_id = auth.uid()
  limit 1;
$$;

create or replace function planner.join_with_token(p_token text)
returns table (
  member_id uuid,
  group_id uuid,
  member_name text,
  is_organizer boolean
)
language plpgsql
security definer
set search_path = planner
as $$
declare
  v_member planner.members%rowtype;
begin
  if auth.uid() is null then
    raise exception 'not authenticated';
  end if;
  if p_token is null or char_length(p_token) < 22 then
    raise exception 'invalid token';
  end if;
  select *
    into v_member
  from planner.members
  where invite_token = p_token;
  if not found then
    raise exception 'invalid token';
  end if;
  if v_member.user_id is not null and v_member.user_id <> auth.uid() then
    raise exception 'token already claimed';
  end if;
  update planner.members
     set user_id = auth.uid()
   where id = v_member.id
     and (user_id is null or user_id = auth.uid());
  return query
    select v_member.id, v_member.group_id, v_member.name, v_member.is_organizer;
end;
$$;

create or replace function planner.maybe_create_event()
returns trigger
language plpgsql
security definer
set search_path = planner
as $$
declare
  v_member_count integer;
  v_option_id uuid;
  v_vote_count integer;
  v_starts_at timestamptz;
  v_ends_at timestamptz;
begin
  select count(*) into v_member_count
  from planner.members
  where group_id = new.group_id;

  select v.option_id, count(*)
    into v_option_id, v_vote_count
  from planner.votes v
  where v.group_id = new.group_id
  group by v.option_id
  order by count(*) desc
  limit 1;

  if v_member_count > 0
     and v_vote_count = v_member_count
     and not exists (
       select 1 from planner.events e where e.group_id = new.group_id
     ) then
    select o.starts_at, o.ends_at
      into v_starts_at, v_ends_at
    from planner.options o
    where o.id = v_option_id;
    insert into planner.events (group_id, option_id, starts_at, ends_at)
    values (new.group_id, v_option_id, v_starts_at, v_ends_at);
  end if;
  return new;
end;
$$;

create trigger planner_votes_maybe_create_event
after insert or update on planner.votes
for each row
execute function planner.maybe_create_event();

alter table planner.groups enable row level security;
alter table planner.members enable row level security;
alter table planner.busy_slots enable row level security;
alter table planner.options enable row level security;
alter table planner.votes enable row level security;
alter table planner.events enable row level security;

create policy planner_groups_select on planner.groups
for select to anon, authenticated
using (planner.is_group_member(id));

create policy planner_groups_insert on planner.groups
for insert to anon, authenticated
with check (organizer_id = auth.uid());

create policy planner_groups_update on planner.groups
for update to anon, authenticated
using (organizer_id = auth.uid())
with check (organizer_id = auth.uid());

create policy planner_groups_delete on planner.groups
for delete to anon, authenticated
using (organizer_id = auth.uid());

create policy planner_members_select on planner.members
for select to anon, authenticated
using (planner.is_group_member(group_id));

create policy planner_members_insert on planner.members
for insert to anon, authenticated
with check (planner.is_group_organizer(group_id));

create policy planner_members_update on planner.members
for update to anon, authenticated
using (planner.is_group_organizer(group_id) or user_id = auth.uid())
with check (planner.is_group_organizer(group_id) or user_id = auth.uid());

create policy planner_members_delete on planner.members
for delete to anon, authenticated
using (planner.is_group_organizer(group_id));

create policy planner_busy_slots_select on planner.busy_slots
for select to anon, authenticated
using (planner.is_group_member(group_id));

create policy planner_busy_slots_insert on planner.busy_slots
for insert to anon, authenticated
with check (
  planner.is_group_member(group_id)
  and member_id = planner.current_member_id(group_id)
);

create policy planner_busy_slots_update on planner.busy_slots
for update to anon, authenticated
using (member_id = planner.current_member_id(group_id))
with check (member_id = planner.current_member_id(group_id));

create policy planner_busy_slots_delete on planner.busy_slots
for delete to anon, authenticated
using (member_id = planner.current_member_id(group_id));

create policy planner_options_select on planner.options
for select to anon, authenticated
using (planner.is_group_member(group_id));

create policy planner_options_insert on planner.options
for insert to anon, authenticated
with check (planner.is_group_organizer(group_id));

create policy planner_options_update on planner.options
for update to anon, authenticated
using (planner.is_group_organizer(group_id))
with check (planner.is_group_organizer(group_id));

create policy planner_options_delete on planner.options
for delete to anon, authenticated
using (planner.is_group_organizer(group_id));

create policy planner_votes_select on planner.votes
for select to anon, authenticated
using (planner.is_group_member(group_id));

create policy planner_votes_insert on planner.votes
for insert to anon, authenticated
with check (
  planner.is_group_member(group_id)
  and member_id = planner.current_member_id(group_id)
);

create policy planner_votes_update on planner.votes
for update to anon, authenticated
using (member_id = planner.current_member_id(group_id))
with check (member_id = planner.current_member_id(group_id));

create policy planner_votes_delete on planner.votes
for delete to anon, authenticated
using (member_id = planner.current_member_id(group_id));

create policy planner_events_select on planner.events
for select to anon, authenticated
using (planner.is_group_member(group_id));

create policy planner_events_insert on planner.events
for insert to anon, authenticated
with check (planner.is_group_organizer(group_id));

grant usage on schema planner to anon, authenticated;
grant select, insert, update, delete on planner.groups to anon, authenticated;
grant select, insert, update, delete on planner.members to anon, authenticated;
grant select, insert, update, delete on planner.busy_slots to anon, authenticated;
grant select, insert, update, delete on planner.options to anon, authenticated;
grant select, insert, update, delete on planner.votes to anon, authenticated;
grant select, insert, update, delete on planner.events to anon, authenticated;
grant execute on function planner.is_group_organizer(uuid) to anon, authenticated;
grant execute on function planner.is_group_member(uuid) to anon, authenticated;
grant execute on function planner.current_member_id(uuid) to anon, authenticated;
grant execute on function planner.join_with_token(text) to anon, authenticated;

revoke all on function planner.is_group_organizer(uuid) from public;
revoke all on function planner.is_group_member(uuid) from public;
revoke all on function planner.current_member_id(uuid) from public;
revoke all on function planner.join_with_token(text) from public;
revoke all on function planner.maybe_create_event() from public;

alter table planner.members replica identity full;
alter table planner.busy_slots replica identity full;
alter table planner.options replica identity full;
alter table planner.votes replica identity full;
alter table planner.events replica identity full;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'alter publication supabase_realtime add table planner.members';
    execute 'alter publication supabase_realtime add table planner.busy_slots';
    execute 'alter publication supabase_realtime add table planner.options';
    execute 'alter publication supabase_realtime add table planner.votes';
    execute 'alter publication supabase_realtime add table planner.events';
  end if;
end;
$$;
