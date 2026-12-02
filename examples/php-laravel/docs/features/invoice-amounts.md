# Amounts as people type them (Amount::toCents)

**Status:** active · **As of:** 2026-12-02 · **Built by:** the invoicing app's developer with Claude Code

## The ask (plain language)
"In the invoice form people type amounts the way they write them: 12,50 €, 1.234,56 or sometimes 12.50. Store
cents. If someone types something that is no amount, say what a valid one looks like instead of saving zero."

## Decisions
- **German first, a dot as decimal sign tolerated.** `12,50`, `1.234,56` (dots group thousands) and `12.50` (one
  dot with one or two digits after it) are read; `€`, `EUR` and spaces are ignored. Rejected: guessing by locale
  (the form has none) and `1,234.56` (English thousands commas: too easy to misread next to German input).
- **Cents as an integer.** No floats anywhere: 0.1 + 0.2 is not 0.3, and an invoice must add up.
- **Errors say what is valid.** `InvalidArgumentException` with examples in the message; the form shows it as it is.
- **Range 0,01 € to 1.000.000,00 €.** Zero and more than a million are typing mistakes on an invoice line.

## Where it lives
- `laravel/app/Support/Amount.php`: `Amount::toCents($text)` and `Amount::MAX_CENTS`
- `laravel/tests/Unit/AmountTest.php`: amounts as typed, the limit, refusals
- The app lives in `laravel/`, as many Laravel repos keep it: slickrails runs its checks there
  (`(cd laravel && …)` in `.slickrails/config.sh`) and its CI finds the folder itself.

## How to test it
1. `cd laravel && composer install`, then `php vendor/bin/phpunit` (the pre-push hook runs the same through
   `.slickrails/php-check.sh`, which says so when php, composer or `vendor/` is missing).
2. By hand: `php -r 'require "vendor/autoload.php"; echo App\Support\Amount::toCents("1.234,56 €");'` in `laravel/`
   prints `123456`.

## Limits & open items
- Euro only, no other currencies or negative amounts (credit notes are a separate form).
- The messages are English; the form has no translation for them yet.

## History
- 2026-12-02: created.
- 2026-12-02: `1.234` was stored as 1,23 € → the dot was always read as a decimal sign → a dot followed by
  groups of three digits is a thousands dot; repro case `1.234` in `typed()` first.
