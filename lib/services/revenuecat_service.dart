import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

/// RevenueCat configuration constants
class RevenueCatConfig {
  /// Entitlement identifier for VoyZa Pro
  static const String entitlementVoyZaPro = 'premium';

  /// Product identifiers
  static const String productMonthly = 'monthly';
  static const String productYearly = 'yearly';

  /// Offering identifier (default)
  static const String defaultOffering = 'default';
}

/// Result class for purchase operations
class RevenueCatPurchaseResult {
  final bool success;
  final String? errorMessage;
  final CustomerInfo? customerInfo;
  final bool userCancelled;

  /// The store's error name when the purchase failed (for analytics; no
  /// personal data). 'unexpected' when the failure had no store code.
  final String? errorCode;

  const RevenueCatPurchaseResult({
    required this.success,
    this.errorMessage,
    this.customerInfo,
    this.userCancelled = false,
    this.errorCode,
  });

  factory RevenueCatPurchaseResult.success(CustomerInfo info) =>
      RevenueCatPurchaseResult(
        success: true,
        customerInfo: info,
      );

  factory RevenueCatPurchaseResult.error(String message,
          {String code = 'unexpected'}) =>
      RevenueCatPurchaseResult(
        success: false,
        errorMessage: message,
        errorCode: code,
      );

  factory RevenueCatPurchaseResult.cancelled() =>
      const RevenueCatPurchaseResult(
        success: false,
        userCancelled: true,
      );
}

/// Service for managing RevenueCat subscriptions and purchases
class RevenueCatService {
  static final RevenueCatService _instance = RevenueCatService._internal();
  factory RevenueCatService() => _instance;
  RevenueCatService._internal();

  static bool _isInitialized = false;
  static final Completer<void> _initCompleter = Completer<void>();

  /// Stream controller for customer info updates
  final _customerInfoController = StreamController<CustomerInfo>.broadcast();
  Stream<CustomerInfo> get customerInfoStream => _customerInfoController.stream;

  /// Check if RevenueCat is initialized
  static bool get isInitialized => _isInitialized;

  /// Wait for RevenueCat initialization
  static Future<void> waitForInitialization() async {
    if (_isInitialized) return;
    await _initCompleter.future;
  }

  /// Apple Search Ads attribution (iOS only): RevenueCat reads the device's
  /// AdServices attribution token so installs and purchases can be matched
  /// to ASA campaigns and keywords. Reading that token is an advertising
  /// signal, so it waits until ads measurement is allowed — the privacy
  /// policy (section 6) promises nothing of the kind before opt-in in
  /// Europe — and the consent services call this when it is. Once per run;
  /// no-op on Android.
  static Future<void> enableAppleSearchAdsAttribution() async {
    if (!Platform.isIOS || _appleSearchAdsOn) return;
    _appleSearchAdsOn = true;
    try {
      await waitForInitialization();
      await Purchases.enableAdServicesAttributionTokenCollection();
    } catch (e) {
      _appleSearchAdsOn = false;
      debugPrint('RevenueCatService: ASA attribution enable failed: $e');
    }
  }

  static bool _appleSearchAdsOn = false;

  /// Links the Firebase App Instance ID to RevenueCat so the RC→Firebase
  /// integration attributes its server-side events (rc_initial_purchase, etc.)
  /// to the SAME Google Analytics user as the app's client events. Required by
  /// the RevenueCat Firebase integration. Call once both Firebase and RC are
  /// initialized; safe and idempotent (no-ops if Firebase isn't up yet).
  Future<void> linkFirebaseAppInstanceId() async {
    try {
      if (Firebase.apps.isEmpty) return;
      await waitForInitialization().timeout(const Duration(seconds: 8));
      final id = await FirebaseAnalytics.instance.appInstanceId;
      if (id != null && id.isNotEmpty) {
        await Purchases.setFirebaseAppInstanceId(id);
        debugPrint('RevenueCatService: linked Firebase app instance id to RC');
      }
    } catch (e) {
      debugPrint('RevenueCatService.linkFirebaseAppInstanceId: $e');
    }
  }

