import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

const Color kPaper = Color(0xFFF3EEE2);
const Color kPaperDark = Color(0xFFE8DFCC);
const Color kInk = Color(0xFF231F1A);
const Color kInkSoft = Color(0xFF5B5146);
const Color kRust = Color(0xFF8A4B2A);
const Color kRustLight = Color(0xFFB8744A);

/// App-wide setting for the Chinese script.
final ValueNotifier<bool> gSimplified = ValueNotifier<bool>(false);

/// App-wide setting for the parallel English (ESV) text.
final ValueNotifier<bool> gShowEnglish = ValueNotifier<bool>(true);

const Map<int, String> kSimplifiedNames = {
  1: '创世记', 2: '出埃及记', 3: '利未记', 4: '民数记', 5: '申命记',
  6: '约书亚记', 7: '士师记', 8: '路得记', 9: '撒母耳记上', 10: '撒母耳记下',
  11: '列王纪上', 12: '列王纪下', 13: '历代志上', 14: '历代志下',
  15: '以斯拉记', 16: '尼希米记', 17: '以斯帖记', 18: '约伯记', 19: '诗篇',
  20: '箴言', 21: '传道书', 22: '雅歌', 23: '以赛亚书', 24: '耶利米书',
  25: '耶利米哀歌', 26: '以西结书', 27: '但以理书', 28: '何西阿书', 29: '约珥书',
  30: '阿摩司书', 31: '俄巴底亚书', 32: '约拿书', 33: '弥迦书', 34: '那鸿书',
  35: '哈巴谷书', 36: '西番雅书', 37: '哈该书', 38: '撒迦利亚书', 39: '玛拉基书',
  40: '马太福音', 41: '马可福音', 42: '路加福音', 43: '约翰福音', 44: '使徒行传',
  45: '罗马书', 46: '哥林多前书', 47: '哥林多后书', 48: '加拉太书', 49: '以弗所书',
  50: '腓立比书', 51: '歌罗西书', 52: '帖撒罗尼迦前书', 53: '帖撒罗尼迦后书',
  54: '提摩太前书', 55: '提摩太后书', 56: '提多书', 57: '腓利门书', 58: '希伯来书',
  59: '雅各书', 60: '彼得前书', 61: '彼得后书', 62: '约翰一书', 63: '约翰二书',
  64: '约翰三书', 65: '犹大书', 66: '启示录',
};

String bookName(Book b, {bool? simplified}) {
  final simp = simplified ?? gSimplified.value;
  return simp ? (kSimplifiedNames[b.n] ?? b.zh) : b.zh;
}

class Book {
  Book({
    required this.n,
    required this.en,
    required this.zh,
    required this.testament,
    required this.folder,
    required this.chapters,
  });

  final int n;
  final String en;
  final String zh;
  final String testament;
  final String folder;
  final int chapters;

  factory Book.fromJson(Map<String, dynamic> j) => Book(
        n: j['n'] as int,
        en: j['en'] as String,
        zh: (j['zh'] as String?) ?? '',
        testament: j['testament'] as String,
        folder: j['folder'] as String,
        chapters: j['chapters'] as int,
      );
}

class Verse {
  Verse({
    required this.v,
    this.s,
    this.e,
    required this.trad,
    required this.simp,
    required this.eng,
  });

  final int v;
  final double? s;
  final double? e;
  final String trad;
  final String simp;
  final String eng;

  String text(bool simplified) => simplified ? simp : trad;
}

class ChapterData {
  ChapterData({required this.c, required this.file, required this.verses});

  final int c;
  final String file;
  final List<Verse> verses;
}

class BibleRepository {
  static String audioBase = '';
  static List<Book>? _books;
  static final Map<int, List<ChapterData>> _cache = {};

  static Future<List<Book>> books() async {
    if (_books != null) return _books!;
    final raw = await rootBundle.loadString('assets/data/books.json');
    final j = jsonDecode(raw) as Map<String, dynamic>;
    audioBase = j['audioBase'] as String;
    _books = (j['books'] as List)
        .map((e) => Book.fromJson(e as Map<String, dynamic>))
        .toList();
    return _books!;
  }

