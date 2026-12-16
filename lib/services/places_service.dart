import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import '../models/saved_location.dart' show OpeningPeriod;
import '../utils/countries.dart';
import 'api_service.dart';
import 'location_service.dart';

class PlacePrediction {
  final String placeId;
  final String description;
  final String mainText;
  final String secondaryText;
  final int? distanceMeters;

  PlacePrediction({
    required this.placeId,
    required this.description,
    required this.mainText,
    required this.secondaryText,
    this.distanceMeters,
  });

  factory PlacePrediction.fromJson(Map<String, dynamic> json) {
    return PlacePrediction(
      placeId: json['place_id'],
      description: json['description'],
      mainText: json['structured_formatting']['main_text'] ?? '',
      secondaryText: json['structured_formatting']['secondary_text'] ?? '',
      distanceMeters: json['distance_meters'],
    );
  }
}

class PlaceDetails {
  final String name;
  final String address;
  final LatLng coordinates;

  /// Cover photo reference — equal to the first item of [photoReferences]
  /// when any photos are present. Kept as a separate field so older code
  /// paths and database columns that only carry one reference keep working.
  final String? photoReference;

  /// All available photo references for the in-card gallery.
  /// Empty when the place has no photos.
  final List<String> photoReferences;
  final int? photoWidth;
  final int? photoHeight;

  /// Combined HTML attributions across every fetched photo. Google's terms
  /// require attributions to be displayed alongside any photo we render.
  final List<String>? photoAttributions;

  /// ISO 3166-1 alpha-2 country code parsed from address_components, when
  /// available. Used to flag cross-country adds against a trip's tagged
  /// country.
  final String? countryCode;

  /// Google Places `place_id`. Captured here so add-paths can persist it
  /// alongside the other place metadata for later external-app handoff.
  final String? placeId;

  /// Per-day opening periods parsed from Google's `regular_opening_hours`.
  /// Null when the place has no hours data, or for paths that didn't request
  /// hours (e.g. lightweight Nearby Search results).
  final List<OpeningPeriod>? openingHours;

  /// Google's place types (e.g. "restaurant", "museum") — they feed the
  /// tag suggestion when the place is added. Empty when not requested.
  final List<String> types;

  /// Where the place sits inside its building, composed for display
  /// ("23/F · Shop 2301"); '' when Google lists nothing; null when the
  /// answer carried no address components at all.
  final String? floor;

  PlaceDetails({
    required this.name,
    required this.address,
    required this.coordinates,
    this.photoReference,
    List<String>? photoReferences,
    this.photoWidth,
    this.photoHeight,
    this.photoAttributions,
    this.countryCode,
    this.placeId,
    this.openingHours,
    List<String>? types,
    this.floor,
  })  : photoReferences = photoReferences ?? const [],
        types = types ?? const [];

  factory PlaceDetails.fromJson(Map<String, dynamic> json) {
    final geometry = json['geometry']['location'];
    final photos = parsePlacePhotos(json['photos']);

    return PlaceDetails(
      name: json['name'] ?? '',
      address: json['formatted_address'] ?? '',
      coordinates: LatLng(
        geometry['lat'].toDouble(),
        geometry['lng'].toDouble(),
      ),
      photoReference: photos.coverReference,
      photoReferences: photos.references,
      photoWidth: photos.width,
      photoHeight: photos.height,
      photoAttributions: photos.attributionsOrNull,
      countryCode: _extractCountryCode(json['address_components']),
      floor: placeFloorOf(
        components: json['address_components'],
        address: json['formatted_address'] as String?,
      ),
      placeId: json['place_id'] as String?,
      types: [
        for (final t in (json['types'] as List? ?? const [])) t.toString(),
      ],
      // Prefer `opening_hours` (regular weekly schedule) and fall back to
      // `current_opening_hours` (this-week's schedule, may include special
      // days). Both are legacy Contact-Data fields with identical shape;
      // some places populate only one of them.
      openingHours: _parseOpeningHours(
        json['opening_hours'] ?? json['current_opening_hours'],
      ),
    );
  }
}

/// The `photos` array of a Places response, reduced to what VoyZa keeps.
class ParsedPlacePhotos {
  /// Photo references in Google's order (most prominent first).
  final List<String> references;

  /// HTML attributions across the kept photos — Google requires them to be
  /// shown alongside the photos.
  final List<String> attributions;

  /// Pixel size of the first kept photo, when Google reported it.
  final int? width;
  final int? height;

  const ParsedPlacePhotos({
    required this.references,
    required this.attributions,
    this.width,
    this.height,
  });

  static const empty = ParsedPlacePhotos(references: [], attributions: []);

  String? get coverReference => references.isEmpty ? null : references.first;
  List<String>? get attributionsOrNull =>
      attributions.isEmpty ? null : attributions;
}

/// Parses a Places `photos` array (Place Details, Nearby/Text Search).
/// Entries without a usable `photo_reference` are dropped together with
/// their attributions. Tolerates a missing or malformed array.
ParsedPlacePhotos parsePlacePhotos(dynamic photos) {
  if (photos is! List) return ParsedPlacePhotos.empty;
  final refs = <String>[];
  final attributions = <String>[];
  int? width;
  int? height;
  for (final photo in photos) {
    if (photo is! Map) continue;
    final ref = photo['photo_reference'];
    if (ref is! String || ref.isEmpty) continue;
    refs.add(ref);
    width ??= (photo['width'] as num?)?.toInt();
    height ??= (photo['height'] as num?)?.toInt();
    final attrs = photo['html_attributions'];
    if (attrs is List) {
      for (final a in attrs) {
        attributions.add(a.toString());
      }
    }
  }
  return ParsedPlacePhotos(
    references: refs,
    attributions: attributions,
    width: width,
    height: height,
  );
}

