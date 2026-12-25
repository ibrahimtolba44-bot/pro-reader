import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import 'package:xml/xml.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProReaderApp());
}

class ProReaderApp extends StatelessWidget {
  const ProReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'قارئ الكتب الاحترافي',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1B5E20)),
        useMaterial3: true,
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child!,
        );
      },
      home: const LibraryScreen(),
    );
  }
}

class BookItem {
  final String id;
  final String title;
  final String filePath;
  final String format; // pdf, epub, txt
  bool isFavorite;
  double progress; // 0.0 to 1.0
  int currentPage; // page for PDF, chapter index for EPUB
  int totalPages;
  double scrollOffset;
  int lastReadAt;

  BookItem({
    required this.id,
    required this.title,
    required this.filePath,
    required this.format,
    this.isFavorite = false,
    this.progress = 0.0,
    this.currentPage = 1,
    this.totalPages = 1,
    this.scrollOffset = 0.0,
    required this.lastReadAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'filePath': filePath,
        'format': format,
        'isFavorite': isFavorite,
        'progress': progress,
        'currentPage': currentPage,
        'totalPages': totalPages,
        'scrollOffset': scrollOffset,
        'lastReadAt': lastReadAt,
      };

  factory BookItem.fromJson(Map<String, dynamic> json) => BookItem(
        id: json['id'] as String,
        title: json['title'] as String,
        filePath: json['filePath'] as String,
        format: json['format'] as String,
        isFavorite: json['isFavorite'] as bool? ?? false,
        progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
        currentPage: json['currentPage'] as int? ?? 1,
        totalPages: json['totalPages'] as int? ?? 1,
        scrollOffset: (json['scrollOffset'] as num?)?.toDouble() ?? 0.0,
        lastReadAt: json['lastReadAt'] as int? ?? 0,
      );
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<BookItem> _books = [];
  String _selectedFilter = 'all'; // all, favorites, reading
  String _searchQuery = '';
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadLibrary();
  }

