-- ============================================================
-- Yard — Brokerage Operations Platform
-- Supabase schema setup
-- Run this in the Supabase SQL Editor (Project → SQL → New query)
-- ============================================================

-- Extensions
create extension if not exists "pgcrypto";

-- ============================================================
-- 1. OPERATIONS TABLES
-- ============================================================

-- Asset categories
create table if not exists asset_categories (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  icon text,
  default_stale_days int default 90,
  created_at timestamptz default now()
);

-- Users (mirrors auth.users with role + profile)
create table if not exists agents (
  id uuid primary key references auth.users on delete cascade,
  full_name text not null,
  email text not null,
  phone text,
  avatar_url text,
  role text default 'agent' check (role in ('agent','admin','staff')),
  active boolean default true,
  created_at timestamptz default now()
);

-- Physical assets
create table if not exists assets (
  id uuid primary key default gen_random_uuid(),
  category_id uuid references asset_categories not null,
  identifier text unique not null,
  serial_number text,
  purchase_date date,
  purchase_cost numeric(10,2),
  notes text,
  status text default 'available' check (status in ('available','deployed','maintenance','retired','lost')),
  current_deployment_id uuid,
  created_at timestamptz default now()
);

-- Properties / listings
create table if not exists properties (
  id uuid primary key default gen_random_uuid(),
  address text not null,
  city text,
  state text,
  zip text,
  mls_number text,
  status text default 'active' check (status in ('active','pending','sold','expired','withdrawn')),
  closing_date date,
  listing_agent_id uuid references agents,
  lat numeric,
  lng numeric,
  created_at timestamptz default now()
);

-- Deployments
create table if not exists deployments (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid references assets not null,
  property_id uuid references properties,
  agent_id uuid references agents not null,
  checked_out_at timestamptz default now(),
  checked_out_by uuid references agents not null,
  checked_out_photo_url text,
  expected_return_date date,
  checked_in_at timestamptz,
  checked_in_by uuid references agents,
  checked_in_photo_url text,
  checked_in_condition text check (checked_in_condition in ('good','damaged','missing-parts')),
  notes text,
  is_active boolean default true
);

-- Activity log
create table if not exists activity_log (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid references assets,
  user_id uuid references agents,
  action text not null,
  details jsonb,
  created_at timestamptz default now()
);

-- ============================================================
-- 2. COMMS TABLES
-- ============================================================

-- Tags
create table if not exists tags (
  id uuid primary key default gen_random_uuid(),
  name text unique not null,
  color text default '#2D4A3E',
  created_at timestamptz default now()
);

-- Posts
create table if not exists posts (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  author_id uuid references agents not null,
  blocks jsonb not null default '[]'::jsonb,
  is_pinned boolean default false,
  pin_order int,
  published_at timestamptz,
  expires_at timestamptz,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

-- Post-tag join
create table if not exists post_tags (
  post_id uuid references posts on delete cascade,
  tag_id uuid references tags on delete cascade,
  primary key (post_id, tag_id)
);

-- Events
create table if not exists events (
  id uuid primary key default gen_random_uuid(),
  post_id uuid references posts on delete set null,
  title text not null,
  description text,
  starts_at timestamptz not null,
  ends_at timestamptz,
  location text,
  is_virtual boolean default false,
  meeting_url text,
  category text check (category in ('training','ce','office','social','deadline')),
  created_by uuid references agents,
  created_at timestamptz default now()
);

-- RSVPs
create table if not exists event_rsvps (
  event_id uuid references events on delete cascade,
  agent_id uuid references agents on delete cascade,
  status text default 'going' check (status in ('going','maybe','not_going')),
  responded_at timestamptz default now(),
  primary key (event_id, agent_id)
);

-- Read receipts
create table if not exists post_reads (
  post_id uuid references posts on delete cascade,
  agent_id uuid references agents on delete cascade,
  read_at timestamptz default now(),
  primary key (post_id, agent_id)
);

-- ============================================================
-- 3. INDEXES
-- ============================================================

create index if not exists idx_deployments_active on deployments (is_active) where is_active = true;
create index if not exists idx_deployments_asset on deployments (asset_id);
create index if not exists idx_deployments_property on deployments (property_id);
create index if not exists idx_assets_status on assets (status);
create index if not exists idx_properties_status on properties (status);
create index if not exists idx_posts_published on posts (published_at desc) where published_at is not null;
create index if not exists idx_posts_pinned on posts (is_pinned, pin_order) where is_pinned = true;
create index if not exists idx_events_starts on events (starts_at);
create index if not exists idx_activity_log_created on activity_log (created_at desc);

-- ============================================================
-- 4. TRIGGERS
-- ============================================================

-- updated_at on posts
create or replace function set_updated_at() returns trigger as $$
begin
  new.updated_at = now();
  return new;
end;
$$ language plpgsql;

drop trigger if exists posts_set_updated_at on posts;
create trigger posts_set_updated_at
before update on posts
for each row execute function set_updated_at();

-- Auto-create agent row on auth signup
create or replace function handle_new_user() returns trigger as $$
begin
  insert into agents (id, full_name, email)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)),
    new.email
  );
  return new;
end;
$$ language plpgsql security definer;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function handle_new_user();