  static Future<List<ChapterData>> chapters(Book book) async {
    final cached = _cache[book.n];
    if (cached != null) return cached;
    final raw = await rootBundle.loadString(
      'assets/data/${book.n.toString().padLeft(2, '0')}.json',
    );
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final list = (j['chapters'] as List).map((c) {
      final cm = c as Map<String, dynamic>;
      return ChapterData(
        c: cm['c'] as int,
        file: cm['file'] as String,
        verses: (cm['verses'] as List).map((v) {
          final vm = v as Map<String, dynamic>;
          return Verse(
            v: vm['v'] as int,
            s: (vm['s'] as num?)?.toDouble(),
            e: (vm['e'] as num?)?.toDouble(),
            trad: vm['t'] as String,
            simp: vm['z'] as String,
            eng: (vm['en'] as String?) ?? '',
          );
        }).toList(),
      );
    }).toList();
    _cache[book.n] = list;
    return list;
  }

  static String audioUrl(String file) {
    final encoded = file.split('/').map(Uri.encodeComponent).join('/');
    final base = audioBase.endsWith('/') ? audioBase : '$audioBase/';
    return '$base$encoded';
  }
}

/// Manages on-demand downloaded chapter audio for offline listening.
class AudioCache {
  static Future<Directory> _baseDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/bible_audio');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static String _localPath(String file) {
    // file like "07-OT-Judges/07-OT-Judges-02.mp3"
    return file.replaceAll('/', '_');
  }

  static Future<File> fileFor(String file) async {
    final base = await _baseDir();
    return File('${base.path}/${_localPath(file)}');
  }

  static Future<bool> isDownloaded(String file) async {
    final f = await fileFor(file);
    return f.exists();
  }

  static Future<void> download(
    String file, {
    void Function(double progress)? onProgress,
  }) async {
    final url = BibleRepository.audioUrl(file);
    final f = await fileFor(file);
    final tmp = File('${f.path}.part');
    final req = http.Request('GET', Uri.parse(url));
    final resp = await http.Client().send(req);
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final total = resp.contentLength ?? 0;
    int received = 0;
    final sink = tmp.openWrite();
    await for (final chunk in resp.stream) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0 && onProgress != null) {
        onProgress(received / total);
      }
    }
    await sink.close();
    if (await f.exists()) await f.delete();
    await tmp.rename(f.path);
  }

  static Future<void> delete(String file) async {
    final f = await fileFor(file);
    if (await f.exists()) await f.delete();
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AmoyBibleApp());
}

