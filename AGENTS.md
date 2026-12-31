Swift package: `PlasmaCore` (logic, Foundation only), `Plasma` (AppKit app), `PlasmaBench`, `PlasmaCoreTests` (swift-testing).
Run `swift build` and `swift test` after edits; `scripts/build-app.sh` builds Plasma.app (universal); `--dmg` also makes `.build/Plasma.dmg` for a release.
Keep the on-disk format (history.json / history.log / images/, `PLS1` sealing) readable by older versions.
Never run tests against the real `~/Library/Application Support/Plasma`: set `HOME` to a scratch folder and `PLASMA_TEST_KEY`.
