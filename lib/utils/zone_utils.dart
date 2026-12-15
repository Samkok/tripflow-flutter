import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import '../models/location_model.dart';

/// One area on the map (flow plan 4.3, "Areas and Nearby"): two or more
/// of the day's places within the area distance of each other, drawn as a
/// circle. [id] is the circle's id.
class MapArea {
  const MapArea({
    required this.id,
    required this.places,
    required this.center,
    required this.radius,
  });

  final String id;
  final List<LocationModel> places;
  final LatLng center;
  final double radius;

  /// The longest straight line between two of its places, in metres.
  double get acrossMeters {
    var best = 0.0;
    for (var i = 0; i < places.length; i++) {
      for (var j = i + 1; j < places.length; j++) {
        final a = places[i].coordinates;
        final b = places[j].coordinates;
        final d = Geolocator.distanceBetween(
            a.latitude, a.longitude, b.latitude, b.longitude);
        if (d > best) best = d;
      }
    }
    return best;
  }

  /// Minutes to walk across it: the straight line plus a third for the
  /// streets, at 80 m a minute (about 4.8 km/h). At least one.
  int get walkMinutesAcross => math.max(1, (acrossMeters * 1.3 / 80).round());

  /// The place nearest its middle, to name it by ("Around Nijō Castle").
  LocationModel get middlePlace {
    var best = places.first;
    var bestMeters = double.infinity;
    for (final p in places) {
      final d = Geolocator.distanceBetween(center.latitude, center.longitude,
          p.coordinates.latitude, p.coordinates.longitude);
      if (d < bestMeters) {
        bestMeters = d;
        best = p;
      }
    }
    return best;
  }
}

class ZoneUtils {
  // A palette of distinct, visually appealing colors for the zones.
  static final List<Color> _zoneColors = [
    Colors.blue.shade300,
    Colors.green.shade300,
    Colors.purple.shade300,
    Colors.orange.shade300,
    Colors.teal.shade300,
    Colors.pink.shade300,
  ];

  /// The areas among [locations]: groups of 2+ places within
  /// [proximityThreshold] of each other, with the circle each is drawn as.
  static List<MapArea> areasFor(
    List<LocationModel> locations,
    double proximityThreshold,
  ) {
    if (locations.isEmpty) return const [];
    final clusters = clusterLocations(locations, proximityThreshold);
    return [
      for (var i = 0; i < clusters.length; i++)
        if (clusters[i].length >= 2)
          if (_createZoneCircle(clusters[i], i) case final c?)
            MapArea(
              id: c.circleId.value,
              places: clusters[i],
              center: c.center,
              radius: c.radius,
            ),
    ];
  }

  /// The circle drawn for [area] (same look as [getZoneCircles]).
  static Circle circleFor(MapArea area, {VoidCallback? onTap}) {
    final index = int.tryParse(area.id.replaceFirst('zone_', '')) ?? 0;
    final color = _zoneColors[index % _zoneColors.length];
    return Circle(
      circleId: CircleId(area.id),
      center: area.center,
      radius: area.radius,
      fillColor: color.withValues(alpha: 0.25),
      strokeColor: color.withValues(alpha: 0.8),
      strokeWidth: 4,
      consumeTapEvents: onTap != null,
      onTap: onTap,
    );
  }

  /// Generates zone polygons around clusters of nearby locations
  static Set<Circle> getZoneCircles(
    List<LocationModel> locations,
    double proximityThreshold,
  ) {
    if (locations.isEmpty) return {};

    // Group locations into clusters based on proximity
    final clusters = clusterLocations(locations, proximityThreshold);

    // Generate circles only for clusters with 2+ locations. A lone pin
    // doesn't represent a "zone" — drawing a circle around a single pin
    // is visual noise and obscures the pin itself.
    final Set<Circle> circles = {};

    for (int i = 0; i < clusters.length; i++) {
      final cluster = clusters[i];
      if (cluster.length < 2) continue;
      final circle = _createZoneCircle(cluster, i);
      if (circle != null) {
        circles.add(circle);
      }
    }

    return circles;
  }

