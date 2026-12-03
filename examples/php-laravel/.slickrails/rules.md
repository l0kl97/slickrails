# Project review rules (.slickrails/rules.md)

Project-specific focus areas for reviews (locally via /code-review and
on PRs via claude-review.yml). Keep it short — only what goes beyond
the standard. Examples:

- No `node:` imports in client code (it runs in the browser!).
- All DB access goes through the repository layer, never directly in handlers.

Default rules (apply until deliberately removed here):

- Every external call (HTTP, DB, queue) has a timeout + error handling + logging.
- Don't introduce deprecated APIs; replace existing ones when touching them.
- New inputs (API, forms) are validated before being processed.

<!-- Add project-specific rules below: -->

<!-- slickrails:php -->
PHP rules (added by slickrails init because this repo has PHP):

- No new entries in the PHPStan baseline (`phpstan-baseline.neon`) to hide new errors: fix the error. A smaller
  baseline is welcome. (The pre-commit hook blocks a baseline that grows.)
- Blade: `{!! … !!}` prints without escaping. With user data (request input, model fields users can edit) it is a
  finding (XSS): use `{{ … }}`, or escape/sanitize first and say why in a comment.