class AmoyBibleApp extends StatelessWidget {
  const AmoyBibleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Amoy Audio Bible',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: kPaper,
        colorScheme: ColorScheme.fromSeed(
          seedColor: kRust,
          brightness: Brightness.light,
          surface: kPaper,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: kPaper,
          foregroundColor: kInk,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        textTheme: const TextTheme(
          bodyMedium: TextStyle(color: kInk, height: 1.5),
          bodyLarge: TextStyle(color: kInk, height: 1.6, fontSize: 18),
        ),
        splashColor: kRust.withValues(alpha: 0.12),
        highlightColor: kRust.withValues(alpha: 0.08),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Book>? _books;
  String _testament = 'OT';

  @override
  void initState() {
    super.initState();
    BibleRepository.books().then((b) {
      if (mounted) setState(() => _books = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final books = _books ?? const <Book>[];
    final shown = books.where((b) => b.testament == _testament).toList();
    return Scaffold(
      body: SafeArea(
        child: ValueListenableBuilder<bool>(
          valueListenable: gSimplified,
          builder: (context, simplified, _) {
            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 54,
                              height: 54,
                              decoration: BoxDecoration(
                                color: const Color(0xFF6B3415),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Icon(
                                Icons.headphones_rounded,
                                color: kPaper,
                                size: 30,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    simplified ? '厦门话有声圣经' : '廈門話有聲聖經',
                                    style: const TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w800,
                                      color: kInk,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    'Amoy Audio Bible',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: kInkSoft,
                                      letterSpacing: 1.4,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            ScriptToggle(simplified: simplified),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: kPaperDark,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              _testamentTab('OT', simplified ? '旧约' : '舊約', 'Old Testament'),
                              _testamentTab('NT', simplified ? '新约' : '新約', 'New Testament'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_books == null)
                  const SliverFillRemaining(
                    child: Center(child: CircularProgressIndicator(color: kRust)),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.42,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, i) {
                          final b = shown[i];
                          return _BookCard(book: b, simplified: simplified);
                        },
                        childCount: shown.length,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _testamentTab(String key, String zh, String en) {
    final selected = _testament == key;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _testament = key),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? kRust : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Column(
            children: [
              Text(
                zh,
                style: TextStyle(
                  color: selected ? kPaper : kInk,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              Text(
                en,
                style: TextStyle(
                  color: selected ? kPaper.withValues(alpha: 0.8) : kInkSoft,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ScriptToggle extends StatelessWidget {
  const ScriptToggle({super.key, required this.simplified, this.onDark = false});

  final bool simplified;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final bg = onDark ? Colors.white.withValues(alpha: 0.14) : kPaperDark;
    final fg = onDark ? kPaper : kInk;
    return GestureDetector(
      onTap: () => gSimplified.value = !simplified,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '繁',
              style: TextStyle(
                color: !simplified ? kRust : fg.withValues(alpha: 0.5),
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Text('/', style: TextStyle(color: fg.withValues(alpha: 0.4))),
            ),
            Text(
              '简',
              style: TextStyle(
                color: simplified ? kRust : fg.withValues(alpha: 0.5),
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EnglishToggle extends StatelessWidget {
  const EnglishToggle({super.key, required this.showEnglish, this.onDark = false});

  final bool showEnglish;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final bg = onDark ? Colors.white.withValues(alpha: 0.14) : kPaperDark;
    final fg = onDark ? kPaper : kInk;
    return GestureDetector(
      onTap: () => gShowEnglish.value = !showEnglish,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          'EN',
          style: TextStyle(
            color: showEnglish ? kRust : fg.withValues(alpha: 0.5),
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}

class _BookCard extends StatelessWidget {
  const _BookCard({required this.book, required this.simplified});

  final Book book;
  final bool simplified;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => ChapterPage(book: book)),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    book.n.toString().padLeft(2, '0'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: kRust,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  Text(
                    simplified ? '${book.chapters} 章' : '${book.chapters} 章',
                    style: const TextStyle(fontSize: 11, color: kInkSoft),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                bookName(book, simplified: simplified),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: kInk,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                book.en,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: kInkSoft),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChapterPage extends StatefulWidget {
  const ChapterPage({super.key, required this.book});

  final Book book;

  @override
  State<ChapterPage> createState() => _ChapterPageState();
}

class _ChapterPageState extends State<ChapterPage> {
  List<ChapterData>? _chapters;

  @override
  void initState() {
    super.initState();
    BibleRepository.chapters(widget.book).then((c) {
      if (mounted) setState(() => _chapters = c);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: gSimplified,
      builder: (context, simplified, _) {
        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bookName(widget.book, simplified: simplified),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
                ),
                Text(
                  widget.book.en,
                  style: const TextStyle(fontSize: 11, color: kInkSoft),
                ),
              ],
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: ScriptToggle(simplified: simplified),
              ),
            ],
          ),
          body: _chapters == null
              ? const Center(child: CircularProgressIndicator(color: kRust))
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 78,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.92,
                  ),
                  itemCount: _chapters!.length,
                  itemBuilder: (context, i) {
                    final ch = _chapters![i];
                    return Material(
                      color: Colors.white.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => PlayerPage(
                                book: widget.book,
                                initialChapter: ch.c,
                              ),
                            ),
                          );
                        },
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '${ch.c}',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: kInk,
                              ),
                            ),
                            const Text(
                              '章',
                              style: TextStyle(fontSize: 11, color: kInkSoft),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.book, required this.initialChapter});

  final Book book;
  final int initialChapter;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  final AudioPlayer _player = AudioPlayer();
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _verseKeys = {};

  List<ChapterData>? _allChapters;
  ChapterData? _chapter;
  int _chapterNumber = 0;
  int _activeVerse = -1;
  bool _loading = true;
  String? _error;
  bool _completedHandled = false;
  bool _showControls = true;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration?>? _durSub;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _buffering = false;
  bool _downloading = false;
  double _downloadProgress = 0;
  bool _downloaded = false;

  @override
  void initState() {
    super.initState();
    _chapterNumber = widget.initialChapter;
    _posSub = _player.positionStream.listen((p) {
      final chapter = _chapter;
      if (!mounted || chapter == null) return;
      _position = p;
      final sec = p.inMilliseconds / 1000.0;
      int active = -1;
      for (var i = 0; i < chapter.verses.length; i++) {
        final v = chapter.verses[i];
        if (v.s != null && v.e != null && sec >= v.s! && sec < v.e! + 0.4) {
          active = i;
          break;
        }
      }
      if (active != _activeVerse) {
        _activeVerse = active;
        if (active >= 0 && _playing) _scrollToVerse(active);
      }
      if (_playing) setState(() {});
    });
    _durSub = _player.durationStream.listen((d) {
      if (!mounted) return;
      setState(() => _duration = d ?? Duration.zero);
    });
    _stateSub = _player.playerStateStream.listen((state) {
      if (!mounted) return;
      setState(() {
        _playing = state.playing;
        _buffering = state.processingState == ProcessingState.loading ||
            state.processingState == ProcessingState.buffering;
      });
      if (state.processingState == ProcessingState.completed) {
        if (!_completedHandled) {
          _completedHandled = true;
          _goToChapter(_chapterNumber + 1, autoplay: true);
        }
      } else {
        _completedHandled = false;
      }
    });
    _init();
  }

  Future<void> _init() async {
    final all = await BibleRepository.chapters(widget.book);
    if (!mounted) return;
    _allChapters = all;
    await _loadChapter(_chapterNumber, autoplay: false);
  }

  Future<void> _loadChapter(int number, {bool autoplay = false}) async {
    final all = _allChapters;
    if (all == null || number < 1 || number > all.length) return;
    final chapter = all.firstWhere((c) => c.c == number, orElse: () => all[number - 1]);
    setState(() {
      _loading = true;
      _error = null;
      _chapter = chapter;
      _chapterNumber = chapter.c;
      _activeVerse = -1;
      _verseKeys.clear();
      _position = Duration.zero;
      _duration = Duration.zero;
    });
    try {
      final downloaded = await AudioCache.isDownloaded(chapter.file);
      if (downloaded) {
        final f = await AudioCache.fileFor(chapter.file);
        await _player.setFilePath(f.path);
      } else {
        final url = BibleRepository.audioUrl(chapter.file);
        await _player.setUrl(url);
      }
      if (!mounted) return;
      final isDl = await AudioCache.isDownloaded(chapter.file);
      setState(() {
        _loading = false;
        _downloaded = isDl;
      });
      if (autoplay) {
        await _player.play();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the audio. Check your internet connection.';
      });
    }
  }

  Future<void> _downloadCurrent() async {
    final chapter = _chapter;
    if (chapter == null || _downloading) return;
    setState(() {
      _downloading = true;
      _downloadProgress = 0;
    });
    try {
      await AudioCache.download(chapter.file, onProgress: (p) {
        if (mounted) setState(() => _downloadProgress = p);
      });
      if (!mounted) return;
      final wasPlaying = _playing;
      await _player.stop();
      await _loadChapter(_chapterNumber, autoplay: wasPlaying);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Downloaded for offline listening.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _deleteCurrent() async {
    final chapter = _chapter;
    if (chapter == null) return;
    await AudioCache.delete(chapter.file);
    if (!mounted) return;
    final wasPlaying = _playing;
    await _player.stop();
    await _loadChapter(_chapterNumber, autoplay: wasPlaying);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Removed offline copy.')),
      );
    }
  }

  Future<void> _goToChapter(int number, {bool autoplay = false}) async {
    final all = _allChapters;
    if (all == null || number < 1 || number > all.length) return;
    if (_playing) await _player.stop();
    await _loadChapter(number, autoplay: autoplay);
  }

  void _scrollToVerse(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _verseKeys[index]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.32,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _seekToVerse(Verse v) {
    if (v.s == null) return;
    _player.seek(Duration(milliseconds: (v.s! * 1000).round()));
    if (!_playing) _player.play();
  }

  void _togglePlay() {
    if (_error != null) {
      _loadChapter(_chapterNumber, autoplay: true);
      return;
    }
    if (_playing) {
      _player.pause();
    } else {
      if (_player.processingState == ProcessingState.completed) {
        _player.seek(Duration.zero);
      }
      _player.play();
    }
  }

  Future<void> _skip(int seconds) async {
    final max = _duration.inMilliseconds;
    var target = _position.inMilliseconds + seconds * 1000;
    if (target < 0) target = 0;
    if (max > 0 && target > max) target = max;
    await _player.seek(Duration(milliseconds: target));
  }

  Future<void> _pickChapter() async {
    final all = _allChapters;
    if (all == null) return;
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: kPaper,
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${bookName(widget.book)} · ${widget.book.en}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 68,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 1.1,
                    ),
                    itemCount: all.length,
                    itemBuilder: (context, i) {
                      final c = all[i].c;
                      final selected = c == _chapterNumber;
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => Navigator.pop(context, c),
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected ? kRust : kPaperDark,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$c',
                            style: TextStyle(
                              color: selected ? kPaper : kInk,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null && picked != _chapterNumber) {
      _goToChapter(picked, autoplay: true);
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _stateSub?.cancel();
    _durSub?.cancel();
    _player.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final chapter = _chapter;
    return ValueListenableBuilder<bool>(
      valueListenable: gSimplified,
      builder: (context, simplified, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: gShowEnglish,
          builder: (context, showEnglish, _) {
            return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bookName(book, simplified: simplified),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                ),
                Text(
                  '${simplified ? '第' : '第'} $_chapterNumber ${simplified ? '章' : '章'} · ${book.en}',
                  style: const TextStyle(fontSize: 11, color: kInkSoft),
                ),
              ],
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: EnglishToggle(showEnglish: showEnglish),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ScriptToggle(simplified: simplified),
              ),
              IconButton(
                tooltip: 'Chapters',
                icon: const Icon(Icons.grid_view_rounded),
                onPressed: _pickChapter,
              ),
            ],
          ),
          body: chapter == null
              ? const Center(child: CircularProgressIndicator(color: kRust))
              : Column(
                  children: [
                    Expanded(
                      child: ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
                        itemCount: chapter.verses.length,
                        itemBuilder: (context, i) {
                          final v = chapter.verses[i];
                          final active = i == _activeVerse;
                          final key = _verseKeys.putIfAbsent(i, () => GlobalKey());
                          return Padding(
                            key: key,
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Material(
                              color: active
                                  ? kRust.withValues(alpha: 0.12)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => _seekToVerse(v),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                        width: 26,
                                        child: Padding(
                                          padding: const EdgeInsets.only(top: 3),
                                          child: Text(
                                            '${v.v}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              color: active ? kRust : kInkSoft,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              v.text(simplified),
                                              style: TextStyle(
                                                fontSize: 19,
                                                height: 1.55,
                                                color: active
                                                    ? kInk
                                                    : kInk.withValues(alpha: 0.92),
                                                fontWeight: active
                                                    ? FontWeight.w600
                                                    : FontWeight.w400,
                                              ),
                                            ),
                                            if (showEnglish && v.eng.isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Text(
                                                v.eng,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  height: 1.4,
                                                  color: active
                                                      ? kInkSoft
                                                      : kInkSoft.withValues(alpha: 0.78),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    _buildPlayerPanel(simplified),
                  ],
                ),
            );
          },
        );
      },
    );
  }

  Widget _buildPlayerPanel(bool simplified) {
    final all = _allChapters;
    final canPrev = all != null && _chapterNumber > 1;
    final canNext = all != null && _chapterNumber < all.length;
    final totalMs = _duration.inMilliseconds;
    final posMs = _position.inMilliseconds.clamp(0, totalMs > 0 ? totalMs : 1).toInt();
    final maxMs = totalMs > 0 ? totalMs.toDouble() : 1.0;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF2A211A),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () => setState(() => _showControls = !_showControls),
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: kPaper.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _error!,
                          style: const TextStyle(color: Color(0xFFF0B9A0), fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: _togglePlay,
                        child: const Text('Retry', style: TextStyle(color: kPaper)),
                      ),
                    ],
                  ),
                ),
              if (_showControls) ...[
                Row(
                  children: [
                    IconButton(
                      tooltip: simplified ? '上一章' : '上一章',
                      onPressed: canPrev ? () => _goToChapter(_chapterNumber - 1, autoplay: true) : null,
                      icon: Icon(Icons.skip_previous_rounded, color: canPrev ? kPaper : kPaper.withValues(alpha: 0.25)),
                    ),
                    Expanded(
                      child: Center(
                        child: GestureDetector(
                          onTap: _pickChapter,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
                            child: Text(
                              '${bookName(widget.book, simplified: simplified)} · ${_chapterNumber}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: kPaper,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '下一章',
                      onPressed: canNext ? () => _goToChapter(_chapterNumber + 1, autoplay: true) : null,
                      icon: Icon(Icons.skip_next_rounded, color: canNext ? kPaper : kPaper.withValues(alpha: 0.25)),
                    ),
                  ],
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                    activeTrackColor: kRustLight,
                    inactiveTrackColor: kPaper.withValues(alpha: 0.18),
                    thumbColor: kPaper,
                  ),
                  child: Slider(
                    value: posMs.clamp(0, maxMs.toInt()).toDouble(),
                    max: maxMs,
                    onChanged: (v) {
                      setState(() {
                        _position = Duration(milliseconds: v.round());
                      });
                    },
                    onChangeEnd: (v) {
                      _player.seek(Duration(milliseconds: v.round()));
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Text(
                        _fmt(_position),
                        style: TextStyle(
                          color: kPaper.withValues(alpha: 0.65),
                          fontSize: 11,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const Spacer(),
                      Text(
                        totalMs > 0 ? _fmt(_duration) : '--:--',
                        style: TextStyle(
                          color: kPaper.withValues(alpha: 0.65),
                          fontSize: 11,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Back 10 seconds',
                    iconSize: 28,
                    onPressed: () => _skip(-10),
                    icon: const Icon(Icons.replay_10_rounded, color: kPaper),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    decoration: const BoxDecoration(
                      color: kRust,
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      iconSize: 34,
                      padding: const EdgeInsets.all(12),
                      tooltip: _playing ? 'Pause' : 'Play',
                      onPressed: _loading && _chapter == null ? null : _togglePlay,
                      icon: _buffering
                          ? const SizedBox(
                              width: 32,
                              height: 32,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: kPaper,
                              ),
                            )
                          : Icon(
                              _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: kPaper,
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton(
                    tooltip: 'Forward 10 seconds',
                    iconSize: 28,
                    onPressed: () => _skip(10),
                    icon: const Icon(Icons.forward_10_rounded, color: kPaper),
                  ),
                  const SizedBox(width: 12),
                  if (_downloading)
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        value: _downloadProgress > 0 ? _downloadProgress : null,
                        strokeWidth: 2.5,
                        color: kPaper,
                      ),
                    )
                  else
                    IconButton(
                      tooltip: _downloaded ? 'Remove offline copy' : 'Download for offline',
                      iconSize: 24,
                      onPressed: _downloaded ? _deleteCurrent : _downloadCurrent,
                      icon: Icon(
                        _downloaded ? Icons.download_done_rounded : Icons.download_rounded,
                        color: _downloaded ? kRustLight : kPaper,
                      ),
                    ),
                  const SizedBox(width: 12),
                  GestureDetector(
                    onTap: () {
                      final speeds = [0.75, 1.0, 1.25, 1.5];
                      final cur = _player.speed;
                      final next = speeds.firstWhere((s) => s > cur + 0.01,
                          orElse: () => speeds.first);
                      _player.setSpeed(next);
                      setState(() {});
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        border: Border.all(color: kPaper.withValues(alpha: 0.3)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${_player.speed.toStringAsFixed(_player.speed == 1.0 ? 1 : 2)}x',
                        style: const TextStyle(
                          color: kPaper,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
