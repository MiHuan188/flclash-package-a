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
  const DevicePushException(this.error, {this.code, this.message});

  final DevicePushError error;
  final String? code;
  final String? message;

  @override
  String toString() => 'DevicePushException.${error.name}';
}