  /// Initialize RevenueCat SDK
  /// Should be called once during app startup
  static Future<void> initialize() async {
    if (_isInitialized) {
      debugPrint('RevenueCatService: Already initialized');
      return;
    }

    try {
      // Get platform-specific API key
      final apiKey = Platform.isIOS
          ? dotenv.env['REVENUECAT_API_KEY_IOS']
          : dotenv.env['REVENUECAT_API_KEY_ANDROID'];

      if (apiKey == null || apiKey.isEmpty) {
        final platform = Platform.isIOS ? 'iOS' : 'Android';
        throw Exception('REVENUECAT_API_KEY_$platform not found in .env file');
      }

      debugPrint(
          'RevenueCatService: Initializing with API key for ${Platform.isIOS ? 'iOS' : 'Android'}...');

      // Configure RevenueCat
      final configuration = PurchasesConfiguration(apiKey);

      // Enable debug logs in debug mode
      if (kDebugMode) {
        await Purchases.setLogLevel(LogLevel.debug);
      }

      await Purchases.configure(configuration);

      // Apple Search Ads attribution is switched on separately, once ads
      // measurement is allowed: see enableAppleSearchAdsAttribution.

      // Set up listener for customer info updates
      Purchases.addCustomerInfoUpdateListener((customerInfo) {
        debugPrint('RevenueCatService: Customer info updated via listener');
        debugPrint(
            'RevenueCatService: Listener - Active entitlements: ${customerInfo.entitlements.active.keys.toList()}');
        debugPrint(
            'RevenueCatService: Listener - All entitlements: ${customerInfo.entitlements.all.keys.toList()}');
        RevenueCatService()._customerInfoController.add(customerInfo);
      });

      _isInitialized = true;
      if (!_initCompleter.isCompleted) {
        _initCompleter.complete();
      }

      debugPrint('RevenueCatService: Initialized successfully');
    } catch (e, stackTrace) {
      debugPrint('RevenueCatService: Initialization failed - $e');
      debugPrint('Stack trace: $stackTrace');
      if (!_initCompleter.isCompleted) {
        _initCompleter.completeError(e);
      }
      rethrow;
    }
  }

  /// Login a user to RevenueCat
  /// This associates the user's purchases with their app user ID
  Future<CustomerInfo> login(String appUserId) async {
    await waitForInitialization();
    try {
      debugPrint('RevenueCatService: Logging in user: $appUserId');
      final result = await Purchases.logIn(appUserId);
      debugPrint('RevenueCatService: Login successful');

      // RevenueCat's logIn only pulls entitlements *already attributed* to
      // this app_user_id server-side. If the user previously subscribed under
      // a different app_user_id (e.g. anonymous-then-auth on the same device,
      // or a different VoyZa account on the same Apple ID / Google account),
      // the store-side receipt is invisible until we explicitly restore.
      //
      // Auto-restoring here closes the window where the user would otherwise
      // see "Start free trial" on the paywall and end up colliding with their
      // own active subscription at the StoreKit layer. No-op if nothing to
      // restore. Only triggered when login returned no active entitlements,
      // so we don't ping the stores on every auth event.
      CustomerInfo info = result.customerInfo;
      if (info.entitlements.active.isEmpty) {
        try {
          debugPrint(
              'RevenueCatService: No active entitlements after login — auto-restoring device receipts');
          info = await Purchases.restorePurchases();
          debugPrint(
              'RevenueCatService: Auto-restore complete, active entitlements = ${info.entitlements.active.keys.toList()}');
        } catch (e) {
          debugPrint('RevenueCatService: Auto-restore failed (non-fatal): $e');
          // Manual Restore Purchases button in the paywall remains as fallback.
        }
      }

      // Always broadcast so SubscriptionNotifier updates immediately,
      // regardless of whether addCustomerInfoUpdateListener fires.
      _customerInfoController.add(info);
      return info;
    } catch (e) {
      debugPrint('RevenueCatService: Login failed - $e');
      rethrow;
    }
  }

  /// Logout the current user
  /// This creates a new anonymous user
  Future<CustomerInfo> logout() async {
    await waitForInitialization();
    try {
      debugPrint('RevenueCatService: Logging out user');
      CustomerInfo customerInfo = await Purchases.logOut();
      debugPrint('RevenueCatService: Logout successful');

      // Mirror the login() flow: the freshly created anonymous user has no
      // entitlements attributed to it. Auto-restore so any active store-side
      // subscription on the device (Apple/Google account) becomes visible
      // immediately without forcing the user to tap Restore in the paywall.
      if (customerInfo.entitlements.active.isEmpty) {
        try {
          debugPrint(
              'RevenueCatService: No active entitlements after logout — auto-restoring device receipts');
          customerInfo = await Purchases.restorePurchases();
          debugPrint(
              'RevenueCatService: Auto-restore complete, active entitlements = ${customerInfo.entitlements.active.keys.toList()}');
        } catch (e) {
          debugPrint('RevenueCatService: Auto-restore failed (non-fatal): $e');
        }
      }

      // Broadcast so SubscriptionNotifier picks up the new state immediately.
      _customerInfoController.add(customerInfo);
      return customerInfo;
    } catch (e) {
      debugPrint('RevenueCatService: Logout failed - $e');
      rethrow;
    }
  }

