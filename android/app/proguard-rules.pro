# =====================================================================
# ProGuard / R8 rules for VoyZa release builds.
#
# Keep this file narrow. Play scores how much of the DEX code R8 may
# optimize, rename and remove (Android vitals: "DEX code optimization")
# and from February 2027 asks for at least 25% in each. A whole-package
# rule such as `-keep class com.google.android.gms.** { *; }` counts
# against all three: before 2026-11-29 this file had a dozen of them and
# the app scored 20%.
#
# Flutter, Firebase, Play services, Google Maps, RevenueCat, the Meta SDK
# and the Kotlin/AndroidX libraries ship their own consumer rules. The
# Flutter engine marks the classes its native code calls with @Keep, and
# plugins are wired by direct references (GeneratedPluginRegistrant, also
# @Keep). Add a rule here only for code reached by reflection that has no
# consumer rule of its own, and say why.
#
# Check the scores after a release build (Play shows 100 minus each
# stats.no*Percentage value):
#   unzip -p build/app/outputs/bundle/release/app-release.aab \
#     BUNDLE-METADATA/com.android.tools/r8.json
#
# After changing rules, do a clean release build and exercise:
#   - Sign-in / sign-up (email, Google, Apple)
#   - Adding + viewing a trip and its locations, the map, routes
#   - Photo gallery (CachedNetworkImage)
#   - Push notification receipt, app open from a notification
#   - Subscription purchase / restore (RevenueCat)
#   - Meta ads events after consent (MetaAdsBridge)
#   - Trip share links opening the app
# =====================================================================

# ---- Kotlin metadata (used by reflection in some libs) --------------
-keep class kotlin.Metadata { *; }
-keepattributes *Annotation*, InnerClasses, Signature, Exceptions, EnclosingMethod

# ---- flutter_local_notifications ------------------------------------
# The plugin ships no consumer rules. It saves scheduled notifications as
# Gson JSON keyed by field names, so its model classes keep their names,
# and Gson needs the generic signatures of TypeToken subclasses (the
# rules from the plugin's example app).
-keep class com.dexterous.flutterlocalnotifications.models.** { *; }
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken

# ---- Missing-class warnings from optional dependencies ---------------
-dontwarn io.flutter.embedding.**
-dontwarn com.google.firebase.**
-dontwarn com.google.android.gms.**
-dontwarn com.revenuecat.purchases.**
-dontwarn com.google.android.libraries.maps.**
-dontwarn com.baseflow.**
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn org.conscrypt.**

# ---- Strip noisy log calls in release (defense-in-depth alongside
#      the print -> debugPrint migration in Dart code). --------------
-assumenosideeffects class android.util.Log {
    public static *** v(...);
    public static *** d(...);
    public static *** i(...);
}
