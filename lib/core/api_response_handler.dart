import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:my_ride_driver/core/api_exception.dart';
import 'package:my_ride_driver/core/auth_service.dart';

class _RequestCancelledException implements Exception {
  const _RequestCancelledException();
}

/// Decoded body plus the HTTP status it arrived with.
///
/// Callers that only care about the payload keep using
/// [ApiResponseHandler.handle]; the ones that must tell a 403 apart from a 404
/// — support tickets, for one — read the status too.
typedef ApiResult = ({Map<String, dynamic> body, int statusCode});

class ApiResponseHandler {
  ApiResponseHandler._();

  static Future<Map<String, dynamic>> handle(
    Future<http.Response> request,
  ) async {
    final result = await handleWithStatus(request);
    return result.body;
  }

  static Future<ApiResult> handleWithStatus(
    Future<http.Response> request,
  ) async {
    try {
      final response = await request.timeout(const Duration(seconds: 20));

      late final dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } on FormatException {
        final preview = response.body.length > 150
            ? '${response.body.substring(0, 150)}...'
            : response.body;
        throw ServerException(
          'Invalid response (${response.statusCode}): $preview',
        );
      }

      if (decoded is! Map<String, dynamic>) {
        throw ServerException(
          'Unexpected response format (${response.statusCode}).',
        );
      }

      final body = decoded;

      //----------------------------------------------------
      // Standard HTTP Unauthorized
      //----------------------------------------------------

      if (response.statusCode == 401) {
        await AuthService.logout(reason: LogoutReason.sessionExpired);
        throw const _RequestCancelledException();
      }

      //----------------------------------------------------
      // Backend returns HTTP 200 but token is invalid
      //----------------------------------------------------

      final success = body["success"];

      final message = body["message"]?.toString().toLowerCase() ?? "";

      if (success == false &&
          (message.contains("invalid token") ||
              message.contains("expired token") ||
              message.contains("authorization token") ||
              message.contains("token required"))) {
        await AuthService.logout(reason: LogoutReason.sessionExpired);
        throw const _RequestCancelledException();
      }

      return (body: body, statusCode: response.statusCode);
    } on TimeoutException {
      // `dart:async`'s TimeoutException — the one `request.timeout()` above
      // actually throws. This clause used to bind to the app's own class of
      // the same name, so it never matched and every timeout fell through to
      // the generic handler as "Something went wrong: TimeoutException after
      // 0:00:20.000000: Future not completed".
      throw const RequestTimeoutException();
    } on SocketException {
      throw const NoInternetException();
    } on HttpException {
      throw const NoInternetException();
    } on _RequestCancelledException {
      // The session-expired flow has already taken over the UI. An empty body
      // under 401 is the signal for "there is nothing to render here".
      return (body: <String, dynamic>{}, statusCode: 401);
    } on ApiException {
      rethrow;
    } catch (e, stackTrace) {
      debugPrint('ApiResponseHandler unexpected error: $e\n$stackTrace');
      throw ServerException('Something went wrong: $e');
    }
  }
}
