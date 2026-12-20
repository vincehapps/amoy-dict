import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  runApp(const AmoyDictionaryApp());
}

class AmoyDictionaryApp extends StatelessWidget {
  const AmoyDictionaryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Amoy Dictionary',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0066CC)),
        scaffoldBackgroundColor: const Color(0xFFFFFFFF),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFFFFFFF),
          foregroundColor: Color(0xFF1D1D1F),
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(9999)),
            borderSide: BorderSide(color: Color(0xFFE0E0E0)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(9999)),
            borderSide: BorderSide(color: Color(0xFFE0E0E0)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(9999)),
            borderSide: BorderSide(color: Color(0xFF0066CC), width: 2),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF0066CC),
            foregroundColor: Colors.white,
            shape: const StadiumBorder(),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF0066CC),
            side: const BorderSide(color: Color(0xFF0066CC)),
            shape: const StadiumBorder(),
          ),
        ),
      ),
      home: const DictionaryHome(),
    );
  }
}

// ---------- Models ----------

class EntryRegion {
  final double x, y, w, h;
  EntryRegion(this.x, this.y, this.w, this.h);
}

class Entry {
  final String id;
  final String headword;
  final String key;
  final String letter;
  final int page;
  final int scanPage;
  final String? chinese;
  List<EntryRegion> regions = [];
  String? body;
  Entry({
    required this.id,
    required this.headword,
    required this.key,
    required this.letter,
    required this.page,
    required this.scanPage,
    this.chinese,
  });
}

class LetterCount {
  final String letter;
  final int count;
  LetterCount(this.letter, this.count);
}

class DictionaryMeta {
  final String title;
  final String author;
  final int year;
  final String source;
  final int totalEntries;
  final List<LetterCount> letters;
  DictionaryMeta({
    required this.title,
    required this.author,
    required this.year,
    required this.source,
    required this.totalEntries,
    required this.letters,
  });
}

class DictionaryData {
  final DictionaryMeta meta;
  final List<Entry> entries;
  DictionaryData(this.meta, this.entries);
}

// ---------- Search helpers ----------

const _diacriticMap = <String, String>{
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
  'ñ': 'n', 'ç': 'c',
  '\u0300': '', '\u0301': '', '\u0302': '', '\u0303': '', '\u0308': '',
};

String _stripDiacritics(String value) {
  final buf = StringBuffer();
  for (final ch in value.characters) {
    buf.write(_diacriticMap[ch] ?? ch);
  }
  return buf.toString();
}

String normalizeText(String value) {
  var s = _stripDiacritics(value).toLowerCase();
  s = s.replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s;
}

final _hanRegex = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]');

String hanOf(String query) {
  return _hanRegex.allMatches(query).map((m) => m.group(0)!).join();
}

class SearchableEntry {
  final Entry entry;
  final String headwordNorm;
  final String bodyNorm;
  SearchableEntry(this.entry, this.headwordNorm, this.bodyNorm);
}

class SearchHit {
  final Entry entry;
  final int score;
  SearchHit(this.entry, this.score);
}

List<SearchableEntry> buildIndex(List<Entry> entries, List<String>? bodyTexts) {
  return entries.asMap().entries.map((e) {
    final entry = e.value;
    final body = bodyTexts != null && e.key < bodyTexts.length
        ? bodyTexts[e.key]
        : (entry.body ?? '');
    entry.body = body;
    return SearchableEntry(entry, normalizeText(entry.headword), normalizeText(body));
  }).toList();
}

