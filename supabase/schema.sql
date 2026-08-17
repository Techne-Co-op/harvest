-- Harvest Instrument · alpha DDL sketch (workstream W1 hardens this)
-- Append-only by policy: RLS grants INSERT and SELECT only; no UPDATE/DELETE
-- policies exist on any table. Corrections are new rows (FR-03, IX-04).

create schema if not exists harvest;

create table harvest.events (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  season_id uuid,
  steward_id uuid not null,
  created_at timestamptz not null default now()
);

create table harvest.sessions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references harvest.events(id),
  started_at timestamptz not null,
  title text
);

create table harvest.transcripts (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references harvest.sessions(id),
  source_uri text not null,
  hash text not null,               -- fixes provenance (NF-02)
  retention text not null default 'undecided'  -- D3 stays open
);

create table harvest.spans (
  id uuid primary key default gen_random_uuid(),
  transcript_id uuid not null references harvest.transcripts(id),
  t_start numeric not null,
  t_end numeric not null,
  speaker_raw text not null,
  body text not null
);

create table harvest.statements (
  id uuid primary key default gen_random_uuid(),
  span_id uuid not null references harvest.spans(id),
  layer text not null check (layer in ('occurrence','commitment','policy')),
  agent_ids uuid[] not null default '{}',
  resource_ids uuid[] not null default '{}',
  verb text,
  quantity numeric,
  tense text,
  status text not null default 'lead'
    check (status in ('lead','attested','superseded')),
  created_at timestamptz not null default now()
);
-- FR-04: machine writes may only create status='lead'; enforced by the
-- pipeline role's column-level constraint trigger (W1) — no config disables it.

create table harvest.fulfillments (
  id uuid primary key default gen_random_uuid(),
  promise_id uuid not null references harvest.statements(id),
  occurrence_id uuid not null references harvest.statements(id),
  status text not null default 'lead'
);

create table harvest.attestations (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null,          -- statement, merge, or fulfillment
  witness_id uuid not null,
  verdict text not null check (verdict in ('attest','correct','reject')),
  note text,
  created_at timestamptz not null default now()
);

create table harvest.agents_provisional (
  id uuid primary key default gen_random_uuid(),
  speaker_raw text not null,
  resolved_agent_id uuid              -- commons directory (IX-03)
);

-- D2 stays open: who may attest is a table, not a constant.
create table harvest.witness_roster (
  event_id uuid not null references harvest.events(id),
  witness_id uuid not null,
  primary key (event_id, witness_id)
);
