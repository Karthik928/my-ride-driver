enum NetworkStatus {
  online,
  offline,
  timeout,
  unauthorized,
  serverError,

  /// The request reached the server and came back understood, but refused —
  /// a validation failure, or an action the backend declined. Distinct from
  /// [serverError], which means the server itself could not answer.
  requestFailed,
}