List<SearchHit> searchEntries(List<SearchableEntry> index, String query) {
  final han = hanOf(query);
  final q = normalizeText(query);
  if (q.isEmpty && han.isEmpty) return [];
  final hits = <SearchHit>[];
  for (final item in index) {
    var score = -1;
    if (q.isNotEmpty) {
      if (item.headwordNorm == q) score = 0;
      else if (item.headwordNorm.startsWith(q)) score = 1;
      else if (item.headwordNorm.contains(q)) score = 2;
      else if (q.length > 1 && item.bodyNorm.contains(q)) score = 3;
    }
    if (han.isNotEmpty && item.entry.chinese != null && item.entry.chinese!.contains(han)) {
      final c = item.entry.chinese!;
      final hanScore = c == han ? 0 : (c.startsWith(han) ? 1 : 2);
      score = score < 0 ? hanScore : (score < hanScore ? score : hanScore);
    }
    if (score >= 0) hits.add(SearchHit(item.entry, score));
  }
  hits.sort((a, b) {
    final s = a.score.compareTo(b.score);
    if (s != 0) return s;
    final k = a.entry.key.length.compareTo(b.entry.key.length);
    if (k != 0) return k;
    return a.entry.key.compareTo(b.entry.key);
  });
  return hits;
}

String snippetFor(Entry entry, String query) {
  final han = hanOf(query);
  if (han.isNotEmpty && entry.chinese != null && entry.chinese!.contains(han)) {
    final at = entry.chinese!.indexOf(han);
    final start = (at - 12).clamp(0, entry.chinese!.length);
    final end = (at + han.length + 36).clamp(0, entry.chinese!.length);
    final prefix = start > 0 ? '…' : '';
    final suffix = end < entry.chinese!.length ? '…' : '';
    return '$prefix${entry.chinese!.substring(start, end)}$suffix';
  }
  final body = entry.body ?? '';
  final q = query.trim().toLowerCase();
  if (q.isEmpty || q.length < 2) return body.length > 150 ? body.substring(0, 150) : body;
  final idx = body.toLowerCase().indexOf(q);
  if (idx < 0) return body.length > 150 ? body.substring(0, 150) : body;
  final start = (idx - 45).clamp(0, body.length);
  final end = (idx + q.length + 105).clamp(0, body.length);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < body.length ? '…' : '';
  return '$prefix${body.substring(start, end)}$suffix';
}

String scanUrl(Entry entry) {
  return 'https://archive.org/details/cu31924023550878/page/n${entry.scanPage - 1}/mode/2up';
}

String pageImagePath(int page) {
  return 'assets/pages/p${page.toString().padLeft(3, '0')}.jpg';
}

// ---------- Data loading ----------

Future<DictionaryData> loadDictionary() async {
  final raw = await rootBundle.loadString('assets/data/dictionary.json');
  final json = jsonDecode(raw) as Map<String, dynamic>;
  final metaJson = json['meta'] as Map<String, dynamic>;
  final letters = (metaJson['letters'] as List)
      .map((l) => LetterCount(l['letter'] as String, l['count'] as int))
      .toList();
  final meta = DictionaryMeta(
    title: metaJson['title'] as String,
    author: metaJson['author'] as String,
    year: metaJson['year'] as int,
    source: metaJson['source'] as String,
    totalEntries: metaJson['totalEntries'] as int,
    letters: letters,
  );
  final entries = (json['entries'] as List).map((e) {
    final m = e as Map<String, dynamic>;
    return Entry(
      id: m['id'] as String,
      headword: m['headword'] as String,
      key: m['key'] as String,
      letter: m['letter'] as String,
      page: m['page'] as int,
      scanPage: m['scanPage'] as int,
      chinese: m['chinese'] as String?,
    );
  }).toList();
  return DictionaryData(meta, entries);
}

Future<Map<String, List<EntryRegion>>> loadRegions() async {
  final raw = await rootBundle.loadString('assets/data/regions.json');
  final json = jsonDecode(raw) as Map<String, dynamic>;
  final result = <String, List<EntryRegion>>{};
  for (final entry in json.entries) {
    final boxes = entry.value as List;
    result[entry.key] = boxes.map((b) {
      final arr = b as List;
      return EntryRegion(
        (arr[0] as num).toDouble(),
        (arr[1] as num).toDouble(),
        (arr[2] as num).toDouble(),
        (arr[3] as num).toDouble(),
      );
    }).toList();
  }
  return result;
}

Future<List<String>?> loadBodyTexts() async {
  final raw = await rootBundle.loadString('assets/data/search-text.json');
  final json = jsonDecode(raw);
  if (json is List) return json.map((e) => e.toString()).toList();
  return null;
}

