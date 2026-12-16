import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/stop_hold.dart';
import 'package:voyza/services/google_maps_service.dart';
import 'package:voyza/services/multi_modal_router.dart';

const _poly = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';

/// Answers every Routes call with one leg per hop of the request, in the
/// order asked (and the reverse when asked to optimize), and keeps the
/// requests.
class _EchoAdapter implements HttpClientAdapter {
  final requests = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final body = Map<String, dynamic>.from(options.data as Map);
    requests.add(body);
    final hops = ((body['intermediates'] as List?)?.length ?? 0) + 1;
    return ResponseBody.fromString(
      jsonEncode({
        'routes': [
          {
            'legs': [
              for (var i = 0; i < hops; i++)
                {
                  'duration': '300s',
                  'distanceMeters': 300,
                  'polyline': {'encodedPolyline': _poly},
                }
            ],
            if (body['optimizeWaypointOrder'] == true)
              'optimizedIntermediateWaypointIndex': [
                for (var i = hops - 2; i >= 0; i--) i
              ],
          }
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

LocationModel _stop(String id, double lat, {bool hotel = false}) =>
    LocationModel(
      id: id,
      name: id,
      address: '',
      coordinates: LatLng(lat, 139.70),
      addedAt: DateTime(2027, 1, 1),
      isAccommodation: hotel,
    );

void main() {
  setUpAll(() {
    dotenv.testLoad(fileInput: 'GOOGLE_DIRECTIONS_API_KEY=test-key');
  });

  test('a saved order is routed as given: nothing reordered', () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    // The far stop first and a hotel in the middle: an Optimize would move
    // both. A saved order keeps them where the traveller put them.
    final stops = [
      _stop('far', 35.68 + 0.02),
      _stop('hotel', 35.68 + 0.005, hotel: true),
      _stop('near', 35.68 + 0.001),
      _stop('mid', 35.68 + 0.01),
    ];
    final result = await MultiModalRouter.routeItinerary(
      origin: const LatLng(35.68, 139.70),
      originId: 'current_location',
      orderedStops: stops,
      profile: 'walk',
      departureAnchor: DateTime(2027, 1, 1, 9),
      keepOrder: true,
    );

    expect(adapter.requests, isNotEmpty);
    expect(
        adapter.requests.any((r) => r['optimizeWaypointOrder'] == true), false,
        reason: 'no travel-time reordering');
    expect([for (final s in result['orderedStops'] as List) s.id],
        ['far', 'hotel', 'near', 'mid']);
    expect((result['legDetails'] as List).length, 4);
  });

  test('without keepOrder the same day is still optimized', () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    await MultiModalRouter.routeItinerary(
      origin: const LatLng(35.68, 139.70),
      originId: 'current_location',
      orderedStops: [
        _stop('a', 35.69),
        _stop('b', 35.70),
        _stop('c', 35.71),
      ],
      profile: 'walk',
      departureAnchor: DateTime(2027, 1, 1, 9),
    );
    expect(
        adapter.requests.any((r) => r['optimizeWaypointOrder'] == true), true);
  });

  test('held stops: the first leads, the last ends, the rest go between',
      () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    final result = await MultiModalRouter.routeItinerary(
      origin: const LatLng(35.68, 139.70),
      originId: 'current_location',
      orderedStops: [
        _stop('a', 35.69),
        _stop('lunch', 35.695),
        _stop('b', 35.70),
        _stop('c', 35.71),
        _stop('d', 35.72),
      ],
      profile: 'walk',
      departureAnchor: DateTime(2027, 1, 1, 9),
      holds: {
        'c': const StopHold.first(),
        'a': const StopHold.last(),
      },
    );
    final order = [for (final s in result['orderedStops'] as List) s.id];
    expect(order.first, 'c');
    expect(order.last, 'a');
    expect(order.toSet(), {'a', 'lunch', 'b', 'c', 'd'});
    // One ordering call for the stops between, then the day routed as is.
    expect(adapter.requests.where((r) => r['optimizeWaypointOrder'] == true),
        hasLength(1));
    expect((result['legDetails'] as List).length, 5);
  });

  test('a stop held at a set time goes where it is reached by then', () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    final stops = [
      for (var i = 0; i < 4; i++) _stop('s$i', 35.68 + 0.002 * (i + 1)),
      _stop('dinner', 35.681),
    ];
    final result = await MultiModalRouter.routeItinerary(
      origin: const LatLng(35.68, 139.70),
      originId: 'current_location',
      orderedStops: stops,
      profile: 'walk',
      departureAnchor: DateTime(2027, 1, 1, 9),
      holds: {'dinner': const StopHold.at(19 * 60)},
    );
    final order = [for (final s in result['orderedStops'] as List) s.id];
    // Dinner is nearest the start, but at 19:00 it comes after the day.
    expect(order.last, 'dinner');
    expect(order, hasLength(5));
  });

  test('no holds: the usual Optimize, one call', () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    await MultiModalRouter.routeItinerary(
      origin: const LatLng(35.68, 139.70),
      originId: 'current_location',
      orderedStops: [_stop('a', 35.69), _stop('b', 35.70), _stop('c', 35.71)],
      profile: 'walk',
      departureAnchor: DateTime(2027, 1, 1, 9),
      holds: const {},
    );
    expect(adapter.requests.where((r) => r['optimizeWaypointOrder'] == true),
        hasLength(1));
  });
}