  /// Get current customer info
  Future<CustomerInfo> getCustomerInfo() async {
    await waitForInitialization();
    try {
      final customerInfo = await Purchases.getCustomerInfo();
      debugPrint('RevenueCatService: Retrieved customer info');
      debugPrint(
          'RevenueCatService: Active entitlements: ${customerInfo.entitlements.active.keys.toList()}');
      debugPrint(
          'RevenueCatService: All entitlements: ${customerInfo.entitlements.all.keys.toList()}');
      return customerInfo;
    } catch (e) {
      debugPrint('RevenueCatService: Failed to get customer info - $e');
      rethrow;
    }
  }

  /// Check if user has VoyZa Pro entitlement
  Future<bool> hasVoyZaProEntitlement() async {
    try {
      final customerInfo = await getCustomerInfo();
      return customerInfo.entitlements.active
          .containsKey(RevenueCatConfig.entitlementVoyZaPro);
    } catch (e) {
      debugPrint('RevenueCatService: Failed to check entitlement - $e');
      return false;
    }
  }

  /// Get the VoyZa Pro entitlement info if active
  Future<EntitlementInfo?> getVoyZaProEntitlement() async {
    try {
      final customerInfo = await getCustomerInfo();
      return customerInfo
          .entitlements.active[RevenueCatConfig.entitlementVoyZaPro];
    } catch (e) {
      debugPrint('RevenueCatService: Failed to get entitlement info - $e');
      return null;
    }
  }

  /// Get available offerings
  Future<Offerings> getOfferings() async {
    await waitForInitialization();
    try {
      final offerings = await Purchases.getOfferings();
      debugPrint(
          'RevenueCatService: Retrieved ${offerings.all.length} offerings');
      return offerings;
    } catch (e) {
      debugPrint('RevenueCatService: Failed to get offerings - $e');
      rethrow;
    }
  }

  /// Get the current/default offering
  Future<Offering?> getCurrentOffering() async {
    final offerings = await getOfferings();
    return offerings.current;
  }

  /// Get available packages from the current offering
  Future<List<Package>> getAvailablePackages() async {
    final offering = await getCurrentOffering();
    return offering?.availablePackages ?? [];
  }

  /// Purchase a package
  Future<RevenueCatPurchaseResult> purchasePackage(Package package) async {
    await waitForInitialization();
    try {
      debugPrint(
          'RevenueCatService: Purchasing package: ${package.identifier}');
      // ignore: deprecated_member_use
      final result = await Purchases.purchasePackage(package);
      debugPrint('RevenueCatService: Purchase successful');
      debugPrint(
          'RevenueCatService: Purchase result - Active entitlements: ${result.customerInfo.entitlements.active.keys.toList()}');
      debugPrint(
          'RevenueCatService: Purchase result - All entitlements: ${result.customerInfo.entitlements.all.keys.toList()}');

      // Check if the expected entitlement is active
      final hasVoyZaPro = result.customerInfo.entitlements.active
          .containsKey(RevenueCatConfig.entitlementVoyZaPro);
      debugPrint('RevenueCatService: Has voyza_pro entitlement: $hasVoyZaPro');

      // purchasePackage returns PurchaseResult which contains customerInfo
      return RevenueCatPurchaseResult.success(result.customerInfo);
    } on PlatformException catch (e) {
      final errorCode = PurchasesErrorHelper.getErrorCode(e);
      if (errorCode == PurchasesErrorCode.purchaseCancelledError) {
        debugPrint('RevenueCatService: Purchase cancelled by user');
        return RevenueCatPurchaseResult.cancelled();
      }
      debugPrint('RevenueCatService: Purchase error - $errorCode');
      return RevenueCatPurchaseResult.error(_getErrorMessage(errorCode),
          code: errorCode.name);
    } catch (e) {
      debugPrint('RevenueCatService: Purchase failed - $e');
      return RevenueCatPurchaseResult.error(
          'An unexpected error occurred. Please try again.');
    }
  }

  /// Purchase a product by ID (monthly or yearly)
  Future<RevenueCatPurchaseResult> purchaseProduct(String productId) async {
    try {
      final packages = await getAvailablePackages();
      final package = packages.firstWhere(
        (p) => p.storeProduct.identifier == productId,
        orElse: () => throw Exception('Product not found: $productId'),
      );
      return purchasePackage(package);
    } catch (e) {
      debugPrint('RevenueCatService: Purchase product failed - $e');
      return RevenueCatPurchaseResult.error(
          'Product not available. Please try again later.');
    }
  }

