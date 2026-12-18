# Screenshots

`before/` is FlexPlayer 1.6.1 and `after/` is 1.7.0, rendered by `screens_test.dart` with sample data and the real Roboto font. `compare/` puts each pair side by side.

Render the current build again:

    flutter test screenshots/screens_test.dart --update-goldens --dart-define=SHOT_DIR=after

The harness sits outside `test/`, so the normal `flutter test` run and CI skip it. The player screen is not included: it needs libmpv, which the test runner does not load.