  /// Clusters locations based on proximity threshold using a simple distance-based algorithm
  static List<List<LocationModel>> clusterLocations(
    List<LocationModel> locations,
    double proximityThreshold,
  ) {
    final List<List<LocationModel>> clusters = [];
    final Set<String> processedIds = {};

    for (final location in locations) {
      if (processedIds.contains(location.id)) continue;

      // Start a new cluster with this location
      final List<LocationModel> cluster = [location];
      processedIds.add(location.id);

      // Find all locations within proximity threshold of any location in the cluster
      bool foundNewLocation = true;
      while (foundNewLocation) {
        foundNewLocation = false;

        for (final unprocessedLocation in locations) {
          if (processedIds.contains(unprocessedLocation.id)) continue;

          // Check if this location is close to any location in the current cluster
          bool isCloseToCluster = false;
          for (final clusterLocation in cluster) {
            final distance = Geolocator.distanceBetween(
              clusterLocation.coordinates.latitude,
              clusterLocation.coordinates.longitude,
              unprocessedLocation.coordinates.latitude,
              unprocessedLocation.coordinates.longitude,
            );

            if (distance <= proximityThreshold) {
              isCloseToCluster = true;
              break;
            }
          }

          if (isCloseToCluster) {
            cluster.add(unprocessedLocation);
            processedIds.add(unprocessedLocation.id);
            foundNewLocation = true;
          }
        }
      }

      clusters.add(cluster);
    }

    return clusters;
  }

  /// Calculates the geographical center (centroid) of a list of locations.
  static LatLng getClusterCenter(List<LocationModel> cluster) {
    if (cluster.isEmpty) {
      throw ArgumentError("Cannot get the center of an empty cluster.");
    }
    double sumLat = 0, sumLng = 0;
    for (final loc in cluster) {
      sumLat += loc.coordinates.latitude;
      sumLng += loc.coordinates.longitude;
    }
    return LatLng(sumLat / cluster.length, sumLng / cluster.length);
  }

  /// Creates a circle that encloses a cluster of locations.
  static Circle? _createZoneCircle(List<LocationModel> cluster, int index) {
    if (cluster.isEmpty) return null;

    final points = cluster.map((loc) => loc.coordinates).toList();

    // Calculate the center of the cluster (centroid)
    final center = getClusterCenter(cluster);
    // Find the farthest point from the center to determine the radius
    double maxDistance = 0;
    for (final point in points) {
      final distance = Geolocator.distanceBetween(
          center.latitude, center.longitude, point.latitude, point.longitude);
      if (distance > maxDistance) {
        maxDistance = distance;
      }
    }

    // Add padding to the radius
    final radius = maxDistance + 100; // Reduced 50m padding for a tighter fit

    // Select a color from the palette based on the index, cycling through if needed.
    final color = _zoneColors[index % _zoneColors.length];

    return Circle(
      circleId: CircleId('zone_$index'),
      center: center,
      radius: radius,
      fillColor: color.withValues(alpha: 0.25), // Softer fill
      strokeColor: color.withValues(alpha: 0.8), // Stronger stroke
      strokeWidth: 4,
    );
  }

  /// Converts a Circle's center and radius into a list of LatLng points for a Polygon.
  static List<LatLng> circleToPolygon(LatLng center, double radius,
      {int points = 64}) {
    final List<LatLng> polygonPoints = [];
    const double earthRadius = 6378137.0; // Earth's radius in meters

    // Convert center latitude to radians
    final double lat = center.latitude * (math.pi / 180);
    final double lng = center.longitude * (math.pi / 180);

    for (int i = 0; i < points; i++) {
      final double angle = (i / points) * 2 * math.pi;

      // Calculate the new point's coordinates
      final double pointLat = math.asin(
          math.sin(lat) * math.cos(radius / earthRadius) +
              math.cos(lat) * math.sin(radius / earthRadius) * math.cos(angle));
      final double pointLng = lng +
          math.atan2(
              math.sin(angle) * math.sin(radius / earthRadius) * math.cos(lat),
              math.cos(radius / earthRadius) -
                  math.sin(lat) * math.sin(pointLat));

      polygonPoints
          .add(LatLng(pointLat * (180 / math.pi), pointLng * (180 / math.pi)));
    }
    return polygonPoints;
  }
}
