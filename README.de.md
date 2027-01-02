<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/header.png">
  <source media="(prefers-color-scheme: light)" srcset="assets/header-light.png">
  <img src="assets/header.png" alt="slickrails: Guardrails für AI-gebaute Codebasen" width="100%">
</picture>

<p align="center">
  <a href="assets/slickrails-trailer.mp4"><img src="assets/slickrails-trailer.jpg" alt="slickrails-Trailer: dein AI-Agent sagt, er ist fertig, slickrails prüft" width="100%"></a>
  <br><sub><a href="assets/slickrails-trailer.mp4">▶ Trailer ansehen (20 s)</a></sub>
</p>

> English (primary): [README.md](README.md) · Deutsches Regelwerk: [SLICKRAILS.de.md](SLICKRAILS.de.md)

**Guardrails für AI-gebaute Codebasen.** Heute kann jeder im Team bauen;
slickrails macht es sicher, das Gebaute auszuliefern. Ein Befehl zieht
einen verbindlichen Engineering-Standard in jedes Repo: Git-Hooks,
GitHub Actions, Branch Protection, AI-Review und eine Doku-Ebene, die das
*Warum* hinter AI-generiertem Code festhält, damit ein Dev zwei Monate
später nicht vor einem Zwei-Zeilen-Commit sitzt und rätselt.

Kein Daemon, kein Cloud-Account, keine Telemetrie. Nur lesbares
POSIX-Shell und YAML.

## Das Problem

<p align="center">
  <img src="assets/motion/out/chaos-to-rails.gif" alt="Wirre Linien rasten auf drei grüne Schienen ein; ein Punkt passiert die Stationen Hooks, Tests und Review." width="100%">
</p>

AI-Coding-Tools haben alle zu Buildern gemacht, auch Leute, die nie
Software geschrieben haben. Genau darum geht es. Aber daraus entsteht
ein Fehler, den kein Linter findet: Absicht, Entscheidungen und Testweg
eines Features stehen in einem Chat-Verlauf, der morgen weg ist. Dazu
kommen die klassischen Fallen von AI-Code (unsichere Defaults, Tests
nur für den Normalfall, PRs mit 2.000 Zeilen, die niemand prüfen kann,
Code, der so tut, als liefe er im Vakuum). Heraus kommt schneller Code,
den keiner mehr versteht.

slickrails fängt die mechanischen Fehler mit deterministischen Hooks,
die sich nicht überreden lassen. Die Urteilsfragen gehen an frische
AI-Reviewer ohne Autoren-Bias.

## Schnellstart

```sh
# Eine Zeile: installiert das Kit nach ~/.slickrails und legt `slickrails` in den PATH
curl -fsSL https://raw.githubusercontent.com/l0kl97/slickrails/main/bootstrap.sh | sh

cd dein-projekt
slickrails init --lang de            # deutsche Doku-Templates
```

<p align="center">
  <img src="demo/slickrails-demo.gif" alt="Demo: Secret-Commit geblockt, Push mit roten Tests geblockt, nach dem Fix geht der Push grün raus" width="100%">
</p>

Ohne `curl | sh`: Repo klonen und `sh slickrails/install.sh` im Projekt
ausführen, gleiches Ergebnis. Ein npm-Wrapper und eine Homebrew-Formel
liegen im Repo, sind aber noch nicht veröffentlicht.

