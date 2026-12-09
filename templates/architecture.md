# Architecture

<!-- Module map. Aim for a few deep modules (about 7-8): a small interface with a lot of behavior behind it.
     Delete these comments once the table is filled in. -->

## Module map

| Module | Purpose | Public interface | Path | May depend on |
|---|---|---|---|---|
| `billing` | Prices, invoices, payment state | `billing/index.ts`: `createInvoice()`, `markPaid()` | `src/billing/` | `accounts` |
| `<module>` | <one sentence: what it owns> | <entry point / exports> | `<path>/` | <modules, or "none"> |

## Rules

- Reach another module only through its public interface, never through its internals.
- Tests sit at the interface: they call what other modules call, not private helpers.
- A module that only passes calls through to another adds nothing: delete it in your head, and if nothing gets harder, merge it.
- A change that adds a dependency not listed above updates this table in the same PR.

## See also

- `docs/adr/` — decisions and why they were made.
- `GLOSSARY.md` — the terms this codebase uses.
