import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/models/ride_stops.dart';
import 'package:my_ride_driver/services/driver_location_bridge.dart';
import 'package:my_ride_driver/services/storage_service.dart';
import 'package:my_ride_driver/utils/map_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures/sample_ride.dart';

void main() {
  group('RideStops.fromRide', () {
    test('reads both pickups of the sample ride, longitude first', () {
      final stops = RideStops.fromRide(sampleMultiPickupRide());

      expect(stops.hasMultiplePickups, isTrue);
      expect(stops.pickups, hasLength(2));

      // `coordinates` is [lng, lat]. Swapped, these would land in the sea.
      final first = stops.pickups[0];
      expect(first.lat, 17.5441328);
      expect(first.lng, 78.3642288);
      expect(first.address, 'G9V7+PP8, Bachupally');

      final second = stops.pickups[1];
      expect(second.lat, 17.4986677);
      expect(second.lng, 78.3888094);
      expect(second.address, startsWith('JNTU College'));

      final drop = stops.drops.single;
      expect(drop.lat, 17.4503676);
      expect(drop.lng, 78.38104539999999);
    });

    test('one pickup is not a multi-pickup ride', () {
      final stops = RideStops.fromRide(sampleSinglePickupRide());

      expect(stops.pickups, hasLength(1));
      expect(stops.hasMultiplePickups, isFalse);
    });

    test('falls back to `pickup` when pickupPoints is missing or empty', () {
      for (final points in [null, <Object?>[]]) {
        final ride = sampleMultiPickupRide();
        if (points == null) {
          ride.remove('pickupPoints');
        } else {
          ride['pickupPoints'] = points;
        }

        final stops = RideStops.fromRide(ride);

        final pickup = stops.pickups.single;
        expect(pickup.lat, 17.5441328);
        expect(pickup.lng, 78.3642288);
        expect(pickup.address, 'G9V7+PP8, Bachupally');
        expect(stops.hasMultiplePickups, isFalse);
      }
    });

    test('reads points sent as {lat, lng}, numbers or strings', () {
      final ride = sampleMultiPickupRide()
        ..['pickupPoints'] = [
          {'lat': 17.5441328, 'lng': 78.3642288, 'address': 'First'},
          {'lat': '17.4986677', 'lng': '78.3888094', 'address': 'Second'},
        ];

      final stops = RideStops.fromRide(ride);

      expect(stops.hasMultiplePickups, isTrue);
      expect(stops.pickups[1].lat, 17.4986677);
      expect(stops.pickups[1].lng, 78.3888094);
      expect(stops.pickups[1].address, 'Second');
    });

    test('skips entries without usable coordinates', () {
      final ride = sampleMultiPickupRide()
        ..['pickupPoints'] = [
          {
            'coordinates': [78.3642288, 17.5441328],
            'address': 'First',
          },
          null,
          'not a point',
          {'address': 'No coordinates at all'},
          {
            'coordinates': [78.38],
          },
          {
            'coordinates': [200, 17.49],
          },
          {
            'coordinates': [0, 0],
          },
          {'lat': 'abc', 'lng': 78.38},
          {
            'coordinates': [78.3888094, 17.4986677],
            'address': 'Second',
          },
        ];

      final stops = RideStops.fromRide(ride);

      expect(stops.pickups.map((s) => s.address), ['First', 'Second']);
    });

    test('a list with no usable entry falls back to `pickup`', () {
      final ride = sampleMultiPickupRide()
        ..['pickupPoints'] = [
          {'address': 'No coordinates'},
          {
            'coordinates': [0, 0],
          },
        ];

      final stops = RideStops.fromRide(ride);

      expect(stops.pickups.single.address, 'G9V7+PP8, Bachupally');
    });

    test('hasMultiplePickups needs two valid pickups', () {
      final ride = sampleMultiPickupRide()
        ..['pickupPoints'] = [
          {
            'coordinates': [78.3642288, 17.5441328],
          },
          {'address': 'Second pickup, but no coordinates'},
        ];

      expect(RideStops.fromRide(ride).hasMultiplePickups, isFalse);
    });

    test('only a CITY ride reads the point lists', () {
      for (final category in ['PARCEL', 'INTERCITY']) {
        final ride = sampleMultiPickupRide()..['category'] = category;

        final stops = RideStops.fromRide(ride);

        expect(stops.hasMultiplePickups, isFalse, reason: category);
        expect(stops.pickups.single.address, 'G9V7+PP8, Bachupally');
      }
    });

    test('nextPickup walks the pickups in order, then runs out', () {
      final stops = RideStops.fromRide(sampleMultiPickupRide());

      expect(stops.nextPickup(0), same(stops.pickups[0]));
      expect(stops.nextPickup(1), same(stops.pickups[1]));
      expect(stops.nextPickup(2), isNull);
    });

    test('displayAddress falls back to the coordinates', () {
      final stop = RideStop.fromJson({
        'coordinates': [78.3888094, 17.4986677],
        'address': 'null',
      })!;

      expect(stop.address, isEmpty);
      expect(stop.displayAddress, '17.49867, 78.38881');
    });
  });

  group('ride payload across the service boundary', () {
    // The native service hands Flutter each offer over the EventChannel, with
    // the ride as the JSON string it received. Encoding through the channel's
    // own codec is what shows nothing on the way drops pickupPoints.
    DriverLocationEvent throughChannel(Map<String, dynamic> event) {
      const codec = StandardMessageCodec();
      final decoded = codec.decodeMessage(codec.encodeMessage(event))! as Map;
      final map = Map<String, dynamic>.from(decoded);
      return DriverLocationEvent(map['type'] as String, map);
    }

    test('both pickups survive the JSON string the service sends', () {
      final ride = sampleMultiPickupRide();
      final event = throughChannel({
        'type': 'ride_offer',
        'rideId': ride['_id'],
        'ride': jsonEncode(ride),
      });

      final stops = RideStops.fromRide(event.ride);

      expect(stops.hasMultiplePickups, isTrue);
      expect(stops.pickups[1].lat, 17.4986677);
      expect(stops.pickups[1].lng, 78.3888094);
      expect(stops.pickups[1].address, startsWith('JNTU College'));
    });

    test('both pickups survive a ride sent as a map', () {
      final ride = sampleMultiPickupRide();
      final event = throughChannel({
        'type': 'ride_offer',
        'rideId': ride['_id'],
        'ride': ride,
      });

      final stops = RideStops.fromRide(event.ride);

      expect(stops.pickups, hasLength(2));
      expect(stops.pickups[1].lat, 17.4986677);
      expect(stops.pickups[1].lng, 78.3888094);
    });
  });

  group('pickup progress on the device', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('is kept per ride and cleared when the trip ends', () async {
      await StorageService.savePickupsCollected('ride-a', 2);

      expect(await StorageService.getPickupsCollected('ride-a'), 2);
      expect(await StorageService.getPickupsCollected('ride-b'), isNull);

      await StorageService.clearPickupProgress();

      expect(await StorageService.getPickupsCollected('ride-a'), isNull);
    });

    test('a new trip replaces the last one', () async {
      await StorageService.savePickupsCollected('ride-a', 2);
      await StorageService.savePickupsCollected('ride-b', 1);

      expect(await StorageService.getPickupsCollected('ride-a'), isNull);
      expect(await StorageService.getPickupsCollected('ride-b'), 1);
    });
  });

  group('DirectionsResult totals', () {
    DirectionsResult result({
      required int legCount,
      required int meters,
      required int seconds,
    }) => DirectionsResult(
      points: const [],
      distanceText: '5.9 km',
      durationText: '14 mins',
      distanceMeters: 5900,
      durationSeconds: 840,
      legCount: legCount,
      totalDistanceMeters: meters,
      totalDurationSeconds: seconds,
    );

    test('a one-leg route reports Google\'s own text', () {
      final single = result(legCount: 1, meters: 5900, seconds: 840);

      expect(single.totalDistanceText, '5.9 km');
      expect(single.totalDurationText, '14 mins');
    });

    test('a route through a pickup sums its legs', () {
      expect(
        result(legCount: 2, meters: 15824, seconds: 2220).totalDistanceText,
        '15.8 km',
      );
      expect(
        result(legCount: 2, meters: 900, seconds: 60).totalDistanceText,
        '900 m',
      );
      expect(
        result(legCount: 2, meters: 1, seconds: 2220).totalDurationText,
        '37 mins',
      );
      expect(
        result(legCount: 2, meters: 1, seconds: 3600).totalDurationText,
        '1 hour',
      );
      expect(
        result(legCount: 2, meters: 1, seconds: 4500).totalDurationText,
        '1 hour 15 mins',
      );
    });
  });
}
