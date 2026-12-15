/// Turns off the automatic retry of failed providers.
///
/// Riverpod 3 retries a provider that throws, with a growing delay, and a
/// read of its `.future` waits for those retries. The app shows its own
/// offline states and Retry buttons, and some steps must not wait (the crew
/// check when ending a session early goes ahead at once when offline). So a
/// failed provider fails at once, as it did with Riverpod 2.
///
/// Pass it as the `retry` of each app container and test scope.
Duration? noProviderRetry(int retryCount, Object error) => null;
