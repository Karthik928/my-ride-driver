import 'network_status.dart';

/// The single exception hierarchy for everything the API layer can fail with.
///
/// This is the type `ApiResponseHandler` throws and the type every screen
/// should catch. There used to be a second, unrelated `ApiException` declared
/// in `services/api_service.dart`; because the two shared a name but no
/// supertype, a screen that caught one could never catch the other, and the
/// transport failures a driver most needs to hear about — no internet, a
/// timeout, a 500 — were the ones no `on ApiException` clause could reach.
/// [RequestFailedException] is what that second class folded into.
///
/// [message] is driver-facing copy on every subtype. Catch sites can show it
/// directly; they never need to call `toString()` on the error.
abstract class ApiException implements Exception {
  final String message;
  final NetworkStatus status;

  const ApiException({required this.message, required this.status});

  @override
  String toString() => message;
}

class NoInternetException extends ApiException {
  const NoInternetException()
    : super(message: "No internet connection.", status: NetworkStatus.offline);
}

/// The request was not answered in time.
///
/// Deliberately *not* named `TimeoutException`: `dart:async` exports a class
/// by that name, and the two shadowed each other. `ApiResponseHandler` caught
/// the name expecting the timeout from `Future.timeout()` and silently bound
/// to this class instead, so the clause never fired and every timeout fell
/// through to the generic handler as raw exception text.
class RequestTimeoutException extends ApiException {
  const RequestTimeoutException()
    : super(message: "Connection timed out.", status: NetworkStatus.timeout);
}

class SessionExpiredException extends ApiException {
  const SessionExpiredException()
    : super(
        message: "Your session has expired.",
        status: NetworkStatus.unauthorized,
      );
}

/// The server could not answer the request — a 5xx, or a body that could not
/// be understood as a response at all.
class ServerException extends ApiException {
  const ServerException(String message)
    : super(message: message, status: NetworkStatus.serverError);
}

/// The server understood the request and refused it.
///
/// Covers both halves of what the old `api_service.ApiException` carried: a
/// client-side check that failed before the request went out ("Please select
/// your documents"), and a backend rejection that arrived as HTTP 200 with
/// `success: false`. In both cases [message] is copy the driver can act on —
/// either our own wording or the server's `message` field.
class RequestFailedException extends ApiException {
  const RequestFailedException(String message)
    : super(message: message, status: NetworkStatus.requestFailed);
}
