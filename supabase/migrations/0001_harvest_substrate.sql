-- 0001_harvest_substrate.sql · Harvest Instrument W1
-- Conforms to the live CIS (see docs/CIS-RECON.md, read 2026-08-17):
-- attaches to public.gatherings / public.sessions / public.agents,
-- adopts the commons event grammar (occurred_at/recorded_at, dotted kind,
-- payload, corrects), reuses app_* helpers, and is append-only by policy
-- absence: no UPDATE or DELETE policy exists in this schema.

create schema if not exists harvest;

create type harvest.layer_kind as enum ('occurrence','commitment','policy');
create type harvest.statement_status as enum ('lead','attested','superseded');
create type harvest.verdict_kind as enum ('attest','correct','reject');
create type harvest.retention_kind as enum ('undecided','indefinite','season','destroy_on_instruction'); -- D3 open

-- One harvest run over one gathering (ring one: a Techne gathering).
create table harvest.harvests (
  id uuid primary key default gen_random_uuid(),
  gathering_id uuid not null references public.gatherings(id),
  steward_agent_id uuid not null references public.agents(id),
  season text,
  consent_recorded_at timestamptz,          -- NF-01: intake gate checks this
  created_at timestamptz not null default now()
);

create table harvest.transcripts (
  id uuid primary key default gen_random_uuid(),
  harvest_id uuid not null references harvest.harvests(id),
  session_id uuid not null references public.sessions(id),
  source_uri text not null,
  hash text not null,                       -- NF-02: fixes provenance to the tape
  retention harvest.retention_kind not null default 'undecided',
  created_at timestamptz not null default now()
);

create table harvest.spans (
  id uuid primary key default gen_random_uuid(),
  transcript_id uuid not null references harvest.transcripts(id),
  t_start numeric not null,
  t_end numeric not null,
  speaker_raw text not null,
  body text not null,
  opted_out boolean not null default false  -- NF-01/US-01: excluded from extraction and export
);

-- The logbook. Commons event grammar + harvest provenance (FR-03, IX-01).
create table harvest.statements (
  id uuid primary key default gen_random_uuid(),
  harvest_id uuid not null references harvest.harvests(id),
  span_id uuid not null references harvest.spans(id),
  occurred_at timestamptz not null,
  recorded_at timestamptz not null default now(),
  kind text not null check (kind ~ '^harvest\.(occurrence|commitment|policy)\.'),
  layer harvest.layer_kind not null,
  actor_agent_id uuid references public.agents(id),   -- resolved speaker
  speaker_provisional_id uuid,                        -- pre-resolution bridge
  agent_ids uuid[] not null default '{}',
  resource text,
  verb text,
  quantity numeric,
  tense text,
  payload jsonb,
  corrects uuid references harvest.statements(id),    -- commons correction pattern
  status harvest.statement_status not null default 'lead'
);

create table harvest.fulfillments (
  id uuid primary key default gen_random_uuid(),
  promise_id uuid not null references harvest.statements(id),
  occurrence_id uuid not null references harvest.statements(id),
  status harvest.statement_status not null default 'lead',
  created_at timestamptz not null default now()
);

