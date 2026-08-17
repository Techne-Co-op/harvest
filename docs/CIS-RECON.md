# CIS schema reconnaissance for W1

Read from the live CIS (Supabase project `ujujwgopdwirebgcpekc`) via the Management API, 2026-08-17. Canonical DDL lives in the techne.coop repo as numbered migrations (`commons/im/0001_substrate.sql` … `commons/treasury/0019_…`, `supabase/migrations/0020_…`); harvest continues the same numbered-migration practice in this repo.

## What the commons already has

- **The fact table is `public.events`** — the REA logbook. Load-bearing columns: `id uuid`, `occurred_at` / `recorded_at timestamptz`, `actor_agent_id`, `kind text` (dotted, e.g. `membership.applied`, `gathering.*`), `agent_id`, `agreement_id`, `resource text`, `payload jsonb`, `prior jsonb`, **`corrects uuid`** (append-only correction pointer — corrections are new rows citing the row they supersede), `book book_kind`, `provenance provenance_kind (real|illustrative)`, `settlement settlement_kind (settled|anticipated|open)`, deltas and valuation columns.
- **Gatherings and sessions already exist**: `gatherings (id, title, host_agent_id, agreement_id, description, location, archived_at)` and `sessions (id, gathering_id, starts_at, ends_at)`. The PRD sketch's `harvest.events` / `harvest.sessions` would duplicate them.
- **Directory**: `agents (id, kind agent_kind (person|cooperative|program|partner|instrument), display_name, auth_user_id)`.
- **Role model**: `role_grants` with `appointment` enum `(director|secretary|treasurer|steward)`; helper functions `app_agent_id()`, `app_is_member()`, `app_is_applicant()`, `app_has_role(appointment)`, `app_is_officer()`, `app_is_overseer()` — all `SECURITY DEFINER`, `search_path` pinned (except `app_is_officer`/`app_is_overseer`, a known looseness).
- **An `export` schema** mirrors public tables as views — ring-three's NF-03 export path already has a house pattern.

## Conventions to conform to

- uuid PKs via `gen_random_uuid()`; `created_at timestamptz default now()`; snake_case; Postgres enum types over check constraints; policy names `table_scope_action` (e.g. `events_scoped_insert`).
- **Append-only is enforced by policy absence**: `events` has INSERT and SELECT policies only — no UPDATE/DELETE policy exists, so those verbs are denied by RLS default. Corrections travel through `corrects`.
- Insert scoping pattern (from `events_scoped_insert`): `actor_agent_id = app_agent_id() AND kind ~ '^(…)\.'` OR overseer.
- Known standing defect (P-08, unfixed): `gatherings_host_write` WITH CHECK omits `app_is_member()`. Do not copy that shape; harvest write policies must include the membership predicate.

## Consequences for W1 (design deltas from the PRD sketch)

1. **Drop `harvest.events` and `harvest.sessions`.** A harvest attaches to the existing `gatherings` and `sessions` tables (this also satisfies IX-03's directory intent for the event anchor). `harvest.harvests` carries harvest-specific state (steward, season) keyed to a gathering.
2. **`harvest.statements` adopts the commons event grammar** where it intersects: `occurred_at`/`recorded_at`, `actor_agent_id` (the speaker, once resolved), `kind` dotted as `harvest.<layer>`, `payload jsonb`, `corrects uuid` for supersession — plus harvest provenance columns (`span_id`, extraction metadata). `status` (lead|attested|superseded) is the harvest-specific column; supersession additionally sets `corrects`.
3. **Speakers resolve against `public.agents`**; `agents_provisional` bridges `speaker_raw` → `agents.id`, and confirmed new people are inserted as `agents(kind='person')` through the normal path.
4. **RLS**: reuse `app_is_member()`, `app_has_role('steward')`, `app_agent_id()`. Pipeline writes run as a dedicated service role that can insert only `status='lead'` rows (FR-04, enforced by WITH CHECK, not by trigger alone). Attestation insert requires the witness to be on the event's roster AND a member. No UPDATE/DELETE policies anywhere in the schema.
5. **Migrations numbered** continuing this repo's own sequence starting at `0001_harvest_substrate.sql`, applied to the same Supabase project.