// ---------- Home screen ----------

class DictionaryHome extends StatefulWidget {
  const DictionaryHome({super.key});

  @override
  State<DictionaryHome> createState() => _DictionaryHomeState();
}

class _DictionaryHomeState extends State<DictionaryHome> {
  DictionaryData? data;
  Map<String, List<EntryRegion>> regionsById = {};
  List<String>? bodyTexts;
  bool loadError = false;
  List<SearchableEntry> index = [];
  String query = '';
  String letter = 'A';
  int? pageFilter;
  String pageInput = '';
  int visible = 120;
  final TextEditingController _queryController = TextEditingController();
  final TextEditingController _pageController = TextEditingController();
  final FocusNode _queryFocus = FocusNode();
  List<Entry> results = [];
  Entry? selectedEntry;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await loadDictionary();
      final regions = await loadRegions();
      List<String>? texts;
      try {
        texts = await loadBodyTexts();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        data = d;
        regionsById = regions;
        bodyTexts = texts;
        index = buildIndex(d.entries, texts);
        _applyFilters();
      });
    } catch (e) {
      if (mounted) setState(() => loadError = true);
    }
  }

  void _applyFilters() {
    if (data == null) return;
    final trimmed = query.trim();
    final isSearching = trimmed.isNotEmpty;
    if (isSearching) {
      results = searchEntries(index, trimmed).map((h) => h.entry).toList();
    } else if (pageFilter != null) {
      results = data!.entries.where((e) => e.page == pageFilter).toList();
    } else {
      results = data!.entries.where((e) => e.letter == letter).toList();
    }
    visible = 120;
  }

  void _handleQuery(String value) {
    setState(() {
      query = value;
      _queryController.text = value;
      pageFilter = null;
      pageInput = '';
      _pageController.text = '';
      selectedEntry = null;
      _applyFilters();
    });
  }

  void _handleLetter(String next) {
    setState(() {
      letter = next;
      query = '';
      _queryController.text = '';
      pageFilter = null;
      pageInput = '';
      _pageController.text = '';
      selectedEntry = null;
      _applyFilters();
    });
  }

  void _handlePageSubmit() {
    final page = int.tryParse(pageInput);
    if (page == null || page < 1 || page > 598) return;
    setState(() {
      pageFilter = page;
      pageInput = page.toString();
      _pageController.text = page.toString();
      query = '';
      _queryController.text = '';
      selectedEntry = null;
      _applyFilters();
    });
  }

  void _clearPageFilter() {
    setState(() {
      pageFilter = null;
      pageInput = '';
      _pageController.text = '';
      _applyFilters();
    });
  }

  void _clearSearch() {
    _handleQuery('');
    _queryFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    if (loadError) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('The dictionary could not be loaded.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => setState(() {
                  loadError = false;
                  _load();
                }),
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }
    if (data == null) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('Opening the dictionary…'),
            ],
          ),
        ),
      );
    }

    final isSearching = query.trim().isNotEmpty;
    final shown = results.take(visible).toList();
    final remaining = results.length - shown.length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Amoy Dictionary'),
        actions: [
          TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const GuideScreen()),
            ),
            child: const Text('Guide'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _queryController,
              focusNode: _queryFocus,
              decoration: InputDecoration(
                hintText: 'Search English or 汉字',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: _clearSearch,
                      )
                    : null,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onChanged: _handleQuery,
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: data!.meta.letters.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final lc = data!.meta.letters[i];
                final active = !isSearching && pageFilter == null && lc.letter == letter;
                return ChoiceChip(
                  label: Text(lc.letter),
                  selected: active,
                  onSelected: (_) => _handleLetter(lc.letter),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Text('Page:'),
                const SizedBox(width: 8),
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: _pageController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      hintText: '1-598',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _handlePageSubmit(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _handlePageSubmit,
                  child: const Text('Go'),
                ),
                if (pageFilter != null) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _clearPageFilter,
                    child: const Text('Clear'),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Text(
                  isSearching
                      ? '${results.length} matches for "$query"'
                      : pageFilter != null
                          ? 'Page $pageFilter · ${results.length} entries'
                          : '$letter · ${results.length} entries',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ],
            ),
          ),
          Expanded(
            child: results.isEmpty
                ? const Center(child: Text('No entries found'))
                : ListView.builder(
                    itemCount: shown.length + (remaining > 0 ? 1 : 0),
                    itemBuilder: (context, i) {
                      if (i == shown.length) {
                        return Padding(
                          padding: const EdgeInsets.all(12),
                          child: Center(
                            child: FilledButton.tonal(
                              onPressed: () => setState(() => visible += 120),
                              child: Text('Show ${remaining.clamp(0, 120)} more'),
                            ),
                          ),
                        );
                      }
                      final entry = shown[i];
                      return ListTile(
                        title: Text(entry.headword),
                        subtitle: entry.chinese != null ? Text(entry.chinese!) : null,
                        trailing: Text('p.${entry.page}'),
                        selected: entry.id == selectedEntry?.id,
                        onTap: () {
                          setState(() => selectedEntry = entry);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => EntryDetailScreen(
                                entry: entry,
                                regions: regionsById[entry.id] ?? [],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ---------- Entry detail ----------

class EntryDetailScreen extends StatelessWidget {
  final Entry entry;
  final List<EntryRegion> regions;
  const EntryDetailScreen({super.key, required this.entry, required this.regions});

  @override
  Widget build(BuildContext context) {
    final e = entry..regions = regions;
    return Scaffold(
      appBar: AppBar(title: Text(entry.headword)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(entry.headword, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text('Page ${entry.page}', style: Theme.of(context).textTheme.bodySmall),
          if (entry.chinese != null) ...[
            const SizedBox(height: 8),
            Text(entry.chinese!, style: const TextStyle(fontSize: 20)),
          ],
          const SizedBox(height: 12),
          ScanViewer(entry: e),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: scanUrl(entry)));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Page link copied')),
                  );
                },
                child: const Text('Copy page link'),
              ),
              if (entry.chinese != null)
                OutlinedButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: entry.chinese!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Characters copied')),
                    );
                  },
                  child: const Text('Copy 汉字'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Source: ${entry.scanPage == 0 ? '' : scanUrl(entry)}',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          const Text(
            'The page scan is from the 1883 printed book. Chinese characters are OCR\'d, so verify against the scan.',
            style: TextStyle(fontStyle: FontStyle.italic, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class ScanViewer extends StatefulWidget {
  final Entry entry;
  const ScanViewer({super.key, required this.entry});

  @override
  State<ScanViewer> createState() => _ScanViewerState();
}

class _ScanViewerState extends State<ScanViewer> {
  double scale = 1;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
          aspectRatio: 670 / 962,
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 4,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final h = constraints.maxHeight;
                return Stack(
                  children: [
                    Positioned.fill(
                      child: Image.asset(
                        pageImagePath(widget.entry.page),
                        fit: BoxFit.fill,
                      ),
                    ),
                    ...widget.entry.regions.map((r) => Positioned(
                          left: w * r.x / 100,
                          top: h * r.y / 100,
                          width: w * r.w / 100,
                          height: h * r.h / 100,
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.red, width: 1.5),
                              color: Colors.red.withValues(alpha: 0.15),
                            ),
                          ),
                        )),
                  ],
                );
              },
            ),
          ),
        );
  }
}

// ---------- Guide screen ----------

class GuideScreen extends StatelessWidget {
  const GuideScreen({super.key});

  @override
  Widget build(BuildContext context) {
    const pages = [
      ('assets/guide/guide-1.jpg', 'Page III'),
      ('assets/guide/guide-2.jpg', 'Page IV'),
      ('assets/guide/guide-3.jpg', 'Page V'),
      ('assets/guide/guide-4.jpg', 'Page VI'),
      ('assets/guide/guide-5.jpg', 'Page VII'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Pronunciation guide')),
      body: ListView.builder(
        itemCount: pages.length,
        itemBuilder: (context, i) {
          final (path, label) = pages[i];
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Image.asset(path),
              ],
            ),
          );
        },
      ),
    );
  }
}
