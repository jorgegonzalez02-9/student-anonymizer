# Contributing

Thanks for helping. Issues and pull requests are welcome in English, Spanish or Catalan.

## The one rule: no real student data

Never put real names, grades, exams, photos or any other real personal data in an issue, a pull request, a test fixture or a screenshot. Use invented names (the tests use names like "María López García" and "Pedro Ruiz Gil"). If a bug only shows up with a real file, rebuild the smallest synthetic file that triggers it.

## Getting started

```bash
swift build                        # debug build
swift test                         # the whole test suite
python3 scripts/localize.py        # checks that every UI string is translated
./scripts/build_app.sh --native    # builds the .app for this Mac
```

You need macOS 13 or later and Xcode (or the Command Line Tools with Swift 5.9 or later). There are no third-party dependencies, and please keep it that way. The app relies only on Apple frameworks so that anyone can audit what it does with student data.

## Where things are

- `Sources/AnonCore`: the engine (no UI). Most fixes belong here, with a test in `Tests/AnonCoreTests`.
- `Sources/Anonimizador`: the SwiftUI app. In debug builds, `Snapshot.swift` renders every screen to PNG and runs end-to-end checks of the main flows (see the comment at the top of that file).
- `Resources/Localization/{es,en,ca}.txt`: one UI string per line, in the same order in all three files. Spanish is the key. When you add a `tr("…")` call, add its translation to `en.txt` and `ca.txt` at the same line.

## Pull requests

- Add or update tests for any change to detection, covering or reveal. A test that proves a name no longer leaks is the most valuable kind.
- Keep the guarantees: originals are never modified, nothing is saved before the user approves it, outputs are re-checked after writing, and the app makes no network connections.
- Run `swift test` and `python3 scripts/localize.py` before opening the PR. CI runs both.

## Reporting security issues

Please don't open a public issue. See [SECURITY.md](SECURITY.md).
