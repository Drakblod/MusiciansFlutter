import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class PrivacyPolicyLink extends StatelessWidget {
  const PrivacyPolicyLink({
    super.key,
    this.url = const String.fromEnvironment('PRIVACY_POLICY_URL'),
  });

  final String url;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return const SizedBox.shrink();
    }
    return TextButton.icon(
      icon: const Icon(Icons.privacy_tip_outlined),
      label: const Text('Privacy Policy'),
      onPressed: () async {
        try {
          if (await launchUrl(uri)) return;
        } catch (_) {
          // A device may have no browser available.
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not open the privacy policy.')),
          );
        }
      },
    );
  }
}