Der Installer erkennt den Stack (Node/TypeScript mit npm, pnpm, yarn
oder bun, Python, Swift, Go, Rust, Ruby, JVM, PHP/Laravel), auch mehrere
in einem Repo und Code eine Ordnerebene tiefer (siehe
[Monorepos](#bestehende-repos)), ist idempotent und
**überschreibt nie bestehende Dateien**: abweichende Versionen landen
als `*.slickrails-new` daneben.
[docs/guides/stacks.md](docs/guides/stacks.md) listet, was jeder Stack
bekommt. Zum Ansehen vor dem Install: [examples/](examples/README.md)
hat drei kleine Repos, eingerichtet mit dem Kit, jedes mit einem
ausgefüllten Dossier.

## Nach init

`init` endet mit einer nummerierten Liste nächster Schritte. Sie nennt
nur die Schritte, die für dieses Repo und diesen Rechner gelten. Der
Reihe nach:

1. **`.slickrails/config.sh` prüfen.** Diese Befehle führen Hooks und CI
   aus. Stimmen sie für dieses Repo?
2. **gitleaks installieren** (`brew install gitleaks`), wenn es fehlt.
   Ohne gitleaks kennt der pre-commit-Hook nur wenige Schlüsselformate
   (OpenAI, AWS, GitHub, Slack, Google, private Schlüssel). Andere
   Tokens, Passwörter und Connection-Strings werden unbemerkt committet.
3. **Den slickrails-Block in `CLAUDE.md` und `AGENTS.md` lesen**
   (zwischen `slickrails:start` und `slickrails:end`). Nach diesen Regeln
   arbeiten deine Coding-Agenten. Projektspezifische Review-Punkte
   gehören in `.slickrails/rules.md`.
4. **Committen.** Der erste Commit ist groß, deshalb verlangt der
   commit-msg-Hook einen Body. `init` druckt einen Befehl, der so, wie er
   dasteht, durchgeht.
5. **main auf GitHub schützen**, nach dem ersten Push:
   `slickrails protect`. Das braucht `gh` (`gh auth login`); fehlt es,
   sagt `init`, wie du es installierst. Danach geht jede Änderung über
   einen Pull Request mit grünen Checks. Steht in der Liste, wenn
   `origin` auf GitHub liegt.
6. **Agent-Hooks einmal freigeben.** Claude Code fragt, bevor es neue
   Projekt-Hooks ausführt; in Codex prüfst du sie mit `/hooks`. Lehnst
   du ab, bleiben sie aus: kein Stop-Gate (die Checks, bevor ein Agent
   seinen Zug beendet) und kein Bash-Guard (er stoppt `--no-verify` und
   destruktive Befehle). Git-Hooks und CI laufen trotzdem.
7. **Frische Clones.** `core.hooksPath` gilt nur pro Clone; git kopiert
   die Einstellung nicht. Der erste Tool-Aufruf eines Agenten in einem
   frischen Clone schaltet die Hooks ein. Ein Mensch führt einmal
   `git config core.hooksPath .githooks` aus.

Zwischen Schritt 5 und 6 bietet dieselbe Liste optionale Schritte an: das AI-Review zusätzlich
auf GitHub (`slickrails github-review`, siehe
[Voraussetzungen](#voraussetzungen)), den Status-Line-Mod und slickfab
(siehe [slickrails + slickfab](#slickrails--slickfab)). Gehört
`core.hooksPath` einem anderen Hook-Manager wie Husky, endet `init` mit
einem Block, der sagt, dass die slickrails-Hooks NICHT aktiv sind und
wie du sie verkettest (siehe [Bestehende Repos](#bestehende-repos)).

`slickrails doctor` prüft die Umgebung und, in einem Repo, ob die Hooks
wirklich verdrahtet sind und auf eine Probe richtig antworten (der Guard
muss `--no-verify` blockieren, pre-commit einen Test-Schlüssel). Er
warnt auch, wenn `.githooks/` oder `.slickrails/config.sh` vom
Default-Branch abweichen, etwa nach dem Auschecken eines fremden PRs
(siehe `SECURITY.md`).
`slickrails status` zeigt alles auf einem Bildschirm: Zustand, Checks,
je Stack, ob Agenten hier testen, typprüfen und starten können, Reviewer, offene Regeln, Dossiers, mit `--github` auch die letzte CI und
Branch Protection. Vor seinen nächsten Schritten zeigt `init` dieselbe Selbstprüfung je Stack:
`ok`, `not runnable` (mit Grund und Abhilfe), `not set up` oder
`missing`. Sie schaut nur auf Dateien und den PATH; ausgeführt wird
nichts.

Hooks, die eine App startet (Claude Code aus einem Launcher, Codex,
GitHub Desktop), bekommen den PATH deines Shell-Profils nicht. Sie
bauen ihn selbst über `.slickrails/env.sh`: bekannte Tool-Ordner (pnpm,
nvm, volta, mise) und den PATH der Login-Shell, dazu
`SLICKRAILS_EXTRA_PATH` in `config.sh` für alles andere. `doctor` sagt
je Check, ob ein Hook sein Werkzeug finden würde.

## Was du bekommst

| Ebene | Mechanismus | Fängt |
|---|---|---|
| Commit | `pre-commit`-Hook | Secrets, `.env`-Dateien |
| Commit | `commit-msg`-Hook | große Commits ohne Body mit Warum und Was |
| Push | `pre-push`-Hook | roter Typecheck oder rote Tests, die den Rechner verlassen |
| AI-Session | Stop-Hook für Claude Code und Codex CLI (+ Bash-Guard) | Sessions, die „fertig“ melden, während Checks rot sind; Umgehungen mit `--no-verify` |
| PR | CI-Workflow (pro Stack) | ein fehlendes oder leeres Guardrail-Setup; dieselben Typechecks und Tests wie die Hooks (`.slickrails/config.sh`), dazu Lint und Build, wo der Stack sie hat |
| PR | Playwright-Smoke-Workflow | Fehler, die nur im Browser auftreten und Unit-Tests nicht sehen |
| PR | Security-Workflow | geleakte Secrets in der Historie, verwundbare Abhängigkeiten |
| PR | `pr-size.yml` | AI-Mega-PRs mit 2.000 Zeilen, die niemand prüfen kann |
| Push | lokales AI-Review mit deinem eigenen `claude`- oder `codex`-CLI, **der Standard**: dein Abo, kein API-Key, keine GitHub-App, keine Actions-Minuten (an, wenn das Setup eins findet) | Logikfehler, Injection, Races, Tests nur für den Normalfall im ausgehenden Diff |
| PR (opt-in) | `claude-review.yml` über `slickrails github-review`: dasselbe Review serverseitig, für Teams, die es auch auf GitHub wollen | dasselbe, auf jedem PR; beginnt mit einem Walkthrough, Befunde nach Risiko sortiert. Beratend: es kommentiert, blockiert aber keinen Merge |
| Push (opt-in) | lokales Gate: `git push gate <branch>` | der gepushte Commit wird in einem Wegwerf-Worktree geprüft und nur bei Grün weitergereicht |
| PR (opt-in) | Security-Review-Action von Anthropic | tiefe semantische Sicherheitsanalyse, Kommentare pro Zeile (nur vertrauenswürdige PRs) |
| Merge | `slickrails protect` | direkte Pushes auf main (jede Änderung über einen PR mit grünen Checks; optional Review durch Code-Owner) |
| Nach dem Merge | `post-merge`-Hook | Code, der ohne Dossier oder Changelog-Eintrag landet |
| Für immer | Feature-Dossiers (`docs/features/`) | „keiner weiß mehr, warum es das gibt“ |

### Was im Repo landet

| Datei in deinem Repo | Zweck |
|---|---|
| `.slickrails/SLICKRAILS.md` | Das Regelwerk (Kopie des Standards) |
| `.slickrails/STATUS.md` | Welche Regeln greifen, welche nicht (Regel 10) |
| `.slickrails/config.sh` | Die Checks für Hooks und CI (pro Stack erkannt, gehört dir) |
| `.slickrails/env.sh` | Der PATH der Hooks: findet Werkzeuge, die einem von einer App gestarteten Hook fehlen würden |
| `.slickrails/rules.md` | Projektspezifische Review-Schwerpunkte |
| `.slickrails/review-learnings.md` | Team-Präferenzen, die jedes AI-Review beachtet |
| `.slickrails/session-check.sh` | Stop-Hook-Skript: blockt, solange Checks rot sind, lässt nach 3 Blocks laut los |
| `.slickrails/bash-guard.sh` | PreToolUse-Guard: blockiert `--no-verify`/`SLICKRAILS_SKIP=`, Schreibzugriffe auf die Guardrail-Dateien und destruktive Befehle (`git reset --hard`, Force-Push, `rm -rf ~`, DB-Reset) |
| `.slickrails/dep-check.sh` | Paket-Check des Guards: blockiert ein Paket, das jünger als 30 Tage ist und kaum genutzt wird; ein Name, den es auf npm/PyPI/Packagist nicht gibt, wird nur gemeldet (Slopsquatting) |
| `.slickrails/ai-review.sh` | Lokales AI-Review vor jedem Push mit deinem `claude`- oder `codex`-CLI (kein API-Key, kein Daemon; an, wenn der Installer eins findet) |
| `.slickrails/setup-check.sh` | Läuft in der CI: rot, wenn Hooks, Checks oder Agent-Hooks fehlen oder leer sind |
| `.slickrails/manifest` | Was der Installer abgelegt hat; damit ersetzt ein späteres `slickrails init` Dateien, die niemand bearbeitet hat |
| `.claude/settings.json` | Stop-Hook und Bash-Guard für Claude Code (Durchsetzung, nicht nur Anweisung) |
| `.codex/hooks.json` | Dasselbe für das Codex-CLI; neue Projekt-Hooks müssen in Codex einmal geprüft werden (`/hooks`) |
| `.githooks/pre-commit` | Secrets-Scan, `.env`-Block, optional Lint |
| `.githooks/commit-msg` | Body mit Warum und Was ab etwa 30 geänderten Zeilen (Lockfiles, Snapshots, minifizierte Dateien und Source Maps zählen nicht; `COMMIT_BODY_MIN` stellt die Schwelle ein) |
| `.githooks/pre-push` | Typecheck und Tests vor jedem Push, geprüft wird, was gepusht wird |
| `.githooks/post-merge` | Erinnert nach dem Merge an Dossier und Changelog |
| `docs/features/` | Feature-Dossiers: Auftrag, Entscheidungen, Testweg, Bugfix-Historie |
| `.github/PULL_REQUEST_TEMPLATE.md` | PR-Vorlage: Warum / Was / Wie getestet / Risiken |
| `.github/workflows/ci.yml` | Setup-Check, dieselben Checks wie die Hooks (`.slickrails/config.sh`), dazu Lint und Build, wo der Stack sie hat; zusammengesetzt aus den Bausteinen des Kits, eine Datei für einen Stack oder mehrere |
| `.github/workflows/smoke.yml` | Playwright-Smoke-Tests im Browser (wenn Playwright da ist) |
| `.github/workflows/security.yml` | gitleaks (die CLI, über jeden Commit des PR, ohne Lizenz) und Audit des Stacks (npm, pnpm, pip, Go, Rust, Ruby); PHP-Repos bekommen `security-php.yml` mit `composer audit` |
| `.github/workflows/pr-size.yml` | PR-Größen-Wache: mehr als etwa 800 Zeilen seit der Merge-Base blocken (Label `size-ok` als Ausnahme) |
| `.github/CODEOWNERS` | Vorlage für sensible Pfade, ganz auskommentiert; greift mit `CODEOWNER_REVIEWS=1 slickrails protect` |
| `.github/dependabot.yml` | Wöchentliche Dependency-Updates (nur für die Ökosysteme, die im Repo sind) |
| `.github/workflows/claude-review.yml` | Optional (`slickrails github-review`): dasselbe AI-Review serverseitig auf jedem PR |
| `CLAUDE.md` + `AGENTS.md` (Block) | Verbindliche Regeln für jede AI-Session im Repo |

### Claude Code und Codex CLI, gleich stark

<p align="center">
  <img src="assets/motion/out/agent-cant-finish-red.gif" alt="Claude Code und Codex CLI nebeneinander: beide melden fertig, der Stop-Hook blockiert wegen roter Tests, beide beheben es, dann darf die Session enden." width="100%">
</p>

`slickrails init` verdrahtet dasselbe Stop-Gate und denselben Bash-Guard
in beide Agenten (`--agent claude|codex|both`, Standard beide):
`.claude/settings.json` und `.codex/hooks.json` rufen dieselben Skripte.

- **Stop-Gate.** Die Session endet nicht, solange die Checks rot sind.
  Es prüft auch committete, aber nicht gepushte Arbeit, läuft unter
  einer eigenen Frist, wertet einen Absturz als rot und lässt eine
  Session nach drei Blocks am unveränderten Zustand gehen, laut. Einen
  Stand, den es grün gesehen hat, prüft weder das Gate noch `pre-push`
  ein zweites Mal.
- **Bash-Guard.** Schaltet in einem frischen Clone die Git-Hooks ein
  (git klont diese Einstellung nie). Blockiert in den Shell-Befehlen
  eines Agenten `--no-verify`, `git commit -n`, `SLICKRAILS_SKIP=` und
  das Abschalten der Hooks über `core.hooksPath`, dazu Schreibzugriffe
  auf die Guardrail-Dateien selbst (Hook-Skripte, `config.sh`,
  `.githooks/`, Hook-Einstellungen der Agenten), auch über die
  Edit-Werkzeuge von Claude Code und über git selbst (`--output`, ein
  Checkout oder Restore aus einer anderen Revision). Eine schlichte Form
  für das Review eines fremden PRs geht durch: `git -c
  core.hooksPath=/dev/null` mit fetch, checkout und anderen lesenden
  Unterbefehlen, nur einfachen Wörtern und `https://`-URLs (lesende Unterbefehle auch mit einem `-C <einfacher Pfad>`; siehe
  `SECURITY.md`). Er stoppt Befehle, die Arbeit oder
  Daten zerstören: `git reset --hard`, `git clean -f`,
  `git push --force`, einen Force-Push auf main, das Verwerfen aller
  Änderungen, `rm -r` auf `/ ~ . .git`, Datenbank-Resets und
  `DROP`/`TRUNCATE`. Der Ausweg gehört dem Menschen:
  `SLICKRAILS_ALLOW_BYPASS=1` / `SLICKRAILS_ALLOW_DESTRUCTIVE=1` in der
  Hook-Umgebung, oder du führst den Befehl selbst aus (`! <befehl>`).
- **Paket-Check.** Bevor ein Agent ein Paket per Name installiert (npm,
  pnpm, yarn, bun, pip, uv, poetry, composer), fragt der Guard die Registry: Ein
  Paket, das jünger als 30 Tage ist und kaum genutzt wird, wird
  blockiert (ein erfundener Name, den jemand registriert hat, ist der
  Weg, auf dem Slopsquatting reinkommt); ein Name, den es gar nicht
  gibt, wird gemeldet. Workspace-Pakete bleiben unberührt. Eine private
  Registry oder ein Mirror wird am Host erkannt, wenn sie in der
  `.npmrc` des Ordners oder des Home-Ordners steht oder in
  `~/.config/pip/pip.conf`, `~/.pip/pip.conf` oder `/etc/pip.conf`;
  Paketnamen dafür gehen von dort nicht an die öffentliche Registry.
  Einstellungsdateien an anderen Orten (darunter pips eigener Ordner
  unter macOS und der einer virtuellen Umgebung) und andere Wege, eine
  Registry zu setzen, werden noch nicht vollständig beachtet; dort kann
  ein privater Paketname weiter bei der öffentlichen Registry ankommen.
  Ohne Netz lässt er durch, und
  `SLICKRAILS_ALLOW_NEW_DEPS=1` ist der Ausweg des Menschen.

Optional: `slickrails init --with-architecture` kopiert zusätzlich eine Modulkarten-Vorlage nach `ARCHITECTURE.md`
(wenige tiefe Module, ihre Schnittstellen und erlaubten Abhängigkeiten; überschreibt nie eine vorhandene Datei). Ohne den Flag empfiehlt init sie nur.

Optional die Grenzprüfung: `CHECK_ARCH` in `.slickrails/config.sh` setzen, dann erzwingen pre-push und CI deine Modulkarte.
`slickrails status` schlägt ein Werkzeug für deinen Stack vor (dependency-cruiser, deptrac oder Pest `arch()`, import-linter)
und installiert nie eines. Für Altcode eine Baseline führen, damit nur neue Verstöße rot werden (`--ignore-known`,
deptrac-Baseline, `ignore_imports` bei import-linter); fehlt das Werkzeug, blockt der Push mit dem Installationsbefehl.
Details: [`docs/features/boundary-check.md`](docs/features/boundary-check.md).

<p align="center">
  <img src="assets/motion/out/bypass-blocked.gif" alt="Das git commit --no-verify eines Agenten wird vom Bash-Guard blockiert." width="70%">
</p>

Beides wurde gegen die echten CLIs gemessen (Claude Code 2.1.x, Codex CLI
0.163.0-alpha): Ein Hook, der in ein Timeout läuft oder abstürzt, lässt
die Session in beiden *durch*. Deshalb hat das Gate eine eigene, kürzere
Frist. Details und offene Punkte: [docs/guides/agent-parity.md](docs/guides/agent-parity.md).

### Optional: lokales Gate vor origin

```sh
slickrails gate init          # legt einen `gate`-Remote vor origin
git push gate mein-branch     # wird in einem Wegwerf-Worktree geprüft, nur bei Grün weitergereicht
```

<p align="center">
  <img src="assets/motion/out/local-gate.gif" alt="Ein roter Commit wird am lokalen Gate abgewiesen und erreicht origin nie; ein grüner Commit läuft durch bis origin." width="100%">
</p>

Geprüft wird der *gepushte Commit* mit deiner eigenen
`.slickrails/config.sh` (Setup, Typecheck, Tests, optional AI-Review),
nicht deine Arbeitskopie. Ein roter Push erreicht den echten Remote nie.
Die Idee stammt von [no-mistakes](https://github.com/kunchenguid/no-mistakes),
ohne Daemon, TUI und Agent-Pipeline. Geschützt sind nur Pushes über
`gate`. Details und Grenzen: [docs/features/local-gate.md](docs/features/local-gate.md).

<p align="center">
  <img src="assets/motion/out/secret-blocked.gif" alt="Ein Commit mit Secret im Diff wird vom pre-commit-Hook blockiert; nach dem Entfernen geht der Commit durch." width="49%">
  <img src="assets/motion/out/red-push-blocked.gif" alt="Ein Push mit roten Tests wird vom pre-push-Hook blockiert; nach dem Fix geht der Push raus." width="49%">
</p>

Ein Feature ohne Dossier gebaut? `slickrails dossier` entwirft eines aus
dem Diff. Der ursprüngliche Auftrag bleibt ein `[FILL IN]`: Was es nicht
wissen kann, erfindet es nicht. Die PR-Checks gibt es auch als
wiederverwendbare Actions, `l0kl97/slickrails/actions/pr-size@main` und
`l0kl97/slickrails/actions/claude-review@main`.

Der ganze Standard steht in [SLICKRAILS.de.md](SLICKRAILS.de.md): 12
Regeln, das Ebenen-Modell und eine Zuordnung der zehn klassischen Fallen
von AI-Code zu dem Mechanismus, der jede fängt.

## Was sonst keiner macht: Kontext, der bleibt

Jedes Feature bekommt ein Dossier (`docs/features/<slug>.md`), das die
AI-Session selbst schreibt und pflegt: den ursprünglichen Auftrag in
einfachen Worten, die getroffenen Entscheidungen, wo der Code liegt, wie
man ihn testet, und eine Bugfix-Historie. Wer baut, muss nicht wissen,
wie man dokumentiert. Der Regelblock, den `install.sh` in `CLAUDE.md`
und `AGENTS.md` einfügt, macht es zur Aufgabe des Agenten, und der
commit-msg-Hook macht dünne Commit-Messages bei großen Diffs unmöglich.

## Beim Arbeiten sehen

Der Mod `slickrails-status` legt eine Zeile in die Statuszeile von
Claude Code, nach jedem Zug aktualisiert, und `/slickrails` zeigt das
ganze Bild:

```
slickrails ✓ guard · review claude · checks ✓ · 6 rules open
```

```
/plugin marketplace add l0kl97/slickrails
/plugin install slickrails-status@slickrails
```

`slickrails init --status-mod` bietet ihn allen an, die das Repo öffnen
(Claude Code fragt jede Person einmal). Die Fakten kommen aus
`slickrails status --porcelain`; außerhalb eines slickrails-Repos bleibt
die Zeile leer.

## Reviews, die sich anpassen

Jedes AI-Review (das Review vor dem Push mit deinem eigenen `claude`
oder `codex`, der opt-in PR-Workflow, lokale `/code-review`-Sessions)
beachtet zwei Dateien in deinem Repo: `.slickrails/rules.md` für
Projektregeln und `.slickrails/review-learnings.md` für gesammelte
Team-Präferenzen. Einen Befund-Typ einmal abgewählt, bleibt er
abgewählt; einen verschärft, meldet er sich immer. `REVIEW_PROFILE` in
`config.sh` setzt die Strenge: `quiet`, `chill` (Standard) oder
`assertive`. Ein Review, das sich anpasst, ohne dass ein SaaS deinen
Code liest.

Das lokale Review bleibt ehrlich und kurz: Es prüft, was der Push
hinzufügt (nach einem Rebase gegen den Default-Branch), lässt Lockfiles
und minifizierte Dateien weg, beginnt bei den Befunden seiner letzten
Runde auf diesem Branch und meldet höchstens sechs. Eine Änderung, die
bestehenden Nutzern Zugriff nimmt (strengere Rolle, Policy oder Guard),
ist ein Befund, solange sie nicht sagt, wie sie ihn behalten (Migration,
Seed, Rollenzuweisung, Flag) oder dass der Ausschluss gewollt ist. Ein Diff, der zu
groß für einen Durchgang ist (`REVIEW_MAX_KB`), wird an einer
Dateigrenze abgeschnitten, und ein bestandener Teil wird als „nicht
geprüft“ gemeldet, nie als grün.

## Upgrade

```sh
slickrails upgrade        # das Kit: git pull in ~/.slickrails
cd dein-projekt
slickrails init           # das Repo: holt die neuen Kit-Dateien
```

`slickrails upgrade` braucht das Kit als Git-Clone, und den legt die
curl-Zeile an. Sonst sagt es das; dann `~/.slickrails` wegschieben
(oder `SLICKRAILS_HOME` setzen) und die curl-Zeile noch einmal
ausführen: Sie bricht ab, wenn der Ordner da ist und kein Clone ist. Das [CHANGELOG](CHANGELOG.md) nennt, was sich geändert hat
und wo du handeln musst.

`init` in einem Repo, das slickrails schon hat, ist ein Update.
`.slickrails/manifest` hält fest, was die letzte Installation abgelegt
hat. Eine Datei, die niemand bearbeitet hat, wird ersetzt. Eine
bearbeitete bleibt, und die neue Version landet daneben als
`<datei>.slickrails-new`. `init` endet mit einer Zusammenfassung:
ersetzt, behalten, offene `.slickrails-new` und ein Commit-Befehl, der
durch den commit-msg-Hook geht.

Für jede offene `.slickrails-new` entscheidest du:

- ansehen: `diff F F.slickrails-new`
- die neue Version nehmen: `mv F.slickrails-new F`
- deine behalten: `rm F.slickrails-new`

`init` trägt `*.slickrails-new` in `.gitignore` ein, damit `git add -A`
sie auslässt. Bis du entschieden hast, listet `slickrails doctor` die
offenen, und `slickrails status` zählt sie.

**Vor 1.6.0 installiert?** Diese Installationen haben kein Manifest.
`init` vergleicht dann jede Datei mit den unveränderten Vorlagen aller
Releases (1.4.0, 1.5.0, 1.6.0). Passt eine, wird die Datei ersetzt. Jede
andere bleibt als „Herkunft unbekannt“, mit einer `.slickrails-new`
daneben. Nach diesem Update hat das Repo ein Manifest, und das nächste
Update richtet sich danach.

## Bestehende Repos

`init` ist für Repos gemacht, die schon Hooks, CI und Konfiguration
haben. Es überschreibt nie eine Datei. Was mit dem passiert, was du
hast:

- **Husky.** `core.hooksPath` gehört Husky, und `init` stellt es nicht
  um. Es endet mit einem Block, der sagt, dass die slickrails-Git-Hooks
  NICHT aktiv sind, und druckt eine Zeile, die die vier slickrails-Hooks
  in Huskys Ordner einträgt, neben deine eigenen. Die Zeile kann zweimal
  laufen. Sie findet Husky 5 bis 9, auch in einem Unterordner. Danach
  `slickrails init` oder `slickrails doctor` noch einmal ausführen: Sie
  zeigen, ob alle vier verkettet sind.
- **Ein anderer Manager in `core.hooksPath`.** `init` nennt die Hooks,
  die er aufrufen muss (`sh .githooks/pre-commit "$@"`, dasselbe für
  commit-msg, pre-push und post-merge). Oder du stellst mit
  `git config core.hooksPath .githooks` um; die Hooks des anderen
  Managers laufen dann nicht mehr.
- **lefthook, pre-commit und andere Hooks in `.git/hooks`.** Diese
  Werkzeuge schreiben standardmäßig nach `.git/hooks` und lassen
  `core.hooksPath` leer. Findet `init` dort ausführbare Hooks (nicht
  `*.sample`), lässt es `core.hooksPath` in Ruhe und nennt die Zeile,
  mit der jeder davon `.githooks/<hook>` aufruft, wie bei Husky. Auch
  der Guard der Agenten schaltet die Hooks dort nicht um.
  `slickrails doctor` liest diesen Ordner ebenfalls: alle vier
  verkettet ist ok, ein fehlender wird genannt.
- **Eigene CI.** `init` legt seine Workflows in `.github/workflows/`
  ab. Eine vorhandene Datei mit demselben Namen bleibt; die Version des
  Kits landet daneben als `.slickrails-new`. Deine eigene `ci.yml` führt
  den Setup-Check des Kits und die Checks aus `.slickrails/config.sh`
  nicht aus, solange du sie nicht ergänzt; die `.slickrails-new` zeigt
  die Schritte. `slickrails protect` verlangt die Job-Namen des Kits
  (`ci`, `gitleaks`, `audit`, `size`, `smoke` mit seinem Workflow,
  `composer-audit` mit `security-php.yml`).
  Heißen deine Jobs anders, nenne sie:
  `REQUIRED_CHECKS="build; gitleaks" slickrails protect`.
- **Branch Protection, die du schon hast.** `slickrails protect` liest
  sie zuerst. Würde der Lauf sie absenken (weniger Approvals,
  Code-Owner-Reviews, Push-Beschränkungen, ein verlangter Check und
  Ähnliches), hält er an, listet, was wegfiele, und schickt nichts.
  `REPLACE=1` ersetzt sie mit Absicht.
- **Monorepos.** `init` im Wurzelordner des Repos ausführen. In einem
  Unterordner ohne eigenes `.git` legt es dort ein neues,
  verschachteltes Git-Repo an. `init` findet jeden Stack im
  Wurzelordner und eine Ebene darunter (Python plus ein Frontend in
  `web/`, Code unter `api/`) und schreibt die Checks aller in
  `.slickrails/config.sh`, die eines Ordners als `(cd web && …)`. Eine
  `package.json` ohne Test- oder Typecheck-Script neben einem anderen
  Stack zählt nicht. Kommt später ein Stack dazu, nennt ihn
  `slickrails status`, und das nächste `slickrails init` hängt seine
  Checks an deine an. Tiefere Workspaces: `CHECK_TEST` auf den
  Workspace-Runner zeigen lassen (`pnpm -r test`, `turbo run test`,
  `cargo test --workspace`). Bei mehreren Stacks setzt init eine
  `ci.yml` zusammen, die jeden Stack in seinem Ordner einrichtet und
  die Checks einmal laufen lässt. Noch nicht: Ein einzelner Stack, der
  nur in einem Ordner liegt, bekommt keine `ci.yml` (außer PHP), nur
  eine Warnung; Dependabot schaut nur in den Wurzelordner (Composer: in
  den PHP-Ordner); und es gibt keine CI pro Paket mit Pfadfiltern.

Einführung im Team: [docs/guides/adopt-in-a-team.md](docs/guides/adopt-in-a-team.md).

## slickrails + slickfab

slickrails sind die Bremsen: Hooks, CI und Reviews, die eine rote oder
unsichere Änderung stoppen. [slickfab](https://github.com/l0kl97/slickfab)
ist das Gaspedal: ein Schritt-für-Schritt-Prozess für Coding-Agenten auf
diesen Checks (Spec, Tickets, TDD, Review). slickfab übernimmt die
Prüfbefehle aus `.slickrails/config.sh`, also laufen bei beiden dieselben
Checks. `init` nennt slickfab als letzten, optionalen Schritt. Worauf
sich Werkzeuge wie slickfab verlassen können, steht in
[docs/guides/for-tools.md](docs/guides/for-tools.md).

## Gemessen, nicht behauptet

`tests/benchmark/` pflanzt bekannte Fehler in ein Wegwerf-Repo und prüft,
ob das Kit sie stoppt, neben sauberen Kontrollen, die durchgehen müssen.

| Ebene | Ergebnis |
|---|---|
| L1 deterministisch (Hooks, Installer, Stop-Gate, Review-Wrapper) | 11 von 12 gepflanzten Fehlern gefangen, 0 von 10 sauberen Kontrollen fälschlich gemeldet. Der Fehlgriff ist ein generischer API-Key unter dem Regex-Fallback; mit `gitleaks` wird er gefangen |
| L2 echtes AI-Review (`BENCH_AI=1`, claude-sonnet-5-5) | 12 von 12 Fehlern, 0 von 6 Kontrollen gemeldet. Diese Ebene ist an der Decke und kann Qualitätsänderungen noch nicht zeigen |
| L3 Codex als Reviewer | nicht gelaufen: es gibt kein Codex-Review-Backend, das Harness meldet BLOCKED |

Die Test-Suite (`sh tests/run.sh`) läuft bei jeder Änderung in der CI.
Der Benchmark ist eine Messlatte für das Kit, keine Garantie für deinen
Code. Siehe [docs/features/seeded-bug-benchmark.md](docs/features/seeded-bug-benchmark.md).

## Ehrliche Grenzen

- **Hooks sind Hinweise, CI und Branch Protection sind die Grenze.** Ein
  blockierter Agent kann ein Hook-Skript umschreiben (bei Codex beobachtet).
  Der Bash-Guard stoppt die üblichen Umgehungen, keine entschlossene.
  slickrails ist eine Hilfe, keine Sandbox: Guard und Checks fangen die
  üblichen Fehler eines Agenten bei der Arbeit ab, bekannte Grenzen
  bleiben, und die Dossiers nennen sie. Der Paket-Check schützt Agenten
  davor, erfundene Paketnamen zu installieren, mehr nicht.
- **Ein gepushter Commit bringt seine eigene `config.sh` mit**, wie in
  der CI; ein Commit, der seine Checks abschwächt, wird an den
  abgeschwächten Checks gemessen.
- **Die ganze Suite läuft grün in der GitHub-CI unter Linux (Ubuntu, git
  2.55, mawk), macOS und Windows (Git Bash, GNU awk)**, und alle drei
  blockieren einen Merge, wenn sie rot sind. Unter Git Bash dauert das
  Stoppen eines hängenden Checks etwa eine Sekunde (sein `ps` ist langsam);
  die Standard-Deadline des Stop-Gates lässt 30 s Luft.
- **Einmal auf einem echten Host gelaufen:** `slickrails protect` und der
  Security-Workflow, im Repo des Kits selbst. **Noch nicht:** die
  Setup-Actions und Audit-Schritte der Stack-Vorlagen (das Kit hat kein
  solches Projekt), der interaktive Codex-Trust-Flow, das lokale Gate
  gegen einen echten GitHub- oder SSH-Remote.
- Offen geführt in [SLICKRAILS-STATUS.md](SLICKRAILS-STATUS.md).

## Im Vergleich

| | slickrails | husky / pre-commit | no-mistakes | git-lrc | CodeRabbit |
|---|---|---|---|---|---|
| Git-Hooks | ✓ | ✓ | – | ✓ | – |
| Setup für CI / Branch Protection | ✓ | – | – | – | – |
| AI-Review auf PRs | ✓ | – | ✓ | ✓ | ✓ |
| Lernende Reviews / Review-Profile | ✓ | – | – | ✓ | ✓ |
| Durchsetzung in der AI-Session (Stop-Hook) | ✓ | – | – | – | – |
| Kontext-Doku für AI-gebaute Features | ✓ | – | – | – | – |
| Läuft ohne Daemon/Cloud/Account | ✓ | ✓ | – (Daemon) | – (Cloud) | – (SaaS) |
| Kosten | frei | frei | deine API-Keys | Freemium | kostenpflichtig |

## Prinzipien

1. **Deterministisch, wo es geht, AI, wo es nötig ist.** Mechanische
   Checks sind Hooks; die lassen sich nicht überreden. Urteile fällen
   frische AI-Instanzen ohne Autoren-Bias.
2. **Jede Guardrail hat einen lauten Notausgang, und der gehört dem
   Menschen.** `SLICKRAILS_SKIP=1`, `--no-verify` und das Label
   `size-ok` sind für dich erlaubt, mit dem Grund im Protokoll. Die
   Shell-Befehle eines Agenten, die sie versuchen, blockiert der
   Bash-Guard.
3. **Nie überschreiben, nie nach Hause telefonieren.** Der Installer
   respektiert bestehende Dateien; nichts verlässt deinen Rechner.
4. **Lücken sind sichtbar.** `.slickrails/STATUS.md` führt, welche Regeln
   in jedem Repo greifen. Ein ehrliches TODO schlägt stilles
   Nicht-Einhalten.

## Voraussetzungen

macOS, Linux oder Windows mit Git Bash (Git for Windows), und `git`.
Optional, aber empfohlen: `gitleaks` für einen echten Secrets-Scan
(ohne läuft ein Fallback mit Mustern), `gh` für Branch Protection,
Node 18+ für Node-Projekte und das `claude`- oder `codex`-CLI für das
lokale AI-Review vor jedem Push (der Installer schaltet es mit dem ein,
das er findet; `--review off` zum Auslassen, `REVIEW_CLI` in `config.sh`
zum Wählen) und `claude` für `slickrails dossier`. Das optionale
PR-Review auf GitHub (`slickrails github-review`) braucht die
[Claude-GitHub-App](https://github.com/apps/claude) im Repo und ein
Repo-Secret: `CLAUDE_CODE_OAUTH_TOKEN` (dein Claude-Abo, erzeugt mit
`claude setup-token`) oder `ANTHROPIC_API_KEY`. `/install-github-app` in
Claude Code erledigt beides; es öffnet dabei auch einen Pull Request mit
einem eigenen Review-Workflow, den du neben slickrails nicht brauchst.
Ohne die App scheitert der Review-Job, er wird nie still grün. Das
lokale AI-Review (`claude -p` oder `codex exec`) braucht keins von
beiden: Es nutzt dein CLI-Login. Ob die Bedingungen deines Tarifs
automatisierte Nutzung eines Abo-Tokens in der CI erlauben, musst du
selbst prüfen (die Doku der Action nennt es, die Consumer-Bedingungen
begrenzen automatisierte Nutzung); der API-Key ist die eindeutige Wahl.
Das opt-in `security-review-ai.yml` braucht weiterhin einen API-Key. Ein
Secret für mehrere Repos sollte ein API-Key sein: Das Abo-Token hängt an
der Person, die es erzeugt hat.

## Mitmachen

Siehe [CONTRIBUTING.md](CONTRIBUTING.md). Vor einem PR
`sh tests/run.sh` ausführen; dieses Repo nutzt seine eigenen Hooks.
Die CI lässt die Suite unter Linux, macOS und Windows laufen (dort in zehn
Teilen, jeder auf einem eigenen Runner, [docs/features/windows-ci-speed.md](docs/features/windows-ci-speed.md)).
Stack-Adapter (Elixir, Deno, ...) und Agent-Integrationen sind die
gefragtesten Beiträge. Der Plan steht in [ROADMAP.md](ROADMAP.md).

## Lizenz

[MIT](LICENSE)
