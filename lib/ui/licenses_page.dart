import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_info.dart';
import '../services/app_licenses.dart';
import '../services/strings.dart';

/// Open-source notices: the app's GPL licence, where to get the source,
/// voice / model credits, and every bundled library's licence.
/// Legal wording stays in English; only the page title is localized.
class OpenSourcePage extends StatelessWidget {
  const OpenSourcePage({super.key});

  static const _credits = <(String, String, String)>[
    (
      'Tamil voices (Rasa, female and male)',
      'By tinisoft, trained on the Rasa dataset by AI4Bharat. CC BY 4.0.',
      'https://huggingface.co/datasets/ai4bharat/Rasa',
    ),
    (
      'French voice (Siwis)',
      'Piper voice trained on the SIWIS French Speech Synthesis Database by '
          'Yamagishi, Honnet, Garner and Lazaridis (2017). CC BY 4.0.',
      'https://datashare.ed.ac.uk/handle/10283/2353',
    ),
    (
      'Llama 3.2',
      'Built with Llama. Llama 3.2 is licensed under the Llama 3.2 Community '
          'License, Copyright © Meta Platforms, Inc. All Rights Reserved.',
      'https://www.llama.com/llama3_2/license/',
    ),
  ];

  Future<void> _open(BuildContext context, String url) async {
    try {
      await AndroidIntent(action: 'android.intent.action.VIEW', data: url)
          .launch();
    } catch (_) {
      // No browser: hand over the address instead.
      await Clipboard.setData(ClipboardData(text: url));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Link copied: $url')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
          child: Text(text,
              style: TextStyle(
                  color: scheme.primary, fontWeight: FontWeight.w600)),
        );
    Widget link(String title, String subtitle, String url,
            {IconData? leading}) =>
        ListTile(
          leading: leading == null ? null : Icon(leading),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => _open(context, url),
        );

    return Scaffold(
      appBar: AppBar(title: Text(Strings.t('licences'))),
      body: ListView(
        padding:
            EdgeInsets.only(bottom: 16 + MediaQuery.viewPaddingOf(context).bottom),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Packet AI is free software. You may use, study, change and '
              'share it under the GNU General Public License, version 3. '
              'It comes with no warranty, to the extent permitted by law.\n\n'
              'It includes eSpeak NG (GPL-3.0-or-later), which turns text '
              'into speech sounds.',
            ),
          ),
          link('Source code', AppInfo.sourceUrl, AppInfo.sourceUrl,
              leading: Icons.code),
          ListTile(
            leading: const Icon(Icons.gavel),
            title: const Text('GNU General Public License v3'),
            subtitle: const Text('Read the full licence'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const _GplTextPage())),
          ),
          ListTile(
            leading: const Icon(Icons.inventory_2_outlined),
            title: const Text('Third-party libraries'),
            subtitle: const Text('Licences of all bundled software'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () =>
                showLicensePage(context: context, applicationName: AppInfo.name),
          ),
          header('Voice and model credits'),
          for (final (title, text, url) in _credits) link(title, text, url),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              'Downloaded models and voices keep their own licences. Some '
              'voices are limited to research or non-commercial use.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _GplTextPage extends StatefulWidget {
  const _GplTextPage();

  @override
  State<_GplTextPage> createState() => _GplTextPageState();
}

class _GplTextPageState extends State<_GplTextPage> {
  final _text = rootBundle.loadString(AppLicenses.gplAsset);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('GNU GPL v3')),
        body: FutureBuilder<String>(
          future: _text,
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(child: Text('Could not load the licence.'));
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            // One item per paragraph keeps the long text smooth to scroll.
            final parts = snap.data!
                .replaceAll('\r\n', '\n')
                .split(RegExp(r'\n\s*\n'))
                .map((p) => p.trim().replaceAll(RegExp(r'\s*\n\s*'), ' '))
                .where((p) => p.isNotEmpty)
                .toList();
            return ListView.builder(
              padding: EdgeInsets.fromLTRB(
                  16, 12, 16, 16 + MediaQuery.viewPaddingOf(context).bottom),
              itemCount: parts.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(parts[i], style: const TextStyle(fontSize: 13)),
              ),
            );
          },
        ),
      );
}
