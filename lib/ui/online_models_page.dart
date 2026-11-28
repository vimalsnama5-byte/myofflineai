import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/strings.dart';

class ApiModel {
  final String id, name, description;
  final int? contextLength;
  ApiModel(this.id, this.name, this.description, this.contextLength);

  String get provider => id.split('/').first;
  // The catalog does not disclose parameter counts for every model. Never
  // substitute context length or an MoE expert size for a parameter count.
  static final _size = RegExp(
    r'(?:^|[^a-z0-9.])(\d+(?:\.\d+)?)b\b',
    caseSensitive: false,
  );
  late final double? billions = double.tryParse(
    _size.firstMatch('${id.split('/').last} $name')?[1] ?? '',
  );

  bool matches(String query, String? author, int range) {
    final size = billions;
    return (author == null || author == provider) &&
        '$name $id'.toLowerCase().contains(query.trim().toLowerCase()) &&
        switch (range) {
          1 => size != null && size <= 8,
          2 => size != null && size > 8 && size <= 32,
          3 => size != null && size > 32,
          4 => size == null,
          _ => true,
        };
  }
}

class OnlineModelsPage extends StatefulWidget {
  const OnlineModelsPage({super.key});
  @override
  State<OnlineModelsPage> createState() => _OnlineModelsPageState();
}

class _OnlineModelsPageState extends State<OnlineModelsPage> {
  final client = http.Client();
  late Future<List<ApiModel>> catalog = load();
  String query = '';
  String? provider;
  int range = 0;

  Future<List<ApiModel>> load() async {
    final response = await client
        .get(Uri.https('openrouter.ai', '/api/v1/models'))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode}');
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    return [
      for (final row in (json['data'] as List).whereType<Map>())
        if (row['id'] is String)
          ApiModel(
            row['id'],
            row['name'] as String? ?? row['id'],
            row['description'] as String? ?? '',
            row['context_length'] as int?,
          ),
    ]..sort((a, b) => a.name.compareTo(b.name));
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Strings.t;
    return Scaffold(
      appBar: AppBar(title: Text(t('online_models'))),
      body: FutureBuilder<List<ApiModel>>(
        future: catalog,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(t('catalog_unavailable')),
                  TextButton(
                    onPressed: () => setState(() => catalog = load()),
                    child: Text(t('retry')),
                  ),
                ],
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final models = snapshot.requireData;
          final providers = models.map((m) => m.provider).toSet().toList()
            ..sort();
          final visible = models
              .where((m) => m.matches(query, provider, range))
              .toList();
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    labelText: MaterialLocalizations.of(context)
                        .searchFieldLabel,
                  ),
                  onChanged: (s) => setState(() => query = s),
                ),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: provider ?? '',
                        items: [
                          for (final p in ['', ...providers])
                            DropdownMenuItem(
                              value: p,
                              child: Text(
                                p.isEmpty ? t('all_providers') : p,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (p) =>
                            setState(() => provider = p == '' ? null : p),
                      ),
                    ),
                    const SizedBox(width: 12),
                    DropdownButton<int>(
                      value: range,
                      items: [
                        for (final (i, label) in [
                          t('all_sizes'),
                          '≤8B',
                          '>8–32B',
                          '>32B',
                          t('unknown_size'),
                        ].indexed)
                          DropdownMenuItem(value: i, child: Text(label)),
                      ],
                      onChanged: (v) => setState(() => range = v ?? 0),
                    ),
                  ],
                ),
                Expanded(
                  child: visible.isEmpty
                      ? Center(child: Text(t('no_models')))
                      : GridView.builder(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 320,
                                mainAxisExtent: 156,
                                crossAxisSpacing: 6,
                                mainAxisSpacing: 6,
                              ),
                          itemCount: visible.length,
                          itemBuilder: (_, index) {
                            final m = visible[index];
                            return Card(
                              child: InkWell(
                                onTap: () => showDialog<void>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: Text(m.name),
                                    content: SingleChildScrollView(
                                      child: SelectableText(
                                        '${m.id}\n\n${m.description}',
                                      ),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(ctx),
                                        child: Text(
                                          MaterialLocalizations.of(ctx)
                                              .closeButtonLabel,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          CircleAvatar(
                                            radius: 12,
                                            child: Text(
                                              m.provider.isEmpty
                                                  ? '?'
                                                  : m.provider[0].toUpperCase(),
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              m.provider,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelMedium,
                                            ),
                                          ),
                                        ],
                                      ),
                                      Text(
                                        m.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall,
                                      ),
                                      const Spacer(),
                                      Text(
                                        m.billions == null
                                            ? t('unknown_size')
                                            : '${m.billions}B',
                                      ),
                                      if (m.contextLength != null)
                                        Text('${m.contextLength} tokens'),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
