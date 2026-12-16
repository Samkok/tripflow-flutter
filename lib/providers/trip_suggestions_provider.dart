import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../services/places_gateway.dart';
import '../services/places_service.dart';

/// Where a new trip goes, as picked on the new-trip form's "Where to?".
class TripDestination {
  const TripDestination({required this.name, required this.center});

  /// "Kyoto", as Google names it.
  final String name;
  final LatLng center;
}

/// Trips created in this session as a traveller's FIRST trip, with their
/// destination: their add sheet shows "Popular in <destination>". Kept for
/// the app session only (the plan: real places for the traveller's own
/// destination, shown on the first trip; nothing is stored).
final firstTripDestinationsProvider =
    StateProvider<Map<String, TripDestination>>((_) => const {});

/// The suggested places of a first trip: about eight of Google's famous
/// sights at its destination, asked once per trip and kept for the session.
/// Empty for any other trip, and when Google has none.
final tripSuggestionsProvider =
    FutureProvider.family<List<NearbyPlace>, String>((ref, tripId) async {
  final destination =
      ref.watch(firstTripDestinationsProvider.select((all) => all[tripId]));
  if (destination == null) return const [];
  return ref
      .read(placesGatewayProvider)
      .topSights(destination.name, destination.center);
});
