# Android CI report

Commit `2979ae1`

| Step | Result |
|---|---|
| Gradle build (core + app, debug + release) | success |
| Core JVM tests | 177 tests, 0 failures, 0 errors, 2 skipped |
| App JVM tests | 12 tests, 0 failures, 0 errors, 0 skipped |
| Emulator UI tour (API 33) | OK (4 tests) |
| Release (R8) smoke test | release smoke: OK |
| Crashes in logcat | none |

APKs:
- `app-release.apk`: 16.0 MB
- `app-debug.apk`: 32.0 MB

Release signing certificate: 76fc6f2b5965183f99459b52a93bb569590122eb19dbaed110ff014d2100548a

Screenshots are in `screens/`.
