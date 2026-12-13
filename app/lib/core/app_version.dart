/// This build's version. Kept equal to `pubspec.yaml` by a test.
///
/// `AUDIER_PRETEND_VERSION` exists only to try the updater against a real
/// release; nothing sets it in a normal build.
const appVersion = String.fromEnvironment('AUDIER_PRETEND_VERSION',
    defaultValue: '2.1.0');
