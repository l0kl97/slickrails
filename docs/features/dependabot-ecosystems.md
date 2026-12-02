# Dependabot only for the ecosystems a repo has

**Status:** active · **As of:** 2026-11-28 · **Built by:** Atlas with Claude Code (Linear SLI-129)

## The ask (plain language)
"`slickrails init` legt `.github/dependabot.yml` mit den Einträgen github-actions, npm und pip an. Das passiert auch
bei unbekanntem Stack („generic“) und in Repos ohne `package.json` bzw. Python-Abhängigkeiten. Die npm- und pip-Läufe
haben dann nichts zu prüfen, enden rot und erzeugen nur Rauschen im Actions-Tab." Seen in slickfab on 2026-11-24
(fixed there by hand). Wanted: npm only with a Node manifest or lockfile, pip only with a Python dependency file,
github-actions as soon as `.github/workflows/` has files, and a repo with the old file keeps it (the new one lands
next to it as `.slickrails-new`). Changed on 2026-11-28 (lead decision, comment in SLI-129): an *unedited* old file is
replaced by the fitting variant; only a file edited by hand stays and gets the `.slickrails-new`.

## Decisions
- One template per combination (`templates/dependabot/<ecosystems>.yml`; the full set stays
  `templates/dependabot.yml`) → the file still goes through `place()`, so the manifest's update path and the
  `.slickrails-new` rule apply unchanged. Rejected: assembling the file from fragments in a temp file — `place()`
  records the template's path in the manifest, a temp path would change on every run and break the update path.
- The variants and `templates/dependabot.yml` are one template family (`template_family` / `FAMILY_AWK` in
  `install.sh`): the manifest and the release hashes match a file against any member of the family. An unedited old
  file (full template from 1.4.0–1.6.0, or another variant after the repo gained or lost an ecosystem) is the kit's and
  is replaced; an edited one stays, gets `.slickrails-new` and is called "changed by you" (manifest) or "origin
  unknown" (no manifest). First built the other way (an unchanged old file got `.slickrails-new`, like a change of
  `--lang`); that left every upgrade from 1.4.0/1.5.0 with an open `.slickrails-new` for a file nobody had touched.
- Detection looks at the repo root only, because every entry uses `directory: "/"`. npm: `package.json`,
  `package-lock.json`, `npm-shrinkwrap.json`, `pnpm-lock.yaml`, `yarn.lock`, `bun.lockb`, `bun.lock`. pip:
  `requirements*.txt`, `requirements*.in`, `pyproject.toml`, `Pipfile`, `Pipfile.lock`, `uv.lock`, `poetry.lock`.
  Separate from `STACK` on purpose: a repo can be Node and Python at once.
- No ecosystem at all → no `dependabot.yml`. In practice github-actions is always there, since the installer places
  `security.yml` and `pr-size.yml` first.

## Where it lives
- `install.sh`, workflows section: `DEP_ECOS` detection and the `place` of the matching variant; `place()` and
  `template_family` above it for the family rule.
- `templates/dependabot.yml` (all three) and `templates/dependabot/*.yml` (the subsets).
- `tests/run.sh`: the `dep_case` block in the installer section, the "init again" cases after it, and the variant
  check next to the workflow YAML check.

## How to test it
1. `sh tests/run.sh` — the `installer: dependabot.yml — …` lines (workflows only, Node, Python, both, files below the
   root, Go), the "init again" lines (unedited old file replaced, edited old file kept as "changed by you"), the
   own-file line, the upgrade-from-v1.4.0/v1.5.0 lines and `dependabot templates: …` must pass.
2. By hand: `slickrails init` in an empty git repo → `.github/dependabot.yml` has only `github-actions`.

## Limits & open items
- Monorepos with `package.json` or Python files only in subdirectories get no npm/pip entry (the entries would need
  their own `directory`). Not covered by this change.
- Other ecosystems (Go modules, Cargo, Bundler, Maven/Gradle, Swift) are still not added to Dependabot.
- The variants repeat the blocks of the full template; the variant test checks names and YAML, not that the blocks are
  byte-equal to the full template.

## History
- 2026-11-27: created (SLI-129). Symptom: red npm and pip Dependabot runs in a repo without Node or Python (slickfab)
  → cause: one fixed template with all three ecosystems → fix: a variant per detected combination, placed via
  `place()`; tests red first.
- 2026-11-28: after the rebase on main (manifest and release hashes, SLI-184) 8 tests were red: upgrade from
  v1.4.0/v1.5.0 left `.github/dependabot.yml.slickrails-new`, and doctor/status counted it. Cause: `place()` matched
  manifest and release hashes only for the same template path; the old file came from `templates/dependabot.yml`,
  the new one from a variant, so it counted as "another template". Fix: the variants are one template family; an
  unedited file of any member is replaced, an edited one stays. Tests: the old-file case flipped, an edited old file
  added; red first.
- 2026-12-02: Composer (SLI-305, part 2): its entry goes behind the variant of the other ecosystems, in the PHP
  folder (`directory: "/laravel"`); the file is built by `install.sh` from `templates/dependabot/composer.yml` and
  recorded as the variant `actions-composer[-npm][-pip]`, so it stays in the template family and updates like the
  others. Only repos with PHP get it.
