# Alpha build plan — Wave one: the logbook and the witness desk

The alpha is the smallest thing that honors the PRD's spine: transcripts in, leads out, human attestation, completeness reading. Proven on one ring-one gathering (a real Techne meeting transcript).

## Alpha scope (from HI-PRD-01)

In: FR-01..FR-05 (intake, extraction to three layers, append-only logbook, witness line, completeness), the witness desk (US-03), a minimal steward console (US-04 intake/monitor only), NF-02 provenance walk.

Out (later waves): the six windows beyond a raw logbook view, the chart, standing orders, the tending record, the reading room, ring two/three provisioning, natural-language and hotkey actionability (GUI-only is acceptable for alpha; the three-ways rule binds at feature-complete, not alpha).

## Architecture

- **Storage:** the commons Supabase Postgres. New tables in a `harvest` schema, append-only by RLS policy, conforming to the commons fact-row grammar (IX-01). DDL in `supabase/schema.sql`.
- **Pipeline:** Python (matching the existing `scripts/` idiom in techne.coop), stages SEGMENT → INTERROGATE → SORT → WRITE → PROPOSE as separately runnable scripts under `pipeline/`. Extraction via the Anthropic API (claude-fable-5 for interrogation, schema-validated JSON out; malformed output quarantined, never repaired).
- **Surfaces:** static HTML + Supabase JS client under `surfaces/`, in the estate's design-token idiom (v4), published via GitHub Pages like the rest of the estate. Witness desk first.

## Workstreams (parallelizable by sub-agents)

| # | Workstream | Deliverable | Depends on |
|---|---|---|---|
| W1 | Schema | `supabase/schema.sql`: events, sessions, transcripts, spans, statements, fulfillments, attestations, agents_provisional + append-only RLS policies + seed script | — |
| W2 | Segmenter | `pipeline/segment.py`: composed transcript → spans (speaker, t_start, t_end), deterministic, tested on a fixture transcript | W1 schema shapes |
| W3 | Extractor | `pipeline/interrogate.py` + `sort.py` + `write.py`: span → seven-questions extraction → layer assignment → statement rows (status=lead) with span provenance | W1, W2 |
| W4 | Witness desk | `surfaces/witness/`: list leads, walk lead → span → transcript, attest/correct/reject as append-only attestation rows | W1 |
| W5 | Completeness + steward view | attested/extracted ratio per event and per window; intake monitor | W1, W3, W4 |
| W6 | Probe harness | RLS probes in the P-08 style: no destructive write path exists, leads cannot be born attested, non-witness cannot attest | W1 |

W1 is the gate; W2/W4/W6 can run in parallel once the DDL is merged; W3 follows W2; W5 last. Each workstream is one branch, one PR, reviewed before merge — the ledger discipline of the main estate applies.

## Verification bar

Alpha is done when one real transcript has been run end to end: spans in the database, statements as leads, at least one human attestation recorded through the desk, completeness ratio displayed, and a reader can walk any statement back to the exact transcript passage (NF-02). Green CI on the probe harness (W6) is required, and is evidence only about what it checks.

## Staged decisions honored

D1 (name), D2 (witness eligibility), D3 (transcript retention) remain open for the member body. Alpha hard-codes nothing that forecloses them: witness eligibility is a config table, transcripts carry a retention flag, and the repo name is treated as provisional.
