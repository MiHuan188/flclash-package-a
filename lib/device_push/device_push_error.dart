enum DevicePushError {
  identityUnavailable,
  network,
  timeout,
  server,
  invalidResponse,
  invalidSubscriptionUrl,
  redirect,
  empty,
  invalidContent,
  tooLarge,
  localSave,
}

class DevicePushException implements Exception {
  const DevicePushException(this.error);

  final DevicePushError error;

  @override
  String toString() => 'DevicePushException.${error.name}';
}
