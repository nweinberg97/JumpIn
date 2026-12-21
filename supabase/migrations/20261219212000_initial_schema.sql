create table public.members (
  id uuid primary key references auth.users (id) on delete cascade,
  name text not null default '',
  avatar_url text,
  headline text not null default '',
  what_i_do text not null default '',
  bio text not null default '',
  city text not null default '',
  country_code text check (country_code is null or country_code ~ '^[A-Z]{2}$'),
  timezone text not null default 'UTC',
  interests text[] not null default '{}',
  impact_areas text[] not null default '{}',
  skills text[] not null default '{}',
  loom_url text,
  linkedin_url text,
  instagram_url text,
  website_url text,
  jump_in_policy text not null default 'anyone'
    check (jump_in_policy in ('anyone', 'met', 'nobody')),
  verified boolean not null default false,
  profile_hidden boolean not null default false,
  joined_at timestamptz not null default now()
);

create table public.member_private (
  member_id uuid primary key references public.members (id) on delete cascade,
  email text not null
);

create table public.presence (
  member_id uuid primary key references public.members (id) on delete cascade,
  availability_status text not null default 'later'
    check (availability_status in ('open', 'later', 'unavailable')),
  open_until timestamptz,
  updated_at timestamptz not null default now(),
  check (availability_status = 'open' or open_until is null)
);

create table public.projects (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members (id) on delete cascade,
  name text not null,
  description text not null default '',
  url text
);

create table public.weekly_availability (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members (id) on delete cascade,
  day smallint not null check (day between 0 and 6),
  start_time time not null,
  end_time time not null,
  check (end_time > start_time)
);

create table public.connections (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.members (id) on delete cascade,
  other_user_id uuid not null references public.members (id) on delete cascade,
  type text not null check (type in ('jumpin', 'scheduled')),
  status text not null check (status in ('invited', 'live', 'scheduled', 'completed', 'declined', 'cancelled')),
  created_at timestamptz not null default now(),
  meeting_url text not null default '',
  scheduled_at timestamptz,
  duration_minutes integer not null default 30 check (duration_minutes > 0),
  note text,
  calendar_event_id text,
  source text not null default 'demo' check (source in ('google', 'demo')),
  check (user_id <> other_user_id)
);

create table public.blocks (
  member_id uuid not null references public.members (id) on delete cascade,
  blocked_id uuid not null references public.members (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (member_id, blocked_id),
  check (member_id <> blocked_id)
);

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.members (id) on delete cascade,
  member_id uuid not null references public.members (id) on delete cascade,
  reason text not null,
  details text,
  created_at timestamptz not null default now(),
  check (reporter_id <> member_id)
);

create table public.memberships (
  member_id uuid primary key references public.members (id) on delete cascade,
  status text not null default 'waitlisted'
    check (status in ('waitlisted', 'approved', 'suspended')),
  invited_by uuid references public.members (id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.invites (
  id uuid primary key default gen_random_uuid(),
  from_member_id uuid not null references public.members (id) on delete cascade,
  to_member_id uuid not null references public.members (id) on delete cascade,
  note text not null check (char_length(note) <= 1200),
  meeting_url text not null check (meeting_url ~ '^https://meet\.google\.com/'),
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'declined', 'expired')),
  expires_at timestamptz not null,
  responded_at timestamptz,
  created_at timestamptz not null default now(),
  check (from_member_id <> to_member_id)
);

create table public.oauth_tokens (
  member_id uuid not null references public.members (id) on delete cascade,
  provider text not null check (provider in ('google')),
  encrypted_tokens bytea not null,
  updated_at timestamptz not null default now(),
  primary key (member_id, provider)
);

create table public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members (id) on delete cascade,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  created_at timestamptz not null default now()
);

create index projects_member_id_idx on public.projects (member_id);
create index weekly_availability_member_id_idx on public.weekly_availability (member_id);
create index connections_user_created_idx on public.connections (user_id, created_at desc);
create index connections_other_user_idx on public.connections (other_user_id);
create index invites_to_status_idx on public.invites (to_member_id, status, expires_at);
create index invites_from_created_idx on public.invites (from_member_id, created_at desc);

create function public.is_blocked_with(target_member_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.blocks b
    where (b.member_id = (select auth.uid()) and b.blocked_id = target_member_id)
       or (b.blocked_id = (select auth.uid()) and b.member_id = target_member_id)
  );
$$;

revoke all on function public.is_blocked_with(uuid) from public, anon;
grant execute on function public.is_blocked_with(uuid) to authenticated;