  Future<void> _loadLibrary() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('library_books_v1');
    if (raw != null) {
      final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
      _books = decoded
          .map((e) => BookItem.fromJson(e as Map<String, dynamic>))
          .where((b) => File(b.filePath).existsSync())
          .toList();
      _books.sort((a, b) => b.lastReadAt.compareTo(a.lastReadAt));
    }
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _saveLibrary() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_books.map((b) => b.toJson()).toList());
    await prefs.setString('library_books_v1', encoded);
  }

  Future<void> _pickAndAddBook() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'epub', 'txt'],
    );
    if (result == null || result.files.single.path == null) return;

    final picked = result.files.single;
    final sourceFile = File(picked.path!);
    final ext = (picked.extension ?? '').toLowerCase();

    final appDir = await getApplicationDocumentsDirectory();
    final booksDir = Directory('${appDir.path}/books');
    if (!booksDir.existsSync()) {
      booksDir.createSync(recursive: true);
    }

    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final destPath = '${booksDir.path}/$id.$ext';
    await sourceFile.copy(destPath);

    final title = picked.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    final newBook = BookItem(
      id: id,
      title: title,
      filePath: destPath,
      format: ext,
      lastReadAt: DateTime.now().millisecondsSinceEpoch,
    );

    setState(() {
      _books.insert(0, newBook);
    });
    await _saveLibrary();
  }

  void _toggleFavorite(BookItem book) {
    setState(() {
      book.isFavorite = !book.isFavorite;
    });
    _saveLibrary();
  }

  Future<void> _deleteBook(BookItem book) async {
    final file = File(book.filePath);
    if (file.existsSync()) {
      await file.delete();
    }
    setState(() {
      _books.removeWhere((b) => b.id == book.id);
    });
    await _saveLibrary();
  }

  Future<void> _openBook(BookItem book) async {
    book.lastReadAt = DateTime.now().millisecondsSinceEpoch;
    await _saveLibrary();

    if (!mounted) return;
    if (book.format == 'pdf') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PdfReaderScreen(
            book: book,
            onUpdate: () {
              setState(() {});
              _saveLibrary();
            },
          ),
        ),
      );
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => TextEpubReaderScreen(
            book: book,
            onUpdate: () {
              setState(() {});
              _saveLibrary();
            },
          ),
        ),
      );
    }
    setState(() {
      _books.sort((a, b) => b.lastReadAt.compareTo(a.lastReadAt));
    });
  }

  List<BookItem> get _filteredBooks {
    return _books.where((book) {
      if (_selectedFilter == 'favorites' && !book.isFavorite) return false;
      if (_selectedFilter == 'reading' &&
          (book.progress <= 0.0 || book.progress >= 1.0)) {
        return false;
      }
      if (_searchQuery.isNotEmpty &&
          !book.title.toLowerCase().contains(_searchQuery.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final books = _filteredBooks;
    return Scaffold(
      appBar: AppBar(
        title: const Text('مكتبتي للقراءة',
            style: TextStyle(fontWeight: FontWeight.bold)),
        centerTitle: false,
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _pickAndAddBook,
        icon: const Icon(Icons.add),
        label: const Text('إضافة كتاب'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'ابحث في كتبك...',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                isDense: true,
              ),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                ChoiceChip(
                  label: Text('الكل (${_books.length})'),
                  selected: _selectedFilter == 'all',
                  onSelected: (_) => setState(() => _selectedFilter = 'all'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(
                      'المفضلة (${_books.where((b) => b.isFavorite).length})'),
                  selected: _selectedFilter == 'favorites',
                  onSelected: (_) =>
                      setState(() => _selectedFilter = 'favorites'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('قيد القراءة'),
                  selected: _selectedFilter == 'reading',
                  onSelected: (_) =>
                      setState(() => _selectedFilter = 'reading'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : books.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.menu_book_rounded,
                                size: 72, color: Colors.grey.shade400),
                            const SizedBox(height: 12),
                            Text(
                              'لا توجد كتب هنا بعد.\nاضغط على "إضافة كتاب" لاستيراد PDF أو EPUB أو TXT.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: Colors.grey.shade600, fontSize: 15),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                        itemCount: books.length,
                        itemBuilder: (context, index) {
                          final book = books[index];
                          final percent =
                              (book.progress * 100).clamp(0, 100).toStringAsFixed(1);
                          return Card(
                            margin: const EdgeInsets.only(bottom: 12),
                            elevation: 1,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => _openBook(book),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: _badgeColor(book.format)
                                                .withOpacity(0.15),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            book.format.toUpperCase(),
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12,
                                              color: _badgeColor(book.format),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            book.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          icon: Icon(
                                            book.isFavorite
                                                ? Icons.favorite
                                                : Icons.favorite_border,
                                            color: book.isFavorite
                                                ? Colors.red
                                                : Colors.grey,
                                          ),
                                          onPressed: () =>
                                              _toggleFavorite(book),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                              Icons.delete_outline,
                                              color: Colors.grey),
                                          onPressed: () => _deleteBook(book),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            child: LinearProgressIndicator(
                                              value:
                                                  book.progress.clamp(0.0, 1.0),
                                              minHeight: 7,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Text(
                                          '$percent%',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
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
  }

  Color _badgeColor(String format) {
    switch (format) {
      case 'pdf':
        return Colors.red.shade700;
      case 'epub':
        return Colors.blue.shade700;
      default:
        return Colors.teal.shade700;
    }
  }
}

class PdfReaderScreen extends StatefulWidget {
  final BookItem book;
  final VoidCallback onUpdate;

  const PdfReaderScreen({
    super.key,
    required this.book,
    required this.onUpdate,
  });

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends State<PdfReaderScreen> {
  final PdfViewerController _pdfController = PdfViewerController();
  late int _currentPage;
  late int _totalPages;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.book.currentPage;
    _totalPages = widget.book.totalPages;
  }

  @override
  Widget build(BuildContext context) {
    final percent = (_totalPages > 0 ? (_currentPage / _totalPages) * 100 : 0)
        .clamp(0, 100)
        .toStringAsFixed(1);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.book.title, overflow: TextOverflow.ellipsis),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                '$percent%',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          IconButton(
            icon: Icon(
              widget.book.isFavorite ? Icons.favorite : Icons.favorite_border,
              color: widget.book.isFavorite ? Colors.red : null,
            ),
            onPressed: () {
              setState(() {
                widget.book.isFavorite = !widget.book.isFavorite;
              });
              widget.onUpdate();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: SfPdfViewer.file(
              File(widget.book.filePath),
              controller: _pdfController,
              onDocumentLoaded: (details) {
                setState(() {
                  _totalPages = details.document.pages.count;
                  widget.book.totalPages = _totalPages;
                });
                if (widget.book.currentPage > 1 &&
                    widget.book.currentPage <= _totalPages) {
                  _pdfController.jumpToPage(widget.book.currentPage);
                }
                widget.onUpdate();
              },
              onPageChanged: (details) {
                setState(() {
                  _currentPage = details.newPageNumber;
                  widget.book.currentPage = _currentPage;
                  if (_totalPages > 0) {
                    widget.book.progress = _currentPage / _totalPages;
                  }
                });
                widget.onUpdate();
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('صفحة $_currentPage من $_totalPages'),
                Text('نسبة الإنجاز: $percent%'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class EpubChapter {
  final String title;
  final String content;
  EpubChapter({required this.title, required this.content});
}

class TextEpubReaderScreen extends StatefulWidget {
  final BookItem book;
  final VoidCallback onUpdate;

  const TextEpubReaderScreen({
    super.key,
    required this.book,
    required this.onUpdate,
  });

  @override
  State<TextEpubReaderScreen> createState() => _TextEpubReaderScreenState();
}

class _TextEpubReaderScreenState extends State<TextEpubReaderScreen> {
  final ScrollController _scrollController = ScrollController();
  List<EpubChapter> _chapters = [];
  int _currentChapter = 0;
  double _fontSize = 20.0;
  int _themeMode = 1; // 0: Light, 1: Sepia, 2: Dark
  bool _isRtl = true;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _currentChapter = (widget.book.currentPage - 1).clamp(0, 999999);
    _scrollController.addListener(_onScroll);
    _loadContent();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadContent() async {
    try {
      if (widget.book.format == 'txt') {
        final text = await File(widget.book.filePath).readAsString();
        _chapters = [EpubChapter(title: widget.book.title, content: text)];
      } else {
        _chapters = await _parseEpub(widget.book.filePath);
      }

      if (_chapters.isEmpty) {
        _chapters = [
          EpubChapter(
              title: widget.book.title,
              content: 'تعذر استخراج النص من هذا الملف.')
        ];
      }

      if (_currentChapter >= _chapters.length) {
        _currentChapter = 0;
      }

      widget.book.totalPages = _chapters.length;
      if (mounted) {
        setState(() => _isLoading = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollController.hasClients && widget.book.scrollOffset > 0) {
            final target = widget.book.scrollOffset
                .clamp(0.0, _scrollController.position.maxScrollExtent);
            _scrollController.jumpTo(target);
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _chapters = [
            EpubChapter(title: 'خطأ', content: 'حدث خطأ أثناء فتح الملف:\n$e')
          ];
          _isLoading = false;
        });
      }
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _chapters.isEmpty) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    final currentOffset = _scrollController.offset;
    final chapterRatio =
        maxExtent > 0 ? (currentOffset / maxExtent).clamp(0.0, 1.0) : 1.0;

    final totalProgress = (_currentChapter + chapterRatio) / _chapters.length;

    widget.book.currentPage = _currentChapter + 1;
    widget.book.scrollOffset = currentOffset;
    widget.book.progress = totalProgress.clamp(0.0, 1.0);
    widget.onUpdate();
    setState(() {});
  }

  void _goToChapter(int index) {
    if (index < 0 || index >= _chapters.length) return;
    setState(() {
      _currentChapter = index;
      widget.book.currentPage = _currentChapter + 1;
      widget.book.scrollOffset = 0.0;
      widget.book.progress = (_currentChapter + 1) / _chapters.length;
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    widget.onUpdate();
  }

  Future<List<EpubChapter>> _parseEpub(String path) async {
    final bytes = await File(path).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final fileMap = <String, ArchiveFile>{};
    for (final file in archive) {
      if (file.isFile) {
        fileMap[file.name] = file;
      }
    }

    final List<String> spinePaths = [];
    final containerFile = fileMap['META-INF/container.xml'];
    if (containerFile != null) {
      final containerXml = XmlDocument.parse(
        utf8.decode(containerFile.content as List<int>, allowMalformed: true),
      );
      final rootfile = containerXml.findAllElements('rootfile').firstOrNull;
      final opfPath = rootfile?.getAttribute('full-path');
      if (opfPath != null && fileMap.containsKey(opfPath)) {
        final baseDir = opfPath.contains('/')
            ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1)
            : '';
        final opfXml = XmlDocument.parse(
          utf8.decode(fileMap[opfPath]!.content as List<int>,
              allowMalformed: true),
        );
        final manifest = <String, String>{};
        for (final item in opfXml.findAllElements('item')) {
          final id = item.getAttribute('id');
          final href = item.getAttribute('href');
          if (id != null && href != null) {
            manifest[id] = Uri.decodeFull('$baseDir$href');
          }
        }
        for (final ref in opfXml.findAllElements('itemref')) {
          final idref = ref.getAttribute('idref');
          if (idref != null && manifest.containsKey(idref)) {
            spinePaths.add(manifest[idref]!);
          }
        }
      }
    }

    final targetPaths = spinePaths.isNotEmpty
        ? spinePaths
        : (fileMap.keys
            .where((k) =>
                k.endsWith('.xhtml') ||
                k.endsWith('.html') ||
                k.endsWith('.htm'))
            .toList()
          ..sort());

    final chapters = <EpubChapter>[];
    int chapterIndex = 1;
    for (final p in targetPaths) {
      final file = fileMap[p];
      if (file == null) continue;
      final html =
          utf8.decode(file.content as List<int>, allowMalformed: true);
      final cleanText = _stripHtml(html);
      if (cleanText.trim().isNotEmpty) {
        chapters.add(EpubChapter(
          title: 'الفصل $chapterIndex',
          content: cleanText,
        ));
        chapterIndex++;
      }
    }
    return chapters;
  }

  String _stripHtml(String html) {
    var text = html
        .replaceAll(RegExp(r'<style[^>]*>[\s\S]*?</style>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<script[^>]*>[\s\S]*?</script>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<head[^>]*>[\s\S]*?</head>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|h[1-6]|li)>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  Color get _bgColor {
    if (_themeMode == 1) return const Color(0xFFF5ECD7); // Sepia
    if (_themeMode == 2) return const Color(0xFF1A1A1A); // Dark
    return Colors.white;
  }

  Color get _textColor {
    if (_themeMode == 1) return const Color(0xFF3B2F2F);
    if (_themeMode == 2) return const Color(0xFFE0E0E0);
    return Colors.black87;
  }

  @override
  Widget build(BuildContext context) {
    final percent =
        (widget.book.progress * 100).clamp(0, 100).toStringAsFixed(1);

    return Scaffold(
      backgroundColor: _bgColor,
      appBar: AppBar(
        backgroundColor: _bgColor,
        foregroundColor: _textColor,
        elevation: 0.5,
        title: Text(widget.book.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'تبديل اتجاه النص (عربي / إنجليزي)',
            icon: const Icon(Icons.format_textdirection_r_to_l),
            onPressed: () => setState(() => _isRtl = !_isRtl),
          ),
          IconButton(
            tooltip: 'تصغير الخط',
            icon: const Icon(Icons.text_decrease),
            onPressed: () =>
                setState(() => _fontSize = (_fontSize - 2).clamp(14, 34)),
          ),
          IconButton(
            tooltip: 'تكبير الخط',
            icon: const Icon(Icons.text_increase),
            onPressed: () =>
                setState(() => _fontSize = (_fontSize + 2).clamp(14, 34)),
          ),
          IconButton(
            tooltip: 'تغيير وضع القراءة (فاتح / ورقي / ليلي)',
            icon: const Icon(Icons.brightness_6),
            onPressed: () =>
                setState(() => _themeMode = (_themeMode + 1) % 3),
          ),
        ],
      ),
      drawer: _chapters.length > 1
          ? Drawer(
              child: SafeArea(
                child: Column(
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('فهرس الفصول',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                    const Divider(),
                    Expanded(
                      child: ListView.builder(
                        itemCount: _chapters.length,
                        itemBuilder: (context, index) => ListTile(
                          selected: index == _currentChapter,
                          title: Text(_chapters[index].title),
                          onTap: () {
                            Navigator.pop(context);
                            _goToChapter(index);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 20),
                    child: Directionality(
                      textDirection:
                          _isRtl ? TextDirection.rtl : TextDirection.ltr,
                      child: SelectableText(
                        _chapters[_currentChapter].content,
                        style: TextStyle(
                          fontSize: _fontSize,
                          height: 1.8,
                          color: _textColor,
                        ),
                      ),
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  color: _themeMode == 2
                      ? Colors.black54
                      : Colors.black.withOpacity(0.05),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (_chapters.length > 1)
                        TextButton.icon(
                          onPressed: _currentChapter > 0
                              ? () => _goToChapter(_currentChapter - 1)
                              : null,
                          icon: const Icon(Icons.chevron_left),
                          label: const Text('السابق'),
                        )
                      else
                        const SizedBox(width: 60),
                      Text(
                        '${_currentChapter + 1} / ${_chapters.length}  •  $percent%',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: _textColor,
                        ),
                      ),
                      if (_chapters.length > 1)
                        TextButton.icon(
                          onPressed: _currentChapter < _chapters.length - 1
                              ? () => _goToChapter(_currentChapter + 1)
                              : null,
                          icon: const Icon(Icons.chevron_right),
                          label: const Text('التالي'),
                        )
                      else
                        const SizedBox(width: 60),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
