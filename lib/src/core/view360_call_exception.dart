class View360CallException implements Exception {
  final String message;
  final Object? cause;
  final int? statusCode;

  const View360CallException(this.message, {this.cause, this.statusCode});

  @override
  String toString() => 'View360CallException: $message';
}
