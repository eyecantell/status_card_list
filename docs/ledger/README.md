# Technical Debt

Ledgerboard: 2

Known issues, compromises, and deferred work. Add an entry any time a problem is identified but not immediately fixed — no exceptions, however small (see `cadence.md` §2, the file `agent-cadence path cadence.md` prints). Every entry is written with `scripts/ledger.py` — `new`, `set`, `note`, `edit`, `archive`, `reopen`, `renumber` — never by hand (§2.12).

**This directory holds the ledger:** one `TD-NNN.md` per open entry, and `archive/` (made by the first archive) for the resolved ones. When an entry is fully resolved, `scripts/ledger.py archive TD-n` moves it there and replaces **Fix** with the resolution date plus a pointer to whichever doc/code now carries the lasting content. An entry that is only *partly* resolved stays open, with what shipped and what remains spelled out in its **Status**.

**What needs the person** (cadence.md §3.3) goes by the `Ledgerboard:` line above. With 4 it is on its entry here; with a lower number, on the board, `docs/user_attention/`.

The format is defined once in ShiftLead/ledgerboard's [`SPEC.md`](https://github.com/ShiftLead/ledgerboard/blob/main/SPEC.md); the `scripts/ledgerboard/` package reads it.

An ID is `TD-` plus a zero-padded three-digit number, assigned in order and never reused. Priority is a field, never part of the ID. A repo may give its entries a short name of its own in place of `TD` (`SL-<n>`): the person chooses it, and `scripts/ledger.py prefix SL` writes it into this file (cadence.md §2.2). `TD-n` here means an entry's ID whatever its prefix.

An entry's fields are the `**Name:** value` lines right under its heading, up to the first blank line (cadence.md §2). To add this repo's own fields, declare their values on one line here, e.g. `Fields: Owner = grinder | designer; Kind = build | design-first` — `scripts/ledger.py --list --owner grinder` and `--fields` then read them.

---

<!-- Entry template:

## TD-001: What is wrong (or wanted), in plain words a reader who has not seen the code can follow — the behaviour, not the function (cadence.md §2.3)

**Priority:** High | Medium | Low
**Type:** (optional) debt | feature — omit for debt; within a Priority, debt is picked first (cadence.md §2)
**Added:** YYYY-MM-DD
**Status:** Open
**Blocked by:** (optional) TD-NNN or <repo>#TD-NNN, … then decision (<who>), bare, with what they owe in an **Ask:** section, or at `Ledgerboard: 4` step (<who>), either one written by `ledger.py ask` or `step` — omit when nothing blocks it; pickable is derived (cadence.md §2)
**Part of:** (optional) TD-NNN — the one parent in this ledger (a design, for its builds); the parent waits on its open parts, so it never lists them in its Blocked by (cadence.md §2.4)
**Escaped from:** (optional, a defect only) what let it through: #<n> or <repo>#<n> (GitLab !<n>, <repo>!<n>), the pull request that brought it in; TD-NNN or <repo>#TD-NNN, the design, where the design was wrong; or unknown after one look — owed on every defect where `review-outcomes` is on, else only where a design's review should have caught it (cadence.md §2.13); after Part of, where `ledger.py fmt` keeps it

**Why:** what's wrong, how it was found, and the reasoning — future sessions need the why, not just the symptom.

**Location:** `path/to/file.py` (function/section) — a body section after the Why since ledgerboard v2.7, never a header field

**Fix:** concrete direction(s), and what would count as done.

**Related:** other TDs, PRs, decision docs.
-->