/// How a photos-only Place Details lookup ended.
enum PlacePhotosStatus {
  /// Google answered with the place's current photos (possibly none).
  ok,

  /// Google no longer knows the place id.
  placeGone,

  /// Google refused the request (bad id, key restriction) — retrying soon
  /// won't help.
  denied,

  /// Google couldn't be asked (offline, timeout, quota) — nothing learned.
  unreached,
}

/// Outcome of [PlacesService.fetchPlacePhotos]. [refs] and [types] are
/// only meaningful for [PlacePhotosStatus.ok]; [types] is Google's place
/// type list, carried along so rows saved before types were stored can be
/// filled in by the same lookup.
class PlacePhotosResult {
  final PlacePhotosStatus status;
  final List<String> refs;
  final List<String>? attributions;
  final List<String>? types;

  const PlacePhotosResult.ok(this.refs, {this.attributions, this.types})
      : status = PlacePhotosStatus.ok;

  const PlacePhotosResult.placeGone()
      : status = PlacePhotosStatus.placeGone,
        refs = const [],
        attributions = null,
        types = null;

  const PlacePhotosResult.denied()
      : status = PlacePhotosStatus.denied,
        refs = const [],
        attributions = null,
        types = null;

  const PlacePhotosResult.unreached()
      : status = PlacePhotosStatus.unreached,
        refs = const [],
        attributions = null,
        types = null;
}

/// Parses Google's `opening_hours.periods` array into our [OpeningPeriod]
/// shape. Returns null when [hours] is null/malformed or has no usable
/// periods. Times are converted from `"HHMM"` strings to minutes since
/// midnight; days are passed through unchanged (Google's convention is
/// 0 = Sunday, which we adopt verbatim).
List<OpeningPeriod>? _parseOpeningHours(dynamic hours) {
  if (hours is! Map) return null;
  final periods = hours['periods'];
  if (periods is! List) return null;
  final out = <OpeningPeriod>[];
  for (final p in periods) {
    if (p is! Map) continue;
    final open = p['open'];
    if (open is! Map) continue;
    final openDay = open['day'];
    final openTime = open['time'];
    if (openDay is! int) continue;
    final openMinutes = _hhmmToMinutes(openTime);
    if (openMinutes == null) continue;

    int? closeDay;
    int? closeMinutes;
    final close = p['close'];
    if (close is Map) {
      final cd = close['day'];
      final cm = _hhmmToMinutes(close['time']);
      if (cd is int && cm != null) {
        closeDay = cd;
        closeMinutes = cm;
      }
    }

    out.add(OpeningPeriod(
      openDay: openDay,
      openMinutes: openMinutes,
      closeDay: closeDay,
      closeMinutes: closeMinutes,
    ));
  }
  return out.isEmpty ? null : out;
}

int? _hhmmToMinutes(dynamic raw) {
  if (raw is! String || raw.length < 4) return null;
  final h = int.tryParse(raw.substring(0, 2));
  final m = int.tryParse(raw.substring(2, 4));
  if (h == null || m == null) return null;
  if (h < 0 || h > 23 || m < 0 || m > 59) return null;
  return h * 60 + m;
}

/// Lightweight summary returned by Google Places Nearby Search. Carries
/// just enough to render a picker row (name, photo, distance, type) without
/// the per-place follow-up call that full [PlaceDetails] would require.
class NearbyPlace {
  final String placeId;
  final String name;
  final String vicinity;
  final LatLng coordinates;
  final String? photoReference;
  final List<String> photoReferences;
  final List<String>? photoAttributions;

  /// Primary type from Google's `types` array (e.g. "restaurant"). Useful
  /// for a one-line subtitle alongside the distance.
  final String? primaryType;

  /// All of Google's types for the place — they feed the tag suggestion.
  final List<String> types;

  /// Tag chosen (or suggested and left as is) in the nearby picker; null =
  /// no tag. Carried into the add so the picker's choice is what's saved.
  final String? tag;

  /// Haversine distance from the long-press coordinate, in meters.
  final double distanceMeters;

  const NearbyPlace({
    required this.placeId,
    required this.name,
    required this.vicinity,
    required this.coordinates,
    required this.distanceMeters,
    this.photoReference,
    this.photoReferences = const [],
    this.photoAttributions,
    this.primaryType,
    this.types = const [],
    this.tag,
  });

  /// Same place with [tag] (null = no tag) — the picker's per-row choice.
  NearbyPlace withTag(String? tag) => NearbyPlace(
        placeId: placeId,
        name: name,
        vicinity: vicinity,
        coordinates: coordinates,
        distanceMeters: distanceMeters,
        photoReference: photoReference,
        photoReferences: photoReferences,
        photoAttributions: photoAttributions,
        primaryType: primaryType,
        types: types,
        tag: tag,
      );

