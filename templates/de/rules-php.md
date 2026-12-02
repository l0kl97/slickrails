
<!-- slickrails:php -->
PHP-Regeln (von slickrails init ergaenzt, weil dieses Repo PHP hat):

- Keine neuen Eintraege in der PHPStan-Baseline (`phpstan-baseline.neon`), um neue Fehler zu verstecken: den Fehler
  beheben. Eine kleinere Baseline ist willkommen. (Der Pre-Commit-Hook blockiert eine wachsende Baseline.)
- Blade: `{!! … !!}` gibt ohne Escaping aus. Mit Nutzerdaten (Request-Eingaben, Felder, die Nutzer bearbeiten
  koennen) ist das ein Befund (XSS): `{{ … }}` verwenden, oder vorher escapen/bereinigen und im Kommentar begruenden.
