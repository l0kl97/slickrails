# Architektur

<!-- Modulkarte. Ziel: wenige tiefe Module (etwa 7-8): kleine Schnittstelle, viel Verhalten dahinter.
     Diese Kommentare loeschen, sobald die Tabelle ausgefuellt ist. -->

## Modulkarte

| Modul | Zweck | Oeffentliche Schnittstelle | Pfad | Darf abhaengen von |
|---|---|---|---|---|
| `billing` | Preise, Rechnungen, Zahlungsstatus | `billing/index.ts`: `createInvoice()`, `markPaid()` | `src/billing/` | `accounts` |
| `<modul>` | <ein Satz: was es besitzt> | <Einstiegspunkt / Exporte> | `<pfad>/` | <Module oder "keine"> |

## Regeln

- Ein anderes Modul nur ueber seine oeffentliche Schnittstelle benutzen, nie ueber sein Inneres.
- Tests sitzen an der Schnittstelle: Sie rufen auf, was andere Module aufrufen, keine privaten Helfer.
- Ein Modul, das Aufrufe nur durchreicht, bringt nichts: Im Kopf loeschen, und wenn nichts schwerer wird, zusammenlegen.
- Eine Aenderung, die eine hier nicht genannte Abhaengigkeit einfuehrt, aktualisiert diese Tabelle im selben PR.

## Siehe auch

- `docs/adr/` — Entscheidungen und warum sie fielen.
- `GLOSSARY.md` — die Begriffe dieser Codebasis.