  static NearbyPlace? fromJson(
    Map<String, dynamic> json, {
    required LatLng origin,
  }) {
    final placeId = json['place_id'];
    final geometry = json['geometry'];
    if (placeId is! String || placeId.isEmpty || geometry is! Map) return null;
    final loc = geometry['location'];
    if (loc is! Map) return null;
    final lat = (loc['lat'] as num?)?.toDouble();
    final lng = (loc['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;

    final photos = parsePlacePhotos(json['photos']);

    String? primaryType;
    final types = json['types'];
    if (types is List && types.isNotEmpty) {
      // Skip the generic catch-all types so the subtitle is informative.
      const generic = {'point_of_interest', 'establishment', 'place'};
      for (final t in types) {
        if (t is String && !generic.contains(t)) {
          primaryType = t;
          break;
        }
      }
      primaryType ??= types.first is String ? types.first as String : null;
    }

    return NearbyPlace(
      placeId: placeId,
      name: (json['name'] as String?) ?? 'Unnamed place',
      vicinity: (json['vicinity'] as String?) ?? '',
      coordinates: LatLng(lat, lng),
      distanceMeters: _haversineMeters(origin, LatLng(lat, lng)),
      photoReference: photos.coverReference,
      photoReferences: photos.references,
      photoAttributions: photos.attributionsOrNull,
      primaryType: primaryType,
      types: [
        if (types is List)
          for (final t in types)
            if (t is String) t,
      ],
    );
  }
}

double _haversineMeters(LatLng a, LatLng b) {
  const earthRadius = 6371000.0;
  double toRad(double d) => d * math.pi / 180.0;
  final lat1 = toRad(a.latitude);
  final lat2 = toRad(b.latitude);
  final dLat = toRad(b.latitude - a.latitude);
  final dLng = toRad(b.longitude - a.longitude);
  final sLat = math.sin(dLat / 2);
  final sLng = math.sin(dLng / 2);
  final h = sLat * sLat + math.cos(lat1) * math.cos(lat2) * sLng * sLng;
  return 2 * earthRadius * math.atan2(math.sqrt(h), math.sqrt(1 - h));
}

/// Pulls the ISO-2 country code (e.g. "KH") out of a Google Places
/// address_components array. Returns null when the array is missing or
/// contains no entry of type "country".
/// The floor / unit a place occupies, from Google's address components:
/// the `floor` component ("23/F", "G/F", "2"), then `subpremise` ("Shop
/// 2301", "Unit 5"), then `room`, joined with a middle dot. A bare number
/// becomes "Floor 2". Returns '' when the components carry none of them
/// and null when there are no components to read (a failed or partial
/// answer), so a caller can tell "none" from "unknown".
String? placeFloorFromComponents(dynamic addressComponents) {
  if (addressComponents is! List) return null;
  String? floor, unit, room;
  for (final component in addressComponents) {
    if (component is! Map) continue;
    final types = component['types'];
    if (types is! List) continue;
    final name = (component['long_name'] ?? component['short_name']);
    if (name is! String || name.trim().isEmpty) continue;
    final text = name.trim();
    if (types.contains('floor')) {
      floor ??= text;
    } else if (types.contains('subpremise')) {
      unit ??= text;
    } else if (types.contains('room')) {
      room ??= text;
    }
  }
  if (floor != null && RegExp(r'^-?\d+$').hasMatch(floor)) {
    floor = 'Floor $floor';
  }
  final parts = [floor, unit, room].whereType<String>().toList();
  return parts.join(' · ');
}

/// The floor / unit of a place from its Place Details answer: the address
/// components first, then the address text. Google's component typing is
/// thin in many cities — Hong Kong addresses carry "Shop 20, 4/F" as a
/// `subpremise`, or only in the formatted address ("SHOP NO.G29 ON GROUND
/// FLOOR OF K11") — so both are read. '' = nothing found; null = there was
/// nothing to read.
String? placeFloorOf({dynamic components, String? address}) {
  final fromComponents = placeFloorFromComponents(components);
  if (fromComponents != null && fromComponents.isNotEmpty) {
    return fromComponents;
  }
  final fromAddress = address == null ? null : placeFloorFromAddress(address);
  if (fromAddress != null && fromAddress.isNotEmpty) return fromAddress;
  if (fromComponents == null && fromAddress == null) return null;
  return '';
}

final RegExp _floorInAddress = RegExp(
  r'\b(?:LG\d?|UG|G|M|B\d?|\d{1,3})\s*/\s*F\b'
  r'|\bLevel\s*\d{1,3}\b'
  r'|\b\d{1,3}(?:st|nd|rd|th)\s+floor\b'
  r'|\b(?:lower ground|upper ground|ground|basement|mezzanine)\s+floor\b'
  r'|\bbasement\b'
  r'|\d{1,3}\s*[樓楼]|地下|地庫|閣樓',
  caseSensitive: false,
);

final RegExp _unitInAddress = RegExp(
  r'\b(?:shop|unit|suite|room|kiosk|stall|flat|office)\s*(?:no\.?\s*)?'
  r'[A-Z]?\d{1,5}[A-Z]?(?:\s*[-–&]\s*[A-Z]?\d{1,5}[A-Z]?)?\b'
  r'|[A-Z]?\d{1,4}(?:[-–]\d{1,4})?\s*[舖鋪]',
  caseSensitive: false,
);

/// Floor / unit read out of a formatted address: the first floor-like
/// token ("4/F", "Level 2", "Ground Floor", "3樓", "地下") and the first
/// unit-like token ("Shop 20", "Unit 5B", "3-11舖"), joined with a middle
/// dot. '' when the text has neither. Tokens written in capitals are
/// title-cased.
String placeFloorFromAddress(String address) {
  String tidy(String t) {
    final squashed = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (squashed == squashed.toUpperCase() &&
        RegExp(r'[A-Z]{3,}').hasMatch(squashed)) {
      return squashed
          .split(' ')
          .map((w) =>
              w.isEmpty ? w : w[0].toUpperCase() + w.substring(1).toLowerCase())
          .join(' ');
    }
    return squashed;
  }

  final floor = _floorInAddress.firstMatch(address)?.group(0);
  final unit = _unitInAddress.firstMatch(address)?.group(0);
  final parts = [floor, unit].whereType<String>().map(tidy).toList();
  return parts.join(' · ');
}

String? _extractCountryCode(dynamic addressComponents) {
  if (addressComponents is! List) return null;
  for (final component in addressComponents) {
    if (component is! Map) continue;
    final types = component['types'];
    if (types is! List) continue;
    if (types.contains('country')) {
      final shortName = component['short_name'];
      if (shortName is String && shortName.isNotEmpty) {
        return shortName.toUpperCase();
      }
    }
  }
  return null;
}

/// The Nearby Search request could not be completed (offline, Google 5xx,
/// quota or key problem). Distinct from an empty result on purpose.
class NearbySearchException implements Exception {
  const NearbySearchException();

  @override
  String toString() => 'NearbySearchException: nearby search request failed';
}

class PlacesService {
  static Future<List<PlacePrediction>> searchPlaces(
    String query, {
    String? countryCodeOverride,
  }) async {
    if (query.isEmpty) return [];

    try {
      // Get current location to bias results and calculate distances
      final currentLocation = await LocationService.getApproximateLocation();
      // A trip-tagged country (override) takes precedence over the device
      // country so users planning a trip ahead of time see the destination
      // country first.
      final countryCode = countryCodeOverride?.toLowerCase() ??
          await LocationService.getCurrentCountryCode();

      String url =
          'https://maps.googleapis.com/maps/api/place/autocomplete/json'
          '?input=${Uri.encodeComponent(query)}'
          '&key=${ApiService.googlePlacesApiKey}';

      // Add location bias to prioritize nearby results
      if (currentLocation != null) {
        url +=
            '&location=${currentLocation.latitude},${currentLocation.longitude}';
        url += '&radius=50000'; // 50km radius
      }

      if (countryCode != null) {
        url += '&components=country:$countryCode';
      }

      final response = await ApiService.dio.get(url);
      final data = response.data;

      if (data['status'] != 'OK') return [];

      final predictions = data['predictions'] as List;
      final predictionsList = predictions
          .map((prediction) => PlacePrediction.fromJson(prediction))
          .toList();

      // If we have current location, fetch details for each prediction to calculate distance
      if (currentLocation != null && predictionsList.isNotEmpty) {
        final predictionsWithDistance = await Future.wait(
          predictionsList.map((prediction) async {
            try {
              final details = await getPlaceDetails(prediction.placeId);
              if (details != null) {
                // Calculate distance using Geolocator
                final distanceMeters = Geolocator.distanceBetween(
                  currentLocation.latitude,
                  currentLocation.longitude,
                  details.coordinates.latitude,
                  details.coordinates.longitude,
                ).round();

                return PlacePrediction(
                  placeId: prediction.placeId,
                  description: prediction.description,
                  mainText: prediction.mainText,
                  secondaryText: prediction.secondaryText,
                  distanceMeters: distanceMeters,
                );
              }
              return prediction;
            } catch (e) {
              debugPrint(
                  'Error calculating distance for ${prediction.placeId}: $e');
              return prediction;
            }
          }),
        );

        // Sort by distance (nearest first)
        predictionsWithDistance.sort((a, b) {
          if (a.distanceMeters == null && b.distanceMeters == null) return 0;
          if (a.distanceMeters == null) return 1;
          if (b.distanceMeters == null) return -1;
          return a.distanceMeters!.compareTo(b.distanceMeters!);
        });

        return predictionsWithDistance;
      }

      return predictionsList;
    } catch (e) {
      debugPrint('Error searching places: $e');
      return [];
    }
  }

  /// "Where to?" on the new-trip form: cities, regions and countries
  /// matching [query] (Place Autocomplete limited to `(regions)`), in
  /// Google's order. No location bias: a trip is usually somewhere else.
  /// Empty on any failure; the form then names the trip from the text.
  static Future<List<PlacePrediction>> searchDestinations(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    try {
      final url = 'https://maps.googleapis.com/maps/api/place/autocomplete/json'
          '?input=${Uri.encodeComponent(q)}'
          '&types=(regions)'
          '&key=${ApiService.googlePlacesApiKey}';
      final data = (await ApiService.dio.get(url)).data;
      if (data is! Map || data['status'] != 'OK') return const [];
      final predictions = data['predictions'];
      if (predictions is! List) return const [];
      return [
        for (final p in predictions)
          if (p is Map) PlacePrediction.fromJson(Map<String, dynamic>.from(p)),
      ];
    } catch (e) {
      debugPrint('searchDestinations failed: $e');
      return const [];
    }
  }

  /// Suggested places for a new trip: Google's famous sights in
  /// [destination] (Text Search "top sights in …", biased to [center]),
  /// in Google's own order, at most [limit]. One request. Empty on any
  /// failure: the add sheet then simply shows no suggestions.
  static Future<List<NearbyPlace>> searchTopSights(
    String destination,
    LatLng center, {
    int limit = 8,
  }) async {
    final name = destination.trim();
    if (name.isEmpty) return const [];
    try {
      final url = 'https://maps.googleapis.com/maps/api/place/textsearch/json'
          '?query=${Uri.encodeComponent('top sights in $name')}'
          '&location=${center.latitude},${center.longitude}'
          '&radius=30000'
          '&key=${ApiService.googlePlacesApiKey}';
      final raw = (await ApiService.dio.get(url)).data;
      if (raw is! Map || raw['status'] != 'OK') return const [];
      final results = raw['results'];
      if (results is! List) return const [];
      final out = <NearbyPlace>[];
      for (final r in results) {
        if (r is! Map) continue;
        final json = Map<String, dynamic>.from(r);
        if (json['vicinity'] == null && json['formatted_address'] != null) {
          json['vicinity'] = json['formatted_address'];
        }
        final place = NearbyPlace.fromJson(json, origin: center);
        if (place != null) out.add(place);
        if (out.length >= limit) break;
      }
      return out;
    } catch (e) {
      debugPrint('searchTopSights failed: $e');
      return const [];
    }
  }

  /// Search places with pagination support
  /// Uses Text Search API for better pagination control
  static Future<List<PlacePrediction>> searchPlacesPaginated(
    String query, {
    int offset = 0,
    int limit = 5,
    String? countryCodeOverride,
  }) async {
    if (query.isEmpty) return [];

    try {
      // Get current location and country for filtering
      final currentLocation = await LocationService.getApproximateLocation();
      // A trip-tagged country (override) takes precedence over the device
      // country so users planning a trip ahead of time see the destination
      // country first.
      final countryCode = countryCodeOverride?.toLowerCase() ??
          await LocationService.getCurrentCountryCode();

      // Text Search's `region` parameter is only a soft bias — Google may
      // still return results from other countries. To make the override
      // actually prioritize the chosen country, we fold the country *name*
      // into the query string itself when an override is provided. This is
      // what users do manually ("pizza Cambodia") and gets a strong bias.
      final overrideCountry = countryCodeOverride == null
          ? null
          : findCountryByCode(countryCodeOverride);
      final effectiveQuery =
          overrideCountry != null ? '$query ${overrideCountry.name}' : query;

      // Use Text Search API which supports better pagination
      String url = 'https://maps.googleapis.com/maps/api/place/textsearch/json'
          '?query=${Uri.encodeComponent(effectiveQuery)}'
          '&key=${ApiService.googlePlacesApiKey}';

      // Add location bias
      if (currentLocation != null) {
        url +=
            '&location=${currentLocation.latitude},${currentLocation.longitude}';
        url += '&radius=50000'; // 50km radius
      }

      // Add country restriction
      if (countryCode != null) {
        url += '&region=$countryCode';
      }

      final response = await ApiService.dio.get(url);
      final data = response.data;

      if (data['status'] != 'OK' && data['status'] != 'ZERO_RESULTS') {
        return [];
      }

      final results = (data['results'] as List?) ?? [];

      // Apply pagination manually (skip offset, take limit)
      final paginatedResults = results.skip(offset).take(limit).toList();

      // Convert to PlacePrediction format
      final predictions = <PlacePrediction>[];

      for (final result in paginatedResults) {
        try {
          final placeId = result['place_id'] as String;
          final name = result['name'] as String? ?? '';
          final address = result['formatted_address'] as String? ?? '';
          final geometry = result['geometry'];
          final location = geometry?['location'];

          int? distanceMeters;
          if (currentLocation != null && location != null) {
            final lat = (location['lat'] as num?)?.toDouble();
            final lng = (location['lng'] as num?)?.toDouble();
            if (lat != null && lng != null) {
              distanceMeters = Geolocator.distanceBetween(
                currentLocation.latitude,
                currentLocation.longitude,
                lat,
                lng,
              ).round();
            }
          }

          predictions.add(PlacePrediction(
            placeId: placeId,
            description: '$name, $address',
            mainText: name,
            secondaryText: address,
            distanceMeters: distanceMeters,
          ));
        } catch (e) {
          debugPrint('Error parsing search result: $e');
          continue;
        }
      }

      // Sort: when a country override is set, results whose address contains
      // the country name come first; within each group, sort by distance.
      // This is a belt-and-suspenders pass on top of the query-string trick
      // above — Google still occasionally interleaves out-of-country hits
      // when its name matches strongly.
      final countryName = overrideCountry?.name.toLowerCase();
      int distanceCompare(PlacePrediction a, PlacePrediction b) {
        if (a.distanceMeters == null && b.distanceMeters == null) return 0;
        if (a.distanceMeters == null) return 1;
        if (b.distanceMeters == null) return -1;
        return a.distanceMeters!.compareTo(b.distanceMeters!);
      }

      bool matchesCountry(PlacePrediction p) {
        if (countryName == null) return false;
        return p.secondaryText.toLowerCase().contains(countryName);
      }

      predictions.sort((a, b) {
        if (countryName != null) {
          final aMatch = matchesCountry(a);
          final bMatch = matchesCountry(b);
          if (aMatch != bMatch) return aMatch ? -1 : 1;
        }
        return distanceCompare(a, b);
      });

      return predictions;
    } catch (e) {
      debugPrint('Error searching places (paginated): $e');
      return [];
    }
  }

  static Future<PlaceDetails?> getPlaceDetails(String placeId) async {
    try {
      // Legacy Places Details endpoint. Both `opening_hours` and
      // `current_opening_hours` are valid legacy Contact-Data fields
      // (`regular_opening_hours` is NOT — that one is Places API v1 only,
      // and including it makes Google return INVALID_REQUEST for the whole
      // request). We request both: some places only populate one or the
      // other, and falling back gives the parser a second chance.
      //
      // Note: `opening_hours` lives in the Contact Data SKU tier — your
      // Places API key must have it enabled for hours to come back. If hours
      // are silently absent for every place, that's the most likely cause;
      // the diagnostic prints below will say so.
      final url = 'https://maps.googleapis.com/maps/api/place/details/json'
          '?place_id=$placeId'
          '&fields=name,formatted_address,geometry,photos,address_components,'
          'opening_hours,current_opening_hours,types'
          '&key=${ApiService.googlePlacesApiKey}';

      final response = await ApiService.dio.get(url);
      final data = response.data;

      final status = data['status'];
      if (status != 'OK') {
        // Don't swallow non-OK silently — every previous capture-path
        // regression looked like "things just stopped working" because we
        // returned null with no log.
        debugPrint(
            'getPlaceDetails($placeId): status=$status, error=${data['error_message']}');
        return null;
      }

      final result = data['result'];
      if (kDebugMode) {
        final hasOpen = result['opening_hours'] != null;
        final hasCurrent = result['current_opening_hours'] != null;
        if (!hasOpen && !hasCurrent) {
          debugPrint(
              'getPlaceDetails($placeId): no opening_hours in response — '
              'either this place has no hours data on Google, or the '
              "API key's Contact Data SKU is not enabled.");
        }
      }
      return PlaceDetails.fromJson(result);
    } catch (e) {
      debugPrint('Error getting place details: $e');
      return null;
    }
  }

  /// Photos-only Place Details lookup used to renew a stop's photo
  /// references (Google's are temporary — see PlacePhotoRefreshService).
  /// Requests just the `photos` field, so it bills as Basic data rather
  /// than the Contact-tier lookup [getPlaceDetails] does for hours.
  ///
  /// Never throws: the result's status says whether Google answered,
  /// refused, lost the place, or couldn't be reached at all — callers must
  /// not read "unreached" as "no photos".
  /// The floor / unit of [placeId] (see [placeFloorFromComponents]): ''
  /// when Google lists none, null when the request failed. Address
  /// components only — Basic Data, the cheapest Place Details field set.
  static Future<String?> fetchPlaceFloor(String placeId) async {
    try {
      final url = 'https://maps.googleapis.com/maps/api/place/details/json'
          '?place_id=$placeId'
          '&fields=address_components,formatted_address'
          '&key=${ApiService.googlePlacesApiKey}';
      final response = await ApiService.dio.get(url);
      final data = response.data;
      if (data is! Map || data['status'] != 'OK') {
        debugPrint(
            'fetchPlaceFloor($placeId): status=${data is Map ? data['status'] : '?'}');
        return null;
      }
      final result = data['result'];
      return placeFloorOf(
            components: result is Map ? result['address_components'] : null,
            address:
                result is Map ? result['formatted_address'] as String? : null,
          ) ??
          '';
    } catch (e) {
      debugPrint('fetchPlaceFloor($placeId): $e');
      return null;
    }
  }

  static Future<PlacePhotosResult> fetchPlacePhotos(String placeId) async {
    try {
      // `types` rides along with the photos: both are Basic fields, so the
      // request costs the same, and rows saved before place types were
      // stored get theirs on their next photo renewal.
      final url = 'https://maps.googleapis.com/maps/api/place/details/json'
          '?place_id=$placeId'
          '&fields=photos,types'
          '&key=${ApiService.googlePlacesApiKey}';
      final response = await ApiService.dio.get(url);
      final data = response.data;
      if (data is! Map) return const PlacePhotosResult.unreached();

      final status = data['status'];
      switch (status) {
        case 'OK':
          final result = data['result'];
          final photos =
              parsePlacePhotos(result is Map ? result['photos'] : null);
          final rawTypes = result is Map ? result['types'] : null;
          return PlacePhotosResult.ok(
            photos.references,
            attributions: photos.attributionsOrNull,
            types: rawTypes is List
                ? [for (final t in rawTypes) t.toString()]
                : null,
          );
        case 'NOT_FOUND':
        case 'ZERO_RESULTS':
          return const PlacePhotosResult.placeGone();
        case 'INVALID_REQUEST':
        case 'REQUEST_DENIED':
          debugPrint('fetchPlacePhotos($placeId): status=$status, '
              'error=${data['error_message']}');
          return const PlacePhotosResult.denied();
        default:
          // OVER_QUERY_LIMIT, UNKNOWN_ERROR — transient.
          debugPrint('fetchPlacePhotos($placeId): status=$status, '
              'error=${data['error_message']}');
          return const PlacePhotosResult.unreached();
      }
    } catch (e) {
      debugPrint('fetchPlacePhotos($placeId): $e');
      return const PlacePhotosResult.unreached();
    }
  }

  /// Geocode an address string to get PlaceDetails
  static Future<PlaceDetails?> getPlaceFromAddress(String address) async {
    try {
      final url = 'https://maps.googleapis.com/maps/api/geocode/json'
          '?address=${Uri.encodeComponent(address)}'
          '&key=${ApiService.googleMapsApiKey}';

      final response = await ApiService.dio.get(url);
      final data = response.data;

      if (data['status'] != 'OK' || data['results'].isEmpty) return null;

      final result = data['results'][0];
      final location = result['geometry']['location'];
      final lat = location['lat'] as double;
      final lng = location['lng'] as double;

      String name = address;
      final addressComponents = result['address_components'] as List;
      for (final component in addressComponents) {
        final types = component['types'] as List;
        if (types.contains('establishment') ||
            types.contains('point_of_interest') ||
            types.contains('premise')) {
          name = component['long_name'];
          break;
        }
      }

      // Best-effort enrichment: pull photo references via Place Details when
      // the geocode hit carries a place_id. The geocoding endpoint itself
      // never returns photos.
      final placeId = result['place_id'] as String?;
      final enriched =
          placeId == null ? null : await _safeGetPlaceDetails(placeId);

      return PlaceDetails(
        name: name,
        address: result['formatted_address'] ?? address,
        coordinates: LatLng(lat, lng),
        countryCode: _extractCountryCode(addressComponents),
        photoReference: enriched?.photoReference,
        photoReferences: enriched?.photoReferences,
        photoWidth: enriched?.photoWidth,
        photoHeight: enriched?.photoHeight,
        photoAttributions: enriched?.photoAttributions,
        openingHours: enriched?.openingHours,
        types: enriched?.types,
      );
    } catch (e) {
      debugPrint('Error geocoding address: $e');
      return null;
    }
  }

  /// Wraps [getPlaceDetails] so callers can opportunistically enrich a
  /// geocoded result with photos without aborting the whole flow on failure.
  static Future<PlaceDetails?> _safeGetPlaceDetails(String placeId) async {
    try {
      return await getPlaceDetails(placeId);
    } catch (_) {
      return null;
    }
  }

  /// Returns POIs within [radiusMeters] of [center]. Each result carries a
  /// `distanceMeters` derived from the haversine distance to [center] so
  /// callers can sort/display proximity without an extra round trip.
  ///
  /// Coverage strategy. Google's Nearby Search caps any single response at
  /// 20 results, ranked by prominence — in dense areas this silently drops
  /// most cafes / shops / small attractions even when they sit closer to
  /// the press point than the 20 winners. To work around the cap we do an
  /// initial unfiltered query and, IF that page hits the 20-result limit
  /// (a reliable "dense area" signal), fan out across a small set of
  /// `type=` filters in parallel. Each typed call returns its own 20-row
  /// page, so 8 filters surface up to ~160 distinct POIs once we dedupe
  /// by place_id. Sparse / rural press points cost a single call as
  /// before.
  ///
  /// We deliberately do NOT call `getPlaceDetails` per-result here — that
  /// would be 20×+ the cost of the Nearby Search calls. Photo refs from
  /// Nearby Search work directly with the Photos endpoint, so the picker
  /// can render thumbnails without follow-ups; per-place enrichment (full
  /// address, more photos, country code) only happens when the user
  /// actually selects a POI to add.
  ///
  /// Throws [NearbySearchException] when the request itself failed (offline,
  /// a Google 5xx, quota / key errors) so callers can show "couldn't load"
  /// with a retry instead of a misleading "no places here". Failures of the
  /// supplementary typed pages are tolerated — the unfiltered page is still
  /// a valid answer.
  static Future<List<NearbyPlace>> searchNearbyPlaces(
    LatLng center, {
    required int radiusMeters,
  }) async {
    final initial = await _nearbySearchPage(center, radiusMeters, null);
    if (initial == null) throw const NearbySearchException();

    // Sparse area — the single page returned everything Google had. No
    // need to spend more API calls.
    if (initial.length < 20) {
      return _dedupeAndSortNearby(initial, center, radiusMeters);
    }

    // Dense area. Fan out across the categories most relevant to a trip
    // planner; each filter returns its own 20-row page from a different
    // prominence pool, so the union covers the area far more thoroughly
    // than the default ranking alone. Ordering matters only for tie-break
    // dedupe (first occurrence wins) — keep "tourist_attraction" early so
    // landmarks keep their richer metadata if they appear in two pages.
    const supplementaryTypes = <String>[
      'tourist_attraction',
      'restaurant',
      'cafe',
      'bar',
      'lodging',
      'shopping_mall',
      'store',
      'museum',
      'park',
    ];

    final extraPages = await Future.wait(
      supplementaryTypes.map((t) => _nearbySearchPage(center, radiusMeters, t)),
    );

    final all = <NearbyPlace>[...initial];
    for (final page in extraPages) {
      all.addAll(page ?? const []);
    }
    return _dedupeAndSortNearby(all, center, radiusMeters);
  }

  /// Dedupes by place_id (first occurrence wins), drops anything outside
  /// the requested radius — Nearby Search occasionally returns places a
  /// few meters past the circle — and sorts by ascending distance.
  static List<NearbyPlace> _dedupeAndSortNearby(
    List<NearbyPlace> raw,
    LatLng center,
    int radiusMeters,
  ) {
    final seen = <String, NearbyPlace>{};
    for (final p in raw) {
      if (p.placeId.isEmpty) continue;
      if (p.distanceMeters > radiusMeters) continue;
      seen.putIfAbsent(p.placeId, () => p);
    }
    final out = seen.values.toList()
      ..sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    return out;
  }

  /// One Nearby Search request — optionally narrowed by `type`. Returns
  /// null when the request FAILED (network, non-OK status) and a list —
  /// possibly empty, on ZERO_RESULTS — when Google actually answered, so
  /// the caller can tell "nothing here" from "couldn't ask".
  static Future<List<NearbyPlace>?> _nearbySearchPage(
    LatLng center,
    int radiusMeters,
    String? type,
  ) async {
    try {
      final buf = StringBuffer(
        'https://maps.googleapis.com/maps/api/place/nearbysearch/json'
        '?location=${center.latitude},${center.longitude}'
        '&radius=$radiusMeters'
        '&key=${ApiService.googlePlacesApiKey}',
      );
      if (type != null && type.isNotEmpty) buf.write('&type=$type');

      final response = await ApiService.dio.get(buf.toString());
      final data = response.data;
      final status = data['status'];
      if (status != 'OK' && status != 'ZERO_RESULTS') {
        debugPrint(
            'searchNearbyPlaces: non-OK status $status (type=${type ?? "*"})');
        return null;
      }
      final results = data['results'] as List? ?? const [];
      final out = <NearbyPlace>[];
      for (final r in results) {
        if (r is! Map) continue;
        final place = NearbyPlace.fromJson(
          Map<String, dynamic>.from(r),
          origin: center,
        );
        if (place != null) out.add(place);
      }
      return out;
    } catch (e) {
      debugPrint('searchNearbyPlaces failed (type=${type ?? "*"}): $e');
      return null;
    }
  }

  /// Name search around the long-press point, for the Nearby picker's
  /// search box. [searchNearbyPlaces] answers "what's around here?" with
  /// at most 20 prominent places per category, so a specific café or shop
  /// the user knows is right there is often NOT in that list — while the
  /// search bar finds it, because the search bar is a name search. This is
  /// that same Text Search, biased to [center] and [radiusMeters].
  ///
  /// The bias is soft — a unique name may come back from further out — so
  /// results are sorted by distance from [center] and each carries its
  /// `distanceMeters`; the picker shows that distance rather than hiding
  /// anything, since the user typed the name on purpose.
  ///
  /// Throws [NearbySearchException] when the request itself failed, like
  /// [searchNearbyPlaces]; an empty list means Google had no match.
  static Future<List<NearbyPlace>> searchNearbyByText(
    String query,
    LatLng center, {
    required int radiusMeters,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final url = 'https://maps.googleapis.com/maps/api/place/textsearch/json'
        '?query=${Uri.encodeComponent(q)}'
        '&location=${center.latitude},${center.longitude}'
        '&radius=$radiusMeters'
        '&key=${ApiService.googlePlacesApiKey}';
    Map<String, dynamic>? data;
    try {
      final raw = (await ApiService.dio.get(url)).data;
      if (raw is Map) data = Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('searchNearbyByText failed: $e');
      throw const NearbySearchException();
    }
    final status = data?['status'];
    if (data == null || (status != 'OK' && status != 'ZERO_RESULTS')) {
      debugPrint('searchNearbyByText: non-OK status $status');
      throw const NearbySearchException();
    }
    final results = data['results'] as List? ?? const [];
    final out = <NearbyPlace>[];
    for (final r in results) {
      if (r is! Map) continue;
      final json = Map<String, dynamic>.from(r);
      // Text Search says `formatted_address` where Nearby Search says
      // `vicinity`; the tile's subtitle reads the latter.
      if (json['vicinity'] == null && json['formatted_address'] != null) {
        json['vicinity'] = json['formatted_address'];
      }
      final place = NearbyPlace.fromJson(json, origin: center);
      if (place != null) out.add(place);
    }
    out.sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    return out;
  }

  /// City-level reverse geocode: the locality (falling back to the level-1
  /// administrative area) containing [coordinates], or null when Google has
  /// neither. Used to NAME auto-detected city clusters — display only,
  /// never persisted. `result_type` keeps the response tiny.
  static Future<String?> getLocalityFromCoordinates(LatLng coordinates) async {
    try {
      final url = 'https://maps.googleapis.com/maps/api/geocode/json'
          '?latlng=${coordinates.latitude},${coordinates.longitude}'
          '&result_type=locality|administrative_area_level_1'
          '&key=${ApiService.googleMapsApiKey}';
      final response = await ApiService.dio.get(url);
      final data = response.data;
      if (data['status'] != 'OK' || (data['results'] as List).isEmpty) {
        return null;
      }
      String? locality;
      String? adminArea;
      for (final result in data['results'] as List) {
        for (final component in result['address_components'] as List) {
          final types = (component['types'] as List).cast<Object?>();
          if (types.contains('locality')) {
            locality ??= component['long_name'] as String?;
          } else if (types.contains('administrative_area_level_1')) {
            adminArea ??= component['long_name'] as String?;
          }
        }
      }
      return locality ?? adminArea;
    } catch (e) {
      debugPrint('Error reverse-geocoding locality: $e');
      return null;
    }
  }

  /// Country-level reverse geocode: the ISO-2 code of the country that
  /// contains [coordinates], or null when Google can't say. With
  /// `result_type=country` the answer is a single component — the cheapest
  /// "which country is this?" there is (no Place Details enrichment, unlike
  /// [getPlaceFromCoordinates]). Used by CountryMatchService to gate
  /// "Route from my location".
  static Future<String?> getCountryCodeFromCoordinates(
      LatLng coordinates) async {
    try {
      final url = 'https://maps.googleapis.com/maps/api/geocode/json'
          '?latlng=${coordinates.latitude},${coordinates.longitude}'
          '&result_type=country'
          '&key=${ApiService.googleMapsApiKey}';
      final response = await ApiService.dio.get(url);
      final data = response.data;
      if (data['status'] != 'OK' || (data['results'] as List).isEmpty) {
        return null;
      }
      for (final result in data['results'] as List) {
        final code = _extractCountryCode(result['address_components']);
        if (code != null) return code;
      }
      return null;
    } catch (e) {
      debugPrint('Error reverse-geocoding country: $e');
      return null;
    }
  }

  static Future<PlaceDetails?> getPlaceFromCoordinates(
      LatLng coordinates) async {
    try {
      final url = 'https://maps.googleapis.com/maps/api/geocode/json'
          '?latlng=${coordinates.latitude},${coordinates.longitude}'
          '&key=${ApiService.googleMapsApiKey}';

      final response = await ApiService.dio.get(url);
      final data = response.data;

      if (data['status'] != 'OK' || data['results'].isEmpty) {
        // Return a generic location if geocoding fails
        return PlaceDetails(
          name: 'Pinned Location',
          address:
              '${coordinates.latitude.toStringAsFixed(6)}, ${coordinates.longitude.toStringAsFixed(6)}',
          coordinates: coordinates,
        );
      }

      final result = data['results'][0];
      String name = 'Pinned Location';

      // Try to get a meaningful name from the result
      final addressComponents = result['address_components'] as List;
      for (final component in addressComponents) {
        final types = component['types'] as List;
        if (types.contains('establishment') ||
            types.contains('point_of_interest') ||
            types.contains('premise')) {
          name = component['long_name'];
          break;
        }
      }

      // If no establishment name found, use the first address component
      if (name == 'Pinned Location' && addressComponents.isNotEmpty) {
        name = addressComponents[0]['long_name'] ?? 'Pinned Location';
      }

      // Best-effort: enrich with photos via Place Details lookup.
      final placeId = result['place_id'] as String?;
      final enriched =
          placeId == null ? null : await _safeGetPlaceDetails(placeId);

      return PlaceDetails(
        name: name,
        address: result['formatted_address'] ?? '',
        coordinates: coordinates,
        countryCode: _extractCountryCode(addressComponents),
        photoReference: enriched?.photoReference,
        photoReferences: enriched?.photoReferences,
        photoWidth: enriched?.photoWidth,
        photoHeight: enriched?.photoHeight,
        photoAttributions: enriched?.photoAttributions,
        placeId: placeId,
        openingHours: enriched?.openingHours,
      );
    } catch (e) {
      debugPrint('Error getting place from coordinates: $e');
      // Return a generic location if there's an error
      return PlaceDetails(
        name: 'Pinned Location',
        address:
            '${coordinates.latitude.toStringAsFixed(6)}, ${coordinates.longitude.toStringAsFixed(6)}',
        coordinates: coordinates,
      );
    }
  }
}