  /// Purchase the monthly subscription
  Future<RevenueCatPurchaseResult> purchaseMonthly() async {
    try {
      final packages = await getAvailablePackages();
      final monthlyPackage = packages.firstWhere(
        (p) => p.packageType == PackageType.monthly,
        orElse: () => throw Exception('Monthly package not found'),
      );
      return purchasePackage(monthlyPackage);
    } catch (e) {
      return RevenueCatPurchaseResult.error(
          'Monthly subscription not available.');
    }
  }

  /// Purchase the yearly subscription
  Future<RevenueCatPurchaseResult> purchaseYearly() async {
    try {
      final packages = await getAvailablePackages();
      final yearlyPackage = packages.firstWhere(
        (p) => p.packageType == PackageType.annual,
        orElse: () => throw Exception('Yearly package not found'),
      );
      return purchasePackage(yearlyPackage);
    } catch (e) {
      return RevenueCatPurchaseResult.error(
          'Yearly subscription not available.');
    }
  }

  /// Restore purchases
  Future<RevenueCatPurchaseResult> restorePurchases() async {
    await waitForInitialization();
    try {
      debugPrint('RevenueCatService: Restoring purchases');
      final customerInfo = await Purchases.restorePurchases();
      debugPrint('RevenueCatService: Restore successful');

      // Check if any subscriptions were restored
      if (customerInfo.entitlements.active.isNotEmpty) {
        return RevenueCatPurchaseResult.success(customerInfo);
      } else {
        return RevenueCatPurchaseResult.error(
            'No active subscriptions found to restore.');
      }
    } catch (e) {
      debugPrint('RevenueCatService: Restore failed - $e');
      return RevenueCatPurchaseResult.error(
          'Failed to restore purchases. Please try again.');
    }
  }

  /// Get subscription management URL
  Future<String?> getManagementUrl() async {
    try {
      final customerInfo = await getCustomerInfo();
      return customerInfo.managementURL;
    } catch (e) {
      debugPrint('RevenueCatService: Failed to get management URL - $e');
      return null;
    }
  }

  /// Check if user is anonymous
  Future<bool> isAnonymous() async {
    await waitForInitialization();
    return await Purchases.isAnonymous;
  }

  /// Get the app user ID
  Future<String> getAppUserId() async {
    await waitForInitialization();
    return await Purchases.appUserID;
  }

  /// The subscriber attributes RevenueCat holds for a signed-in person:
  /// the display name, if they added one. Nothing else.
  ///
  /// The email address is deliberately NOT stored any more (and this call
  /// removes one an older version of the app stored): RevenueCat's Meta
  /// integration forwards `$email` and `$phoneNumber`, hashed, with every
  /// purchase event it reports, and the privacy policy promises Meta never
  /// gets either. With neither attribute present there is nothing to
  /// forward. The app never collects a phone number; the clear is for the
  /// same reason, in case one was ever set. Called at sign-up, sign-in and
  /// on every launch of a signed-in session (`revenueCatAuthSyncProvider`),
  /// so the stored address goes on the next start, not the next sign-in.
  Future<void> setUserAttributes({String? displayName}) async {
    await waitForInitialization();
    try {
      // An empty string deletes a subscriber attribute.
      await Purchases.setAttributes({r'$email': '', r'$phoneNumber': ''});
      if (displayName != null) {
        await Purchases.setDisplayName(displayName);
      }
      debugPrint('RevenueCatService: User attributes set');
    } catch (e) {
      debugPrint('RevenueCatService: Failed to set user attributes - $e');
    }
  }

  /// Hands RevenueCat the identifiers its Meta integration needs to report
  /// this customer's trials and purchases to Meta: the device's advertising
  /// identifier (and, on iOS, the tracking answer) through
  /// `collectDeviceIdentifiers`, plus Meta's own install identifier
  /// [anonymousId]. RevenueCat sends nothing to Meta for a customer without
  /// them, which is how ads measurement stays off for people who refused:
  /// this is called only when it is on, and [detachMetaIdentifiers] when it
  /// is withdrawn. Called again after Apple's tracking prompt is answered so
  /// the IDFA and the answer are current.
  static Future<void> attachMetaIdentifiers(String? anonymousId) async {
    try {
      await waitForInitialization();
      await Purchases.collectDeviceIdentifiers();
      if (anonymousId != null && anonymousId.isNotEmpty) {
        await Purchases.setFBAnonymousID(anonymousId);
      }
    } catch (e) {
      debugPrint('RevenueCatService: Meta identifiers attach failed: $e');
    }
  }

