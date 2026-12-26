# Publication and release checklist

The local release candidate uses provisional name `open_force_gauge`, version
`0.2.0`, and Apache-2.0. Do not publish until the owner approves the
name, license, repository destination, publisher/account, and public visibility.

1. Replace or add `homepage`, `repository`, and `issue_tracker` in
   `pubspec.yaml` only after their real public URLs exist.
2. Confirm the package name on pub.dev at publication time. A web search on
   2026-12-11 found no indexed `open_force_gauge` package, but that is not a
   reservation or authoritative availability check.
3. Replace the copyright placeholder in `LICENSE` with the owner-approved
   copyright holder/year.
4. Confirm the publication-time OpenForceGaugeBLE tag still matches audited
   commit `8ad600ca169cd689d42f2fa8eb9c9b6ff5526371`, then record physical BLE
   interoperability results. Re-audit the protocol if the firmware changed.
5. Complete and record at least the Android and iOS hardware rows in
   `doc/compatibility.md`, or retain the prerelease label and prominently state
   the validation gap.
6. From a clean Git worktree, run:

   ```sh
   flutter pub get
   dart format --output=none --set-exit-if-changed lib test example/lib example/test
   flutter analyze
   flutter test
   (cd example && flutter pub get && flutter analyze && flutter test)
   (cd example && flutter build apk --debug)
   (cd example && flutter build web)
   (cd example && flutter build ios --debug --no-codesign)
   (cd example && flutter build macos --debug)
   dart doc
   flutter pub publish --dry-run
   ```

7. Run the CI matrix and dependency minimum check, review the dry-run file list,
   scan the repository for credentials and private artifacts, and review the
   final public API/scope.
8. The first pub.dev publication must be performed interactively by an
   authorized Google account. Transfer it to a verified publisher afterward if
   desired. Publication is permanent; do not use `--force` to bypass warnings.
