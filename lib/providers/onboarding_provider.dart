import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One-shot request to switch MainScreen's bottom tab (0 = Trips, 1 = Map,
/// 2 = Settings). Set by flows that should land the user on a specific tab
/// (e.g. activating a trip → Map); MainScreen listens, switches, and resets
/// to null.
final mainTabRequestProvider = StateProvider<int?>((_) => null);

/// The CURRENTLY selected MainScreen tab. IndexedStack builds all children
/// offstage, so MapScreen can't infer its own visibility — MainScreen feeds
/// this from every place _selectedIndex changes (tap, tab request, initial
/// anonymous map-first default).
final selectedTabIndexProvider = StateProvider<int>((_) => 0);

/// Bumped by MainScreen once its startup prompts (consent, tracking) have
/// resolved, and again after a sign-in sync. A launch that is already on the
/// Map tab gets no tab event, so this is the map's "nothing covers me now"
/// signal for its first location reading.
final startupPromptsResolvedProvider = StateProvider<int>((_) => 0);