-- ============================================================
-- 5. HELPER FUNCTIONS
-- ============================================================

-- Returns the role of the current auth user
create or replace function current_user_role() returns text as $$
  select role from agents where id = auth.uid();
$$ language sql stable security definer;

-- ============================================================
-- 6. ROW LEVEL SECURITY
-- ============================================================
-- v1 policy: any authenticated user can read everything.
-- Writes are restricted by role (admin/staff). Tighten later for multi-tenant.

alter table asset_categories enable row level security;
alter table agents enable row level security;
alter table assets enable row level security;
alter table properties enable row level security;
alter table deployments enable row level security;
alter table activity_log enable row level security;
alter table tags enable row level security;
alter table posts enable row level security;
alter table post_tags enable row level security;
alter table events enable row level security;
alter table event_rsvps enable row level security;
alter table post_reads enable row level security;

-- Read: authenticated users read all
create policy "auth read" on asset_categories for select to authenticated using (true);
create policy "auth read" on agents for select to authenticated using (true);
create policy "auth read" on assets for select to authenticated using (true);
create policy "auth read" on properties for select to authenticated using (true);
create policy "auth read" on deployments for select to authenticated using (true);
create policy "auth read" on activity_log for select to authenticated using (true);
create policy "auth read" on tags for select to authenticated using (true);
create policy "auth read posts" on posts for select to authenticated using (published_at is not null or author_id = auth.uid() or current_user_role() in ('admin','staff'));
create policy "auth read" on post_tags for select to authenticated using (true);
create policy "auth read" on events for select to authenticated using (true);
create policy "auth read" on event_rsvps for select to authenticated using (true);
create policy "auth read own" on post_reads for select to authenticated using (agent_id = auth.uid() or current_user_role() = 'admin');

-- Write: admin/staff for most, agent for own check-ins/RSVPs/reads
create policy "admin write" on asset_categories for all to authenticated using (current_user_role() in ('admin','staff')) with check (current_user_role() in ('admin','staff'));
create policy "admin write" on assets for all to authenticated using (current_user_role() in ('admin','staff')) with check (current_user_role() in ('admin','staff'));
create policy "admin write" on properties for all to authenticated using (current_user_role() in ('admin','staff')) with check (current_user_role() in ('admin','staff'));
create policy "admin write" on tags for all to authenticated using (current_user_role() = 'admin') with check (current_user_role() = 'admin');
create policy "admin write" on posts for all to authenticated using (current_user_role() in ('admin','staff') or author_id = auth.uid()) with check (current_user_role() in ('admin','staff'));
create policy "admin write" on post_tags for all to authenticated using (current_user_role() in ('admin','staff')) with check (current_user_role() in ('admin','staff'));
create policy "admin write" on events for all to authenticated using (current_user_role() in ('admin','staff')) with check (current_user_role() in ('admin','staff'));

-- Agents can manage their own deployments (check-in/out), profile, RSVPs, reads
create policy "agent self update" on agents for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
create policy "agent deployments" on deployments for all to authenticated using (true) with check (auth.uid() is not null);
create policy "agent rsvp" on event_rsvps for all to authenticated using (agent_id = auth.uid()) with check (agent_id = auth.uid());
create policy "agent read receipt" on post_reads for all to authenticated using (agent_id = auth.uid()) with check (agent_id = auth.uid());
create policy "agent activity" on activity_log for insert to authenticated with check (user_id = auth.uid());

-- ============================================================
-- 7. STORAGE BUCKETS (run after creating in dashboard)
-- ============================================================
-- Create two buckets via Dashboard → Storage:
--   1. "deployment-photos"  (private, authenticated read)
--   2. "post-media"         (public read, authenticated write)
--   3. "avatars"            (public read, authenticated write)
--
-- Then run these policies:

-- insert into storage.buckets (id, name, public) values
--   ('deployment-photos', 'deployment-photos', false),
--   ('post-media', 'post-media', true),
--   ('avatars', 'avatars', true)
-- on conflict do nothing;

-- ============================================================
-- 8. SEED DATA
-- ============================================================

insert into asset_categories (name, icon, default_stale_days) values
  ('For Sale Sign',        '🪧', 90),
  ('Sold Sign',            '✅', 14),
  ('Open House Sign',      '🏠', 2),
  ('Directional Sign',     '➡️', 2),
  ('Sign Post',            '📍', 180),
  ('Lockbox - Electronic', '🔐', 120),
  ('Lockbox - Mechanical', '🔒', 120),
  ('Open House Kit',       '🎒', 2),
  ('Staging Item',         '🪑', 90),
  ('Other',                '📦', 90)
on conflict (name) do nothing;

insert into tags (name, color) values
  ('Training',       '#2D4A3E'),
  ('Event',          '#C8704A'),
  ('Policy',         '#5B4636'),
  ('Market Update',  '#3A6B5C'),
  ('CE Reminder',    '#A0522D'),
  ('Office',         '#6B7280'),
  ('Social',         '#D4A574'),
  ('Important',      '#B53A3A')
on conflict (name) do nothing;

-- ============================================================
-- Done. Next:
--   1. Create the storage buckets in Dashboard → Storage
--   2. Go to Authentication → URL Configuration and add your Vercel URL
--   3. Grab Project URL + anon key for index.html
-- ============================================================
