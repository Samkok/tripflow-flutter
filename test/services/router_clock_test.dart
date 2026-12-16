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

/// A short line (about 45 m) for a walk Google would draw.
String _shortLine() {
  final out = StringBuffer();
  var prev = [0, 0];
  for (final p in const [
    [37.6000, 126.98],
    [37.6004, 126.98],
  ]) {
    final cur = [(p[0] * 1e5).round(), (p[1] * 1e5).round()];
    for (var k = 0; k < 2; k++) {
      final v = cur[k] - prev[k];
      var x = v < 0 ? ~(v << 1) : v << 1;
      while (x >= 0x20) {
        out.writeCharCode((0x20 | (x & 0x1f)) + 63);
        x >>= 5;
      }
      out.writeCharCode(x + 63);
    }
    prev = cur;
  }
  return out.toString();
}

/// Answers every Routes call with one 5-minute leg per hop and keeps the
/// requests, so a test can read the departure each transit leg asked for.
/// With [rideAfter], a transit call gets a real ride: six minutes' walk,
/// then a bus that leaves [rideAfter] after the time asked for and rides
/// six minutes (a 12-minute leg, as Google counts it from the walk).
class _EchoAdapter implements HttpClientAdapter {
  _EchoAdapter({this.rideAfter});

  final Duration? rideAfter;
  final requests = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final body = Map<String, dynamic>.from(options.data as Map);
    requests.add(body);
    final hops = ((body['intermediates'] as List?)?.length ?? 0) + 1;
    final asked = body['departureTime'] as String?;
    if (rideAfter != null && body['travelMode'] == 'TRANSIT' && asked != null) {
      final departs = DateTime.parse(asked).add(rideAfter!);
      final line = {'encodedPolyline': _shortLine()};
      return ResponseBody.fromString(
        jsonEncode({
          'routes': [
            {
              'legs': [
                {
                  'duration': '720s',
                  'distanceMeters': 2000,
                  'polyline': line,
                  'steps': [
                    {
                      'travelMode': 'WALK',
                      'staticDuration': '360s',
                      'distanceMeters': 45,
                      'polyline': line,
                    },
                    {
                      'travelMode': 'TRANSIT',
                      'staticDuration': '360s',
                      'distanceMeters': 1955,
                      'polyline': line,
                      'transitDetails': {
                        'stopDetails': {
                          'departureStop': {'name': 'A'},
                          'arrivalStop': {'name': 'B'},
                          'departureTime': departs.toUtc().toIso8601String(),
                          'arrivalTime': departs
                              .add(const Duration(minutes: 6))
                              .toUtc()
                              .toIso8601String(),
                        },
                        'transitLine': {
                          'nameShort': '402',
                          'vehicle': {'type': 'BUS'},
                        },
                        'headsign': 'B',
                        'stopCount': 3,
                      },
                    },
                  ],
                }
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

LocationModel _stop(String id, double lat, {Duration? stay}) => LocationModel(
      id: id,
      name: id,
      address: '',
      coordinates: LatLng(lat, 126.98),
      addedAt: DateTime(2027, 1, 1),
      stayDuration: stay ?? const Duration(minutes: 30),
    );

/// The departure the first transit request asked for, as a local time.
/// (The fake answer has no ride in it, so the router then retries near
/// now, its fallback for a timetable with no service; that one is not
/// the plan's clock.)
DateTime? _firstTransitDeparture(_EchoAdapter adapter) {
  for (final r in adapter.requests) {
    if (r['travelMode'] == 'TRANSIT') {
      return DateTime.parse(r['departureTime'] as String).toLocal();
    }
  }
  return null;
}

/// Every transit departure asked for, in order, as local times.
List<DateTime> _transitDepartures(_EchoAdapter adapter) => [
      for (final r in adapter.requests)
        if (r['travelMode'] == 'TRANSIT')
          DateTime.parse(r['departureTime'] as String).toLocal(),
    ];

/// The day's times on the list count the first stop's visit, each stop's
/// own stay and a wait for a set time (timing_simulation.dart). The router
/// asks Google for transit departures on the same clock, so a bus on the
/// list leaves after the plan leaves the stop before it (Seoul, 2026-12-16:
/// the list left Bukchon at 9:30, the bus had been asked for 9:00).
void main() {
  setUpAll(() {
    dotenv.testLoad(fileInput: 'GOOGLE_DIRECTIONS_API_KEY=test-key');
  });

  // Inside Google's timetable window, so the time is sent as asked.
  final today = DateTime.now();
  final day =
      DateTime(today.year, today.month, today.day).add(const Duration(days: 2));
  final nine = day.add(const Duration(hours: 9));

  test('the first leg leaves once the start stop\'s visit is over', () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    await MultiModalRouter.routeItinerary(
      origin: const LatLng(37.5826, 126.98),
      originId: 'start',
      orderedStops: [_stop('b', 37.5906)],
      profile: 'walk',
      departureAnchor: nine,
      originStay: const Duration(minutes: 30),
      legModeOverrides: const {'start>b': 'transit'},
      keepOrder: true,
    );
    expect(
        _firstTransitDeparture(adapter), nine.add(const Duration(minutes: 30)));
  });

  test('later legs add each stop\'s own stay, even a zero one', () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    await MultiModalRouter.routeItinerary(
      origin: const LatLng(37.5626, 126.98),
      originId: 'start',
      orderedStops: [
        _stop('b', 37.5636, stay: Duration.zero),
        _stop('c', 37.5726),
      ],
      profile: 'walk',
      departureAnchor: nine,
      legModeOverrides: const {'b>c': 'transit'},
      keepOrder: true,
    );
    // 9:00 + the 5-minute walk to b, no stay there (it was a flat hour).
    expect(
        _firstTransitDeparture(adapter), nine.add(const Duration(minutes: 5)));
  });

  test('a stop at a set time reached early is waited for', () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    await MultiModalRouter.routeItinerary(
      origin: const LatLng(37.5426, 126.98),
      originId: 'start',
      orderedStops: [
        _stop('lunch', 37.5436, stay: const Duration(minutes: 45)),
        _stop('c', 37.5526),
      ],
      profile: 'walk',
      departureAnchor: nine,
      originStay: const Duration(minutes: 30),
      legModeOverrides: const {'lunch>c': 'transit'},
      keepOrder: true,
      holds: {'lunch': const StopHold.at(11 * 60)},
    );
    // Reached at 9:35, waits for 11:00, stays 45 minutes.
    expect(_firstTransitDeparture(adapter),
        day.add(const Duration(hours: 11, minutes: 45)));
  });

  test('a set time already passed adds no wait', () async {
    final adapter = _EchoAdapter();
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    await MultiModalRouter.routeItinerary(
      origin: const LatLng(37.5226, 126.98),
      originId: 'start',
      orderedStops: [
        _stop('early', 37.5236),
        _stop('c', 37.5326),
      ],
      profile: 'walk',
      departureAnchor: nine,
      legModeOverrides: const {'early>c': 'transit'},
      keepOrder: true,
      holds: {'early': const StopHold.at(8 * 60)},
    );
    // 9:00 + 5 minutes' walk + 30 minutes there.
    expect(
        _firstTransitDeparture(adapter), nine.add(const Duration(minutes: 35)));
  });
  test('the next leg leaves after waiting for the bus before it', () async {
    final adapter = _EchoAdapter(rideAfter: const Duration(minutes: 15));
    GoogleMapsService.dioForTesting.httpClientAdapter = adapter;
    await MultiModalRouter.routeItinerary(
      origin: const LatLng(37.6026, 126.98),
      originId: 'start',
      orderedStops: [_stop('b', 37.6106), _stop('c', 37.6206)],
      profile: 'walk',
      departureAnchor: nine,
      legModeOverrides: const {'start>b': 'transit', 'b>c': 'transit'},
      keepOrder: true,
    );
    // Asked at 9:00, the bus leaves 9:15: set off 9:09, at b 9:21, leave
    // after 30 minutes there.
    expect(_transitDepartures(adapter), [
      nine,
      nine.add(const Duration(minutes: 51)),
    ]);
  });
}
