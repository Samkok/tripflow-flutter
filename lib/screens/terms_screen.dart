import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:voyza/core/measurement_config.dart';
import 'package:voyza/widgets/rotating_globe_background.dart';

class TermsScreen extends StatelessWidget {
  const TermsScreen({super.key});

  static const _privacyPolicyUrl = 'https://voyza.xtremon.com/privacy';
  static const _email = 'hengsamkok76@gmail.com';

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Ambient rotating globe behind the page (app-wide treatment).
        Positioned.fill(
          child: ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: const RotatingGlobeBackground(),
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            title: const Text('Terms & Conditions'),
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSection(
                  context,
                  '1. Introduction',
                  'Welcome to VoyZa ("VoyZa" or "the App"), a trip planner and multi-stop route optimizer. These Terms and Conditions govern your use of the App and its services. By downloading, accessing, or using the App, you agree to be bound by these Terms. If you do not agree, please do not use the App. You must be at least 13 years old to use the App — 16 in the EEA, the UK and Switzerland unless your country sets a lower age of digital consent (see our Privacy Policy).',
                ),
                _buildSection(
                  context,
                  '2. Who Offers VoyZa',
                  // Trader identity (EEA/UK consumer law; Google Play and
                  // Apple show the same details on the store listing). The
                  // postal address (set 2026-11-14, as on the Play account)
                  // must match the website Terms, the privacy policy and the
                  // EMAIL_POSTAL_ADDRESS secret used in email footers. The
                  // public phone number is still undecided.
                  'VoyZa is offered by Kok Heng, an individual developer (sole trader) based in Phnom Penh, Cambodia, trading as VoyZa. "VoyZa" and "Xtremon" are trading names; there is no separate registered company, so Kok Heng is the person you contract with when you use the App or buy VoyZa Pro. You can reach us at $_email. Our postal address is Home 6, Street P33, Chip Mong 598, Phnom Kha Pir, Chrang Chamreh Ti Pir, Phnom Penh 12000, Cambodia.',
                ),
                _buildSection(
                  context,
                  '3. Description of Service',
                  'VoyZa lets you search for places, save them to trips, build itineraries, and generate optimized multi-stop routes. Creating an account lets your trips sync across your devices through our cloud service and lets you collaborate on trips with people you invite. You can create an account with your email address or ${Platform.isIOS ? 'with your Apple or Google account' : 'with your Google account'}; if that account uses the same email address as an existing VoyZa account, you sign in to that account. VoyZa also offers an optional paid subscription, VoyZa Pro.',
                ),
                _buildSection(
                  context,
                  '4. Third-Party Services',
                  // Store naming is platform-aware: Apple rejects iOS
                  // binaries that mention Google Play (Guideline 2.3.10).
                  // The canonical web terms still describe both stores.
                  "The App relies on third-party services to work, including Google Maps Platform (Maps, Places, and Directions) for maps, place information, and routing; Supabase for account authentication and cloud data storage; RevenueCat together with ${Platform.isIOS ? 'the App Store' : 'the Play Store'} for subscriptions and billing; Firebase (Google) for analytics, performance monitoring, and push notifications; and, if you choose to sign in with them, Google Sign-In${Platform.isIOS ? ' and Sign in with Apple' : ''}. Your use of these features is also subject to those providers' terms, including Google's Terms of Service and the Google Maps/Google Earth Additional Terms of Service.",
                ),
                _buildSection(
                  context,
                  '5. Location Data',
                  'VoyZa uses your device location to show where you are on the map, find nearby places, and optimize routes from your current position. Location and place coordinates are sent to Google Maps Platform to provide search, geocoding, and routing. You can control location access in your device settings; some features will not work without it. See our Privacy Policy for details on how location data is handled.',
                ),
                _buildSection(
                  context,
                  '6. Your Content, Cloud Storage & Collaboration',
                  "Trips, places, routes, notes, and other content you create (\"Your Content\") are stored in your VoyZa account in our cloud database and synced to your devices — they are not kept only on your device. When you invite collaborators to a trip, they can view that trip's content and, if you grant edit access, change it; every member of a shared trip can also see the other members' email addresses. You are responsible for the content you add and for the people you choose to invite. You keep your rights in Your Content and grant us the limited rights needed to store, process, sync, and display it in order to operate the service. See our Privacy Policy for details.",
                ),
                _buildSection(
                  context,
                  '7. Subscriptions (VoyZa Pro)',
                  'VoyZa Pro is an optional paid upgrade sold through ${Platform.isIOS ? 'the App Store' : 'the Play Store'}. It is available as an auto-renewing subscription — weekly ("Trip Pass"), monthly, or yearly — or as a one-time Lifetime purchase. Pricing, billing period, and any free-trial terms are shown at the point of purchase and are billed by the store. Subscription plans renew automatically unless cancelled at least 24 hours before the end of the current period; you can manage or cancel them in your ${Platform.isIOS ? 'App Store' : 'Play Store'} account settings. A Lifetime purchase is one-time and does not renew, so there is nothing to cancel. A free trial, where the store offers you one, is available on the yearly plan only (currently 7 days); the weekly, monthly and Lifetime options start with payment. Whether you qualify for the trial is decided by the store; when a trial starts while you are signed in, we record a device identifier to detect repeated trials and referral abuse. On the free plan you can create trips, add up to 5 places, view and edit trips you are invited to, optimize routes, share, and make one copy of a shared trip. The 5 places are counted across all your trips, for the person who adds them, not the owner of the trip; removing a place frees its slot, and copying places to another day or duplicating a trip with its places counts as adding them. Adding more than 5 places — to your own trip or to one shared with you — needs VoyZa Pro, as do applying an Auto-plan proposal and copying more than one shared trip. Places you have already saved stay in your trips. We may change what the free plan includes from time to time.',
                ),
                _buildSection(
                  context,
                  '8. Refunds and Your Right of Withdrawal',
                  'VoyZa Pro is bought through ${Platform.isIOS ? 'the App Store' : 'the Play Store'}, which takes the payment and issues your receipt. If you live in the European Economic Area or the United Kingdom, you have a legal right to withdraw from a purchase within 14 days without giving a reason. A subscription starts as soon as you buy it, at your request, so if you withdraw within those 14 days you may be charged a proportionate amount for the days you had access. A Lifetime purchase is digital content delivered immediately: by buying it you ask for immediate delivery and acknowledge that the right of withdrawal ends once it is delivered. To withdraw or ask for a refund, use the store\'s refund request (the quickest route) or email us at $_email with your store receipt. Where the law gives you a right to a refund we honour it. Outside the EEA and the UK, refunds follow the store\'s refund policy and the law of your country.',
                ),
                _buildSection(
                  context,
                  '9. Referral & Invitation Program',
                  'You can invite other people to VoyZa and to collaborate on your trips. When you invite someone who is not yet a VoyZa user by email, we store that email address to deliver the invitation and to connect you both if they join (see our Privacy Policy). Under our referral program (for example, "give a month, get a month"), when a person you refer signs up using your referral link or code, they may receive a promotional period of VoyZa Pro; when they go on to start a paid subscription (after any free trial), you may receive a promotional period as well (currently 30 days each; a one-time Lifetime purchase does not count). Bonus place slots granted under an earlier version of the program no longer have any effect. A code can be redeemed once per account, within 14 days of creating the account, and only with a verified email address. If you have an active paid subscription when a reward is earned, your promotional period may be applied when your current subscription period ends. Rewards are granted as promotional access, have no cash value, and are non-transferable. To keep the program fair, rewards are capped (currently 12 rewarded referrals per 12-month period), and referrals must be genuine invitations to real people you know. Self-referrals; creating fake, duplicate, or additional accounts; referring your own devices or accounts; and any automated, deceptive, or abusive activity are prohibited, and we use limited signals (including a device identifier) to detect them. Please invite only people who are happy to hear from you, and do not send spam. We may change, suspend, or end the referral program, and may withhold, revoke, or reverse rewards obtained through prohibited or fraudulent activity, at any time.',
                ),
                _buildSection(
                  context,
                  '10. Analytics & Advertising',
                  // One text per build. Builds that measure advertising
                  // (MeasurementConfig.adsMeasurement, the default) carry
                  // Meta's SDK, two switches and Apple's tracking prompt;
                  // the fallback build has none of them, so it keeps the
                  // earlier wording. The platform sentence differs for the
                  // same reason as in section 3 (Guideline 2.3.10). Keep in
                  // step with legal/privacy-policy.md section 6 and the
                  // website Terms section 5.
                  MeasurementConfig.adsMeasurement
                      ? "We use Firebase Analytics and Google Analytics to understand how VoyZa is used so we can improve it. We also advertise VoyZa on other companies' platforms and measure whether that advertising works: where ads measurement is on, the App tells Google and Meta (Facebook and Instagram) when one of our ads leads to an install, a trial, or a subscription, using your device's advertising identifier where you have allowed it. VoyZa does not display third-party advertising inside the App, and we never send advertisers your name, email address, trips, places, or location. These are two separate choices, Usage analytics and Ads measurement, each with its own switch in Settings under Preferences. For users in the EEA, the UK, and Switzerland, both stay off until you opt in; elsewhere they are on by default, ads measurement only after the App has shown you a notice, and you can switch either off at any time. ${Platform.isIOS ? 'The App also asks through the system tracking prompt before it uses the advertising identifier of your device; if you allow it, that is tracking as Apple defines it, and you can change your answer in iOS Settings → Privacy & Security → Tracking.' : 'You can also reset or delete your Advertising ID at any time in your device settings (Settings → Google → Ads).'} Full details, including exactly what each company receives, are in our Privacy Policy."
                      : "We use Firebase Analytics and Google Analytics to understand how VoyZa is used so we can improve it, and we measure the effectiveness of our own marketing — for example, attributing app installs and subscriptions to advertising campaigns run through Google Ads. VoyZa does not display third-party advertising inside the App, and we do not track you across other companies' apps and websites for advertising. For users in the EEA, the UK, and Switzerland, non-essential analytics and advertising signals stay off until you opt in; you can review or change your choice at any time in Settings under Preferences. Full details are in our Privacy Policy.",
                ),
                _buildSection(
                  context,
                  '11. Acceptable Use & Termination',
                  'You agree not to use the App for illegal purposes, to attempt to reverse engineer or exploit it, to interfere with its infrastructure or security, or to abuse the collaboration, sharing or referral features or other users. You may stop using the App at any time and delete your account from Settings. We may suspend or terminate access for violations of these Terms.',
                ),
                _buildPrivacySection(context),
                _buildSection(
                  context,
                  '13. Your Statutory Rights',
                  'If you use VoyZa as a consumer, nothing in these Terms limits or excludes any right you have under the mandatory consumer protection law of your country of residence that cannot be excluded by agreement. In particular, if you live in the EEA or the UK, the App and VoyZa Pro must conform to the contract (the legal guarantee of conformity for digital content and digital services), and you are entitled to the remedies that law provides, such as having a fault fixed, a price reduction or ending the contract. Sections 14 and 15 apply only to the extent permitted by that law.',
                ),
                _buildSection(
                  context,
                  '14. Disclaimer of Warranties',
                  'Subject to section 13, the App and its services are provided "as is" and "as available" without warranties of any kind. We do not warrant that the App will be error-free or uninterrupted. All travel information, including maps, routes, travel times, and distances, is provided by third-party services and may contain inaccuracies. Always exercise your own judgment, be aware of your surroundings, and verify information before relying on it for navigation or travel. We are not responsible for any damages or losses resulting from your reliance on this information.',
                ),
                _buildSection(
                  context,
                  '15. Limitation of Liability',
                  'To the fullest extent permitted by applicable law, in no event shall VoyZa or its creators be liable for any indirect, incidental, special, consequential, or punitive damages, or any loss of profits, revenues, data, use, goodwill, or other intangible losses, resulting from (a) your access to or use of, or inability to access or use, the App; (b) any conduct or content of any third party on the App; or (c) unauthorized access, use, or alteration of your transmissions or content. Nothing in these Terms excludes or limits our liability for death or personal injury caused by our negligence, for fraud or fraudulent misrepresentation, or for anything else that cannot be excluded or limited by law.',
                ),
                _buildSection(
                  context,
                  '16. Intellectual Property',
                  'All rights, title, and interest in and to the App (excluding content provided by third parties and Your Content) are and will remain the exclusive property of VoyZa and its creators. The App is protected by copyright and other laws. Nothing in these Terms gives you the right to use the VoyZa name or any VoyZa trademarks, logos, domain names, or other distinctive brand features.',
                ),
                _buildSection(
                  context,
                  '17. Changes to Terms',
                  'We may revise these Terms from time to time. We will notify you of material changes by posting the updated Terms on this page. Your continued use of the App after changes take effect means you accept the revised Terms. If a change materially affects a paid VoyZa Pro plan, we will tell you at least 30 days before it takes effect, in the App or by email, and you may cancel your subscription before then; if you do, the change does not apply to the period you have already paid for. This does not apply to data processing that needs your consent: where our Privacy Policy says we will ask for it, we ask separately, and continued use of the App is never treated as that consent. Please review this page periodically.',
                ),
                _buildSection(
                  context,
                  '18. Governing Law and Complaints',
                  'These Terms are governed by the laws of Cambodia, except that if you are a consumer you also benefit from the mandatory consumer protection law of the country where you live, and nothing here takes away your right to bring a claim in your local courts. If something goes wrong, email us first at $_email; we aim to reply within 14 days. If you live in the EEA or the UK and we cannot resolve a complaint, you may be able to refer it to an approved alternative dispute resolution body in your country.',
                ),
                _buildContactSection(context),
                const SizedBox(height: 24),
                const Text(
                  'Last updated: November 29, 2026',
                  style: TextStyle(
                      fontStyle: FontStyle.italic, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPrivacySection(BuildContext context) {
    final bodyStyle =
        Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '12. Privacy',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 8),
          RichText(
            text: TextSpan(
              style: bodyStyle,
              children: [
                const TextSpan(
                  text:
                      'Our Privacy Policy explains what we collect, how we use and share it, the choices you have, and how to exercise your rights. It forms part of these Terms. You can read it at ',
                ),
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: GestureDetector(
                    onTap: () => launchUrl(
                      Uri.parse(_privacyPolicyUrl),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: Text(
                      'voyza.xtremon.com/privacy',
                      style: bodyStyle?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        decoration: TextDecoration.underline,
                        decorationColor: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ),
                const TextSpan(
                    text: ', or open it any time from Settings in the App.'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContactSection(BuildContext context) {
    const email = _email;
    final bodyStyle =
        Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '19. Contact Us',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 8),
          RichText(
            text: TextSpan(
              style: bodyStyle,
              children: [
                const TextSpan(
                  text:
                      'If you have any questions about these Terms and Conditions, you can contact Kok Heng (VoyZa) at ',
                ),
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: GestureDetector(
                    onTap: () => launchUrl(Uri(scheme: 'mailto', path: email)),
                    child: Text(
                      email,
                      style: bodyStyle?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        decoration: TextDecoration.underline,
                        decorationColor: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                ),
                const TextSpan(text: '.'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSection(BuildContext context, String title, String content) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 8),
          Text(
            content,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  height: 1.5, // Improved line spacing for readability
                ),
          ),
        ],
      ),
    );
  }
}
