import 'dart:convert';
import 'dart:io';

/// The sample `available-ride` offer: a CITY ride with two pickups.
///
/// Read from available_ride_multi_pickup.json, the same file the native
/// notification's parser (RideOffer.kt) is written against, and returned as a
/// fresh copy each time so a test can edit it freely.
Map<String, dynamic> sampleMultiPickupRide() {
  final body = jsonDecode(
    File('test/fixtures/available_ride_multi_pickup.json').readAsStringSync(),
  );
  return Map<String, dynamic>.from((body['data'] as List).first as Map);
}

/// The sample ride cut down to the one pickup every ride had before.
Map<String, dynamic> sampleSinglePickupRide() {
  final ride = sampleMultiPickupRide();
  ride['pickupPoints'] = [(ride['pickupPoints'] as List).first];
  return ride;
}