create function public.respond_to_invite(invite_id uuid, answer text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if answer is null or answer not in ('accepted', 'declined') then
    raise exception 'Invalid invite response';
  end if;

  update public.invites
  set status = answer, responded_at = now()
  where id = invite_id
    and to_member_id = (select auth.uid())
    and status = 'pending'
    and expires_at > now()
    and not public.is_blocked_with(from_member_id);

  if not found then
    raise exception 'Invite is unavailable';
  end if;
end;
$$;

revoke all on function public.respond_to_invite(uuid, text) from public, anon;
grant execute on function public.respond_to_invite(uuid, text) to authenticated;

alter table public.members enable row level security;
alter table public.member_private enable row level security;
alter table public.presence enable row level security;
alter table public.projects enable row level security;
alter table public.weekly_availability enable row level security;
alter table public.connections enable row level security;
alter table public.blocks enable row level security;
alter table public.reports enable row level security;
alter table public.memberships enable row level security;
alter table public.invites enable row level security;
alter table public.oauth_tokens enable row level security;
alter table public.push_subscriptions enable row level security;

create policy "Members can read visible profiles"
  on public.members for select to authenticated
  using (
    (not profile_hidden or id = (select auth.uid()))
    and (id = (select auth.uid()) or not public.is_blocked_with(id))
  );

create policy "Members can create their profile"
  on public.members for insert to authenticated
  with check (id = (select auth.uid()));

create policy "Members can update their profile"
  on public.members for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

create policy "Members can read unblocked availability"
  on public.presence for select to authenticated
  using (
    member_id = (select auth.uid())
    or (
      not public.is_blocked_with(member_id)
      and exists (
        select 1 from public.members m
        where m.id = presence.member_id and not m.profile_hidden
      )
    )
  );

create policy "Members can create their availability"
  on public.presence for insert to authenticated
  with check (member_id = (select auth.uid()));

create policy "Members can update their availability"
  on public.presence for update to authenticated
  using (member_id = (select auth.uid()))
  with check (member_id = (select auth.uid()));

create policy "Members can read visible projects"
  on public.projects for select to authenticated
  using (
    member_id = (select auth.uid())
    or (
      not public.is_blocked_with(member_id)
      and exists (
        select 1 from public.members m
        where m.id = projects.member_id and not m.profile_hidden
      )
    )
  );

create policy "Members can manage their projects"
  on public.projects for all to authenticated
  using (member_id = (select auth.uid()))
  with check (member_id = (select auth.uid()));

create policy "Members can read visible weekly availability"
  on public.weekly_availability for select to authenticated
  using (
    member_id = (select auth.uid())
    or (
      not public.is_blocked_with(member_id)
      and exists (
        select 1 from public.members m
        where m.id = weekly_availability.member_id and not m.profile_hidden
      )
    )
  );

create policy "Members can manage their weekly availability"
  on public.weekly_availability for all to authenticated
  using (member_id = (select auth.uid()))
  with check (member_id = (select auth.uid()));

create policy "Members can read their connections"
  on public.connections for select to authenticated
  using (user_id = (select auth.uid()) or other_user_id = (select auth.uid()));

create policy "Members can create unblocked connections"
  on public.connections for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and not public.is_blocked_with(other_user_id)
  );

create policy "Members can update their connections"
  on public.connections for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "Members can manage their blocks"
  on public.blocks for all to authenticated
  using (member_id = (select auth.uid()))
  with check (member_id = (select auth.uid()));

create policy "Members can submit reports"
  on public.reports for insert to authenticated
  with check (reporter_id = (select auth.uid()));

create policy "Members can read their membership"
  on public.memberships for select to authenticated
  using (member_id = (select auth.uid()));

create policy "Invite participants can read invites"
  on public.invites for select to authenticated
  using (
    (from_member_id = (select auth.uid()) or to_member_id = (select auth.uid()))
    and not public.is_blocked_with(
      case when from_member_id = (select auth.uid()) then to_member_id else from_member_id end
    )
  );

create policy "Members can create pending invites"
  on public.invites for insert to authenticated
  with check (
    from_member_id = (select auth.uid())
    and status = 'pending'
    and responded_at is null
    and not public.is_blocked_with(to_member_id)
  );

revoke all on public.members, public.member_private, public.presence, public.projects,
  public.weekly_availability, public.connections, public.blocks, public.reports,
  public.memberships, public.invites, public.oauth_tokens, public.push_subscriptions
  from anon, authenticated;

grant select on public.members, public.presence, public.projects,
  public.weekly_availability, public.connections, public.invites, public.memberships
  to authenticated;
grant insert (id, name, avatar_url, headline, what_i_do, bio, city, country_code, timezone,
  interests, impact_areas, skills, loom_url, linkedin_url, instagram_url, website_url,
  jump_in_policy, profile_hidden) on public.members to authenticated;
grant update (name, avatar_url, headline, what_i_do, bio, city, country_code, timezone,
  interests, impact_areas, skills, loom_url, linkedin_url, instagram_url, website_url,
  jump_in_policy, profile_hidden) on public.members to authenticated;
grant insert (member_id, availability_status, open_until) on public.presence to authenticated;
grant update (availability_status, open_until) on public.presence to authenticated;
grant insert, update, delete on public.projects, public.weekly_availability to authenticated;
grant select, insert, delete on public.blocks to authenticated;
grant insert (reporter_id, member_id, reason, details) on public.reports to authenticated;
grant execute on function public.respond_to_invite(uuid, text) to authenticated;
