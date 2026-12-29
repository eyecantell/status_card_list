---
name: attention
description: What needs my attention? — what waits on the person in this repo in full, due first, from its ledger's entries where the ledger declares Ledgerboard 4 and else from its attention board and ledger, and one line per other registered repo (its open and due counts). Pass "all" for every repo in full, or a repo's name for that one. Pass "fetch" to also compare each board against its origin (pushed cross-machine state). Pass "remote" for the everything view — fetch plus GitHub discovery, and GitLab's for hosts remote_repos.txt names (agent-cadence#TD-110), of boards in repos not present on this machine.
---

# Attention — machine-wide report

Read [`docs/procedures/attention.md`](../../../docs/procedures/attention.md) — in a repo that pins agent-cadence, the file `agent-cadence path procedures/attention.md` prints — and follow it; the whole procedure lives there,
where an agent in any tool can run it (agent-cadence#TD-093); this file holds no rule of its own. An argument of `all` or a repo's name picks which repos are shown in full, `fetch` or `remote` that form of the report, and they combine; none means this repo, plain.