-- The human hand (FR-04's counterpart). Append-only; the witnessing is auditable.
create table harvest.attestations (
  id uuid primary key default gen_random_uuid(),
  subject_id uuid not null,                 -- statement, fulfillment, or merge id
  subject_kind text not null check (subject_kind in ('statement','fulfillment','merge')),
  witness_agent_id uuid not null references public.agents(id),
  verdict harvest.verdict_kind not null,
  note text,
  created_at timestamptz not null default now()
);

create table harvest.agents_provisional (
  id uuid primary key default gen_random_uuid(),
  harvest_id uuid not null references harvest.harvests(id),
  speaker_raw text not null,
  resolved_agent_id uuid references public.agents(id) -- confirmed via attestation (IX-03)
);

-- D2 held open: witness eligibility is a roster, not a constant.
create table harvest.witness_roster (
  harvest_id uuid not null references harvest.harvests(id),
  witness_agent_id uuid not null references public.agents(id),
  primary key (harvest_id, witness_agent_id)
);

-- ---------------------------------------------------------------------------
-- RLS. Every table enabled; INSERT and SELECT policies only — the absence of
-- UPDATE/DELETE policies is the append-only rule (IX-04), matching public.events.
-- ---------------------------------------------------------------------------
alter table harvest.harvests            enable row level security;
alter table harvest.transcripts         enable row level security;
alter table harvest.spans               enable row level security;
alter table harvest.statements          enable row level security;
alter table harvest.fulfillments        enable row level security;
alter table harvest.attestations        enable row level security;
alter table harvest.agents_provisional  enable row level security;
alter table harvest.witness_roster      enable row level security;

-- Reads: members and overseers. (The map is for members.)
create policy harvests_member_read           on harvest.harvests           for select using (app_is_member() or app_is_overseer());
create policy transcripts_member_read        on harvest.transcripts        for select using (app_is_member() or app_is_overseer());
create policy spans_member_read              on harvest.spans              for select using (app_is_member() or app_is_overseer());
create policy statements_member_read         on harvest.statements         for select using (app_is_member() or app_is_overseer());
create policy fulfillments_member_read       on harvest.fulfillments       for select using (app_is_member() or app_is_overseer());
create policy attestations_member_read       on harvest.attestations       for select using (app_is_member() or app_is_overseer());
create policy agents_provisional_member_read on harvest.agents_provisional for select using (app_is_member() or app_is_overseer());
create policy witness_roster_member_read     on harvest.witness_roster     for select using (app_is_member() or app_is_overseer());

-- Steward writes: composing a harvest, its transcripts, its roster.
-- Membership predicate included deliberately (the P-08 gatherings_host_write
-- omission is the counterexample, not the pattern).
create policy harvests_steward_insert on harvest.harvests for insert
  with check (app_is_member() and steward_agent_id = app_agent_id()
              and (app_has_role('steward') or exists (
                    select 1 from public.gatherings g
                    where g.id = gathering_id and g.host_agent_id = app_agent_id())));
create policy transcripts_steward_insert on harvest.transcripts for insert
  with check (app_is_member() and exists (
                select 1 from harvest.harvests h
                where h.id = harvest_id and h.steward_agent_id = app_agent_id()
                      and h.consent_recorded_at is not null));   -- NF-01: no intake before consent
create policy witness_roster_steward_insert on harvest.witness_roster for insert
  with check (app_is_member() and exists (
                select 1 from harvest.harvests h
                where h.id = harvest_id and h.steward_agent_id = app_agent_id()));

-- Pipeline writes (FR-04): the machine hand may only create leads.
-- The pipeline authenticates as an agent of kind 'instrument'; its rows are
-- pinned to status 'lead' in WITH CHECK — no configuration reaches this rule.
create or replace function harvest.app_is_instrument()
returns boolean language sql stable security definer set search_path to 'public'
as $$ select exists (select 1 from agents a
                     where a.auth_user_id = auth.uid() and a.kind = 'instrument') $$;

create policy spans_pipeline_insert on harvest.spans for insert
  with check (harvest.app_is_instrument());
create policy statements_pipeline_insert on harvest.statements for insert
  with check (harvest.app_is_instrument() and status = 'lead');
create policy fulfillments_pipeline_insert on harvest.fulfillments for insert
  with check (harvest.app_is_instrument() and status = 'lead');
create policy agents_provisional_pipeline_insert on harvest.agents_provisional for insert
  with check (harvest.app_is_instrument() and resolved_agent_id is null);

-- Witness writes (US-03): attestation by rostered members only, in their own name.
create policy attestations_witness_insert on harvest.attestations for insert
  with check (app_is_member()
              and witness_agent_id = app_agent_id()
              and exists (select 1 from harvest.witness_roster r
                          join harvest.statements s on s.harvest_id = r.harvest_id
                          where r.witness_agent_id = app_agent_id()
                                and (s.id = subject_id or subject_kind <> 'statement')));

-- Hardening (FR-04 line two): attested statements are born only from the
-- attestation path. A statement row with status <> 'lead' may be inserted only
-- by a steward recording a supersession or by the materializer acting on an
-- attestation; both go through this definer function, never a direct write.
create or replace function harvest.promote_statement(p_statement uuid, p_attestation uuid)
returns uuid language plpgsql security definer set search_path to 'public','harvest'
as $$
declare v_new uuid;
begin
  if not exists (select 1 from harvest.attestations a
                 where a.id = p_attestation and a.subject_id = p_statement
                       and a.verdict = 'attest') then
    raise exception 'no attesting verdict for statement %', p_statement;
  end if;
  insert into harvest.statements
    (harvest_id, span_id, occurred_at, kind, layer, actor_agent_id,
     agent_ids, resource, verb, quantity, tense, payload, corrects, status)
  select harvest_id, span_id, occurred_at, kind, layer, actor_agent_id,
         agent_ids, resource, verb, quantity, tense, payload, id, 'attested'
  from harvest.statements where id = p_statement and status = 'lead'
  returning id into v_new;
  if v_new is null then
    raise exception 'statement % is not a lead', p_statement;
  end if;
  return v_new;
end $$;

-- FR-05: the completeness reading.
create or replace view harvest.completeness as
select h.id as harvest_id,
       count(*) filter (where s.status = 'lead')     as extracted_open,
       count(*) filter (where s.status = 'attested') as attested,
       count(*)                                      as total,
       round(count(*) filter (where s.status = 'attested')::numeric
             / greatest(count(*),1), 3)              as ratio
from harvest.harvests h
left join harvest.statements s on s.harvest_id = h.id
group by h.id;
