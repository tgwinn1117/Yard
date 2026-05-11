# Yard — Brokerage Operations Platform

**Handoff document for Claude Code session.**
Stack and conventions mirror the CAI Card project for consistency.

> **Note on naming:** I'm leading with **Yard** in this doc because the product is no longer just a sign tracker. "Yard" works on two levels — the *sign yard* where brokerage assets live, and the *home yard* / hub where the brokerage's people gather. SignPost is too narrow now. Push back if you want a different name.

---

## 1. The Problem

A brokerage runs on two unsolved daily annoyances:

**Asset chaos.** Signs and lockboxes that are supposedly "lost" but are actually in agents' garages, still planted at closed listings, or sitting in a trunk somewhere. Most brokerages track this on a spreadsheet or not at all. The only real competitor (**Jistix**) is built for sign-installation companies running 1,000+ installs/month — overkill for a 10–30 agent office. SentriLock/Supra only track *access events* on their own electronic boxes; they don't tell you which physical box is where.

**Comms breakdown.** Brokers struggle to keep agents informed about trainings, CE deadlines, office events, policy changes, and market updates. Today that flow lives in:
- Group texts (chaotic, missed, can't search)
- Email blasts (ignored)
- A Slack/Teams nobody opens
- Bulletin board in an office most agents only visit twice a week

There's no place agents *already* open daily where the broker can reach them.

**The wedge.** Yard combines both: agents open the app to check out a sign or scan in a lockbox, and the first thing they see is the announcement feed. Gear use drives engagement; comms ride on top of it. Brokers get a single platform that handles operations *and* keeps everyone in the loop.

---

## 2. Naming Options

| Name        | Vibe                                          | Notes                                                  |
| ----------- | --------------------------------------------- | ------------------------------------------------------ |
| **Yard**    | Sign yard / home base — works on two levels   | Recommended. Punchy, brandable.                        |
| **HQ**      | Direct, broker's headquarters                 | Boring but clear.                                      |
| **Hub**     | Generic SaaS-y                                | Overused.                                              |
| **Bullpen** | The agent bullpen                             | Real-estate insider feel.                              |
| **SignPost** | Sign-only framing                            | Now too narrow for what we're building.                |

---

## 3. Tech Stack

- **Frontend:** Single `index.html` PWA — vanilla JS + Tailwind CDN
- **Backend:** Supabase (Postgres + Auth + Storage)
- **Hosting:** Vercel with GitHub auto-deploy
- **Maps:** Leaflet + OpenStreetMap (no API key, free)
- **QR codes:** `qrcode.js` for generation, `html5-qrcode` for scanning
- **PWA:** Service worker, installable to home screen

Mirrors CAI Card stack. No new patterns to learn.

---

## 4. Information Architecture

### Bottom Navigation (mirrors CAI Card pattern)

```
[ Feed ]  [ Gear ]  [ Inventory ]  [ More ]
```

- **Feed** (default landing) — announcements, events, trainings, pinned items
- **Gear** — what's currently checked out to me + quick scan to check in
- **Inventory** — full asset list (admin sees all, agents see available)
- **More** — Map view, Properties, Admin tools, Profile

Putting Feed first is intentional: it's the daily engagement driver. Gear interactions are occasional; comms are daily. Drop someone in the Feed and they'll absorb announcements while they're already in the app to deal with a sign.

---

## 5. Data Model

### Operations side (assets, deployments)

```sql
-- Asset categories
create table asset_categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,                  -- "For Sale Sign", "Lockbox - Electronic"
  icon text,
  default_stale_days int default 90,
  created_at timestamptz default now()
);

-- Physical assets
create table assets (
  id uuid primary key default gen_random_uuid(),
  category_id uuid references asset_categories not null,
  identifier text unique not null,      -- "SIGN-0142"
  serial_number text,
  purchase_date date,
  purchase_cost numeric(10,2),
  notes text,
  status text default 'available',      -- 'available', 'deployed', 'maintenance', 'retired', 'lost'
  current_deployment_id uuid,
  created_at timestamptz default now()
);

-- Users
create table agents (
  id uuid primary key references auth.users on delete cascade,
  full_name text not null,
  email text not null,
  phone text,
  avatar_url text,
  role text default 'agent',            -- 'agent', 'admin', 'staff'
  active boolean default true,
  created_at timestamptz default now()
);

-- Properties
create table properties (
  id uuid primary key default gen_random_uuid(),
  address text not null,
  city text,
  state text,
  zip text,
  mls_number text,
  status text default 'active',         -- 'active', 'pending', 'sold', 'expired', 'withdrawn'
  closing_date date,
  listing_agent_id uuid references agents,
  lat numeric,
  lng numeric,
  created_at timestamptz default now()
);

-- Deployments
create table deployments (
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
  checked_in_condition text,
  notes text,
  is_active boolean default true
);

-- Activity log
create table activity_log (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid references assets,
  user_id uuid references agents,
  action text not null,
  details jsonb,
  created_at timestamptz default now()
);
```

### Comms side (posts, events) — mirrors CAI Card structure

```sql
-- Tags (admin-editable, used for filtering feed)
create table tags (
  id uuid primary key default gen_random_uuid(),
  name text unique not null,            -- "Training", "Event", "Policy", "Market Update", "CE Reminder"
  color text,                            -- hex for UI badge
  created_at timestamptz default now()
);

-- Posts (the newsfeed unit — same block model as CAI Card)
create table posts (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  author_id uuid references agents not null,
  blocks jsonb not null,                 -- array of block objects (see below)
  is_pinned boolean default false,
  pin_order int,                         -- for pinned carousel ordering
  published_at timestamptz,              -- null = draft
  expires_at timestamptz,                -- auto-unpin after this date
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

-- Post-tag join table
create table post_tags (
  post_id uuid references posts on delete cascade,
  tag_id uuid references tags on delete cascade,
  primary key (post_id, tag_id)
);

-- Events (trainings, office events, deadlines)
create table events (
  id uuid primary key default gen_random_uuid(),
  post_id uuid references posts,         -- optional link to a post about this event
  title text not null,
  description text,
  starts_at timestamptz not null,
  ends_at timestamptz,
  location text,
  is_virtual boolean default false,
  meeting_url text,
  category text,                          -- 'training', 'ce', 'office', 'social', 'deadline'
  created_by uuid references agents,
  created_at timestamptz default now()
);

-- RSVPs (optional but useful for trainings)
create table event_rsvps (
  event_id uuid references events on delete cascade,
  agent_id uuid references agents on delete cascade,
  status text default 'going',            -- 'going', 'maybe', 'not_going'
  responded_at timestamptz default now(),
  primary key (event_id, agent_id)
);

-- Read receipts (optional but powerful — shows broker who saw what)
create table post_reads (
  post_id uuid references posts on delete cascade,
  agent_id uuid references agents on delete cascade,
  read_at timestamptz default now(),
  primary key (post_id, agent_id)
);
```

### Block-based post content (matches CAI Card)

`posts.blocks` is a JSONB array of block objects. Block types:

```json
[
  { "type": "header", "text": "CE Deadline Reminder" },
  { "type": "text", "text": "All agents must complete..." },
  { "type": "image", "url": "https://...", "caption": "..." },
  { "type": "gallery", "images": [{ "url": "...", "caption": "..." }] },
  { "type": "video", "url": "https://..." },
  { "type": "event", "event_id": "uuid" },
  { "type": "asset_link", "asset_id": "uuid" }
]
```

Reuse the editor pattern from CAI Card. The `event` and `asset_link` block types are new — they let posts deep-link into the operations side ("Sign-up sheet for Saturday's open house — here's the kit").

---

## 6. Killer Features

### 6.1 Photo-proof check-out / check-in
Required camera capture at both ends of every deployment. Stored in Supabase Storage. Settles "I returned that three weeks ago" disputes instantly.

### 6.2 Stale deployment flagging
Derived view based on `category.default_stale_days`. Pin color on map: green (< 30 days), yellow (30–90), red (> threshold). Dashboard surfaces stale assets red and front.

### 6.3 Map view
Leaflet map with all active deployments. Click pin → asset detail sheet.

### 6.4 QR code per asset
Generated on creation, scannable to jump straight into check-in/out for that asset. Printable QR sheet for sticking on physical inventory.

### 6.5 Pinned announcement carousel
Top of the Feed — same UX as CAI Card. Urgent items (CE deadline, office closure, market shift) get pinned with `expires_at` to auto-clear after the event. Carousel auto-rotates; tap to expand.

### 6.6 Events with RSVP
Trainings, CE classes, office events, social events. Calendar view + upcoming list. RSVP gives the broker headcount before they order food. CE/training events can deep-link a sign-up form or virtual meeting URL.

### 6.7 Read receipts (broker view only)
For important posts, the broker sees who's read it. Solves "I told everyone in an email" — now there's accountability. Agents don't see who has or hasn't read; only admins do.

### 6.8 Block-based post editor (lift from CAI Card)
Same editor: text, header, image, gallery, video — plus new `event` and `asset_link` block types unique to Yard.

---

## 7. MVP Screens

### Feed
1. **Feed (home)** — pinned carousel + chronological post list, filterable by tag
2. **Post Detail** — full post rendering, RSVP if event attached
3. **Post Editor** (admin/staff) — block-based, mirrors CAI Card
4. **Events Calendar** — month/week view + upcoming list
5. **Event Detail** — RSVP, location, meeting link if virtual

### Gear (operations)
6. **My Gear** — what's checked out to me, quick check-in
7. **Check-out flow** — scan QR or pick asset → property → photo → submit
8. **Check-in flow** — scan QR → photo → condition → submit
9. **Inventory** (admin: all; agent: available) — filter, search
10. **Asset Detail** — current deployment, full history, photos
11. **Map View** — all active deployments, color-coded by age
12. **Properties** — list/manage active listings

### Auth & Admin
13. **Login** — Supabase email + password
14. **Profile** — name, photo, phone, notification preferences
15. **Admin**
    - Manage assets (single + CSV bulk)
    - Manage agents (invite, role, deactivate)
    - Manage categories + stale thresholds
    - Manage tags
    - Print QR sheets
    - Read-receipt reports

---

## 8. Build Order

1. Supabase project, schema deploy, seed categories + tags
2. Auth flow + role-based routing
3. Bottom nav scaffold (Feed / Gear / Inventory / More)
4. **Comms first:** Feed list + post detail (read-only)
5. Post editor (block-based, reuse CAI Card patterns)
6. Pinned carousel
7. Events: list, detail, RSVP, calendar
8. **Operations:** Inventory list + asset detail (read-only)
9. Asset CRUD (admin)
10. Property CRUD + geocoding
11. Check-out / check-in flows (text-only first)
12. Photo capture + upload to Supabase Storage
13. My Gear screen
14. Map view
15. QR generation + scanning
16. Read receipts
17. PWA manifest + service worker
18. Deploy to Vercel
19. Dogfood at Collective & Co. for 2 weeks → iterate

**Why comms before ops in the build order:** comms is mostly content rendering (you have the CAI Card patterns to lift), so it ships fast. Ops requires more new logic (camera, geocoding, QR, map). Shipping comms first means you have something demoable to show brokers in week 1.

---

## 9. Post-MVP Backlog

- **Multi-tenant** with brokerage isolation + RLS
- **Push notifications** for pinned posts (huge win, complex on PWA — start with email)
- **MLS auto-sync** to flag stale signs on closed listings
- **Comments on posts** (or deliberately not, to keep it broadcast-only)
- **Direct messages** (probably never — that's Slack's job; stay focused)
- **Document library** (broker uploads of contract templates, etc.)
- **Battery alert tracking** for electronic lockboxes
- **Vendor accountability module** (rate stagers, photographers)
- **Inter-brokerage asset sharing pool** in same MLS
- **Reports** — asset value, loss rate per agent, post engagement
- **Public landing page** for sales

---

## 10. Open Questions

- **Photo storage cost:** Supabase free tier is 1GB. Compress aggressively client-side (1200px max, JPEG 0.7, target 100KB) or upgrade to Pro early.
- **Offline mode:** Don't build in v1. Add after a real complaint surfaces.
- **Comments on posts:** Slack/text threads kill broadcast clarity. Recommendation: omit, force conversations off-platform. Reconsider if agents specifically ask.
- **Push notifications:** PWA push is browser-dependent and unreliable. Use email digests for v1, add web push later.

---

## 11. Pricing (for later)

- **Free:** 1 brokerage, up to 50 assets, single admin user — for tiny teams
- **Pro:** $49/mo per brokerage, unlimited assets, up to 25 users, full comms platform
- **Team:** $129/mo, unlimited users, multi-office, exports, API

Higher than the original sign-tracker pricing because the comms platform justifies it. First paying customer within 90 days of dogfood.

---

**End of handoff. Drop this into Claude Code and start with section 8, step 1.**