  /// Removes what [attachMetaIdentifiers] stored, so RevenueCat stops
  /// reporting this customer to Meta.
  static Future<void> detachMetaIdentifiers() async {
    try {
      await waitForInitialization();
      await Purchases.setAttributes({
        r'$fbAnonId': '',
        r'$idfa': '',
        r'$gpsAdId': '',
        r'$idfv': '',
        r'$ip': '',
      });
    } catch (e) {
      debugPrint('RevenueCatService: Meta identifiers detach failed: $e');
    }
  }

  /// Sync purchases (useful for debugging)
  Future<void> syncPurchases() async {
    await waitForInitialization();
    try {
      await Purchases.syncPurchasesForResult();
      debugPrint('RevenueCatService: Purchases synced');
    } catch (e) {
      debugPrint('RevenueCatService: Failed to sync purchases - $e');
    }
  }

  /// Get current active product identifier (monthly or yearly)
  Future<String?> getCurrentProductId() async {
    try {
      final customerInfo = await getCustomerInfo();
      final proEntitlement = customerInfo
          .entitlements.active[RevenueCatConfig.entitlementVoyZaPro];
      return proEntitlement?.productIdentifier;
    } catch (e) {
      debugPrint('RevenueCatService: Failed to get current product ID - $e');
      return null;
    }
  }

  /// Check if user is on monthly plan
  Future<bool> isMonthlyPlan() async {
    final productId = await getCurrentProductId();
    return productId?.contains('monthly') ?? false;
  }

  /// Check if user is on yearly plan
  Future<bool> isYearlyPlan() async {
    final productId = await getCurrentProductId();
    return productId?.contains('yearly') ?? false;
  }

  /// Change subscription plan
  /// This allows users to switch between monthly and yearly subscriptions
  Future<RevenueCatPurchaseResult> changePlan(Package newPackage) async {
    await waitForInitialization();
    try {
      debugPrint(
          'RevenueCatService: Changing plan to: ${newPackage.identifier}');

      // Get current subscription info
      final customerInfo = await getCustomerInfo();
      final proEntitlement = customerInfo
          .entitlements.active[RevenueCatConfig.entitlementVoyZaPro];

      if (proEntitlement == null) {
        return RevenueCatPurchaseResult.error(
            'No active subscription to change.');
      }

      // Purchase the new package (RevenueCat/App Store/Play Store handles the upgrade/downgrade)
      final result = await purchasePackage(newPackage);

      if (result.success) {
        debugPrint('RevenueCatService: Plan change successful');
      }

      return result;
    } catch (e) {
      debugPrint('RevenueCatService: Plan change failed - $e');
      return RevenueCatPurchaseResult.error(
          'Failed to change plan. Please try again.');
    }
  }

  /// Get human-readable error message
  String _getErrorMessage(PurchasesErrorCode errorCode) {
    switch (errorCode) {
      case PurchasesErrorCode.purchaseCancelledError:
        return 'Purchase was cancelled.';
      case PurchasesErrorCode.storeProblemError:
        return 'There was a problem with the app store. Please try again.';
      case PurchasesErrorCode.purchaseNotAllowedError:
        return 'Purchases are not allowed on this device.';
      case PurchasesErrorCode.purchaseInvalidError:
        return 'The purchase was invalid. Please try again.';
      case PurchasesErrorCode.productNotAvailableForPurchaseError:
        return 'This product is not available for purchase.';
      case PurchasesErrorCode.productAlreadyPurchasedError:
        return 'You have already purchased this product.';
      case PurchasesErrorCode.networkError:
        return 'Network error. Please check your connection.';
      case PurchasesErrorCode.receiptAlreadyInUseError:
        return 'This receipt is already in use by another account.';
      case PurchasesErrorCode.invalidReceiptError:
        return 'Invalid receipt. Please try again.';
      case PurchasesErrorCode.missingReceiptFileError:
        return 'Receipt file is missing. Please try again.';
      case PurchasesErrorCode.insufficientPermissionsError:
        return 'Insufficient permissions to make a purchase.';
      case PurchasesErrorCode.paymentPendingError:
        return 'Your payment is pending. Please wait.';
      default:
        return 'An error occurred. Please try again.';
    }
  }

  /// Dispose resources
  void dispose() {
    _customerInfoController.close();
  }
}
