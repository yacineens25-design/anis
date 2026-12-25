import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart' as x;

class DocumentsPage extends StatefulWidget {
  const DocumentsPage({super.key});
  @override
  State<DocumentsPage> createState() => _DocumentsPageState();
}

class _DocumentsPageState extends State<DocumentsPage> {
  List<File> files = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<Directory> folder() async => Directory(
          '${(await getApplicationDocumentsDirectory()).path}/documents')
      .create(recursive: true);

  Future<void> load() async {
    final list = (await folder()).listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    if (mounted) setState(() => files = list);
  }

  String nameOf(File f) => f.uri.pathSegments.last;

  Future<void> add() async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'docx'],
        allowMultiple: true,
        withData: true);
    if (picked == null) return;
    final dir = await folder();
    for (final item in picked.files) {
      if (item.bytes == null) continue;
      final dot = item.name.lastIndexOf('.');
      var file = File('${dir.path}/${item.name}');
      // Same name: keep both.
      for (var n = 2; await file.exists(); n++) {
        file = File('${dir.path}/${item.name.substring(0, dot)} ($n)'
            '${item.name.substring(dot)}');
      }
      await file.writeAsBytes(item.bytes!, flush: true);
    }
    await load();
  }

  Future<void> rename(File file) async {
    final full = nameOf(file);
    final dot = full.lastIndexOf('.');
    final ending = full.substring(dot);
    var value = full.substring(0, dot);
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('تعديل اسم الملف'),
        content: TextFormField(
            initialValue: value,
            autofocus: true,
            onChanged: (v) => value = v),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(d, value.trim()),
              child: const Text('حفظ')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final target =
        File('${file.parent.path}/${name.replaceAll('/', '-')}$ending');
    if (target.path == file.path) return;
    // Never overwrite another document.
    if (await target.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('يوجد ملف بهذا الاسم')));
      }
      return;
    }
    await file.rename(target.path);
    await load();
  }

  Future<void> remove(File file) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        content: Text('حذف ${nameOf(file)}؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          TextButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('حذف')),
        ],
      ),
    );
    if (sure != true) return;
    await file.delete();
    await load();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('وثائقي')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: add,
            icon: const Icon(Icons.upload_file),
            label: const Text('رفع وثيقة')),
        body: files.isEmpty
            ? const Center(child: Text('لا توجد وثائق'))
            : ListView(
                padding: const EdgeInsets.only(bottom: 90),
                children: [
                  for (final file in files)
                    ListTile(
                      leading: Icon(
                          file.path.toLowerCase().endsWith('.pdf')
                              ? Icons.picture_as_pdf
                              : Icons.description,
                          color: file.path.toLowerCase().endsWith('.pdf')
                              ? Colors.red
                              : Colors.blue),
                      title: GestureDetector(
                        onDoubleTap: () => rename(file),
                        child: Text(nameOf(file)),
                      ),
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                              builder: (_) => ViewerPage(file: file))),
                      trailing: IconButton(
                          icon: const Icon(Icons.delete),
                          onPressed: () => remove(file)),
                    ),
                ],
              ),
      ),
    );
  }
}

// Reads the document inside the app, without asking for another program.
class ViewerPage extends StatelessWidget {
  const ViewerPage({super.key, required this.file});
  final File file;

  // Word: the text of paragraphs and tables only.
  Future<List<String>> wordText() async {
    final archive = zip.ZipDecoder().decodeBytes(await file.readAsBytes());
    final xml = x.XmlDocument.parse(utf8
        .decode(archive.findFile('word/document.xml')!.content as List<int>));
    String read(x.XmlElement e) => e.descendants
        .whereType<x.XmlElement>()
        .map((n) => n.name.local == 't'
            ? n.innerText
            : n.name.local == 'tab'
                ? '\t'
                : n.name.local == 'br'
                    ? '\n'
                    : '')
        .join();
    final body = xml.descendants
        .whereType<x.XmlElement>()
        .firstWhere((e) => e.name.local == 'body');
    final lines = <String>[];
    for (final block in body.childElements) {
      if (block.name.local == 'tbl') {
        for (final row
            in block.childElements.where((e) => e.name.local == 'tr')) {
          lines.add(row.childElements
              .where((e) => e.name.local == 'tc')
              .map(read)
              .join('  |  '));
        }
      } else {
        lines.add(read(block));
      }
    }
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    if (file.path.toLowerCase().endsWith('.pdf')) return PdfScreen(file: file);
    return Scaffold(
      appBar: AppBar(title: Text(file.uri.pathSegments.last)),
      body: FutureBuilder<List<String>>(
              future: wordText(),
              builder: (context, result) {
                if (result.hasError) {
                  return const Center(child: Text('تعذرت قراءة الملف'));
                }
                if (!result.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final lines = result.data!;
                return ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: lines.length,
                  itemBuilder: (context, i) => Text(lines[i],
                      textDirection: RegExp('[\u0600-\u06FF]').hasMatch(lines[i])
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      style: const TextStyle(fontSize: 16, height: 1.7)),
                );
              },
            ),
    );
  }
}

// Pages are drawn by Android's own PDF renderer (see MainActivity).
const _pdf = MethodChannel('pdf');

class PdfScreen extends StatefulWidget {
  const PdfScreen({super.key, required this.file});
  final File file;
  @override
  State<PdfScreen> createState() => _PdfScreenState();
}

class _PdfScreenState extends State<PdfScreen> {
  final ScrollController scroll = ScrollController();
  final Map<int, Future<Uint8List?>> cache = {};
  List<double> ratios = []; // height / width of every page
  List<double> heights = [];
  String error = '';
  int page = 1;

  @override
  void initState() {
    super.initState();
    open();
    scroll.addListener(() {
      var top = 0.0;
      var i = 0;
      final middle = scroll.offset + scroll.position.viewportDimension / 2;
      while (i < heights.length - 1 && top + heights[i] < middle) {
        top += heights[i];
        i++;
      }
      if (i + 1 != page) setState(() => page = i + 1);
    });
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Future<void> open() async {
    try {
      final list = await _pdf
          .invokeListMethod<double>('sizes', {'path': widget.file.path});
      if (mounted) setState(() => ratios = list ?? []);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  // Only a few pages stay in memory.
  Future<Uint8List?> image(int i) {
    final found = cache.remove(i);
    final result = found ??
        _pdf.invokeMethod<Uint8List>(
            'page', {'path': widget.file.path, 'index': i});
    cache[i] = result;
    if (cache.length > 8) cache.remove(cache.keys.first);
    return result;
  }

  void zoom(int i) {
    Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text('${i + 1}')),
        body: FutureBuilder<Uint8List?>(
          future: image(i),
          builder: (context, data) => data.data == null
              ? const Center(child: CircularProgressIndicator())
              : InteractiveViewer(
                  maxScale: 5, child: Center(child: Image.memory(data.data!))),
        ),
      ),
    ));
  }

  Future<void> jump() async {
    var value = '';
    final text = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('رقم الصفحة (1 - ${ratios.length})',
            textDirection: TextDirection.rtl),
        content: TextFormField(
            autofocus: true,
            keyboardType: TextInputType.number,
            onChanged: (v) => value = v,
            onFieldSubmitted: (v) => Navigator.pop(d, v)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(d, value),
              child: const Text('اذهب')),
        ],
      ),
    );
    final number = int.tryParse(text?.trim() ?? '');
    if (number == null || number < 1 || number > ratios.length) return;
    final top = heights.take(number - 1).fold<double>(0, (a, b) => a + b);
    scroll.jumpTo(top.clamp(0, scroll.position.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    heights = [for (final r in ratios) width * r + 8];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.file.uri.pathSegments.last),
        actions: [
          TextButton.icon(
            onPressed: ratios.isEmpty ? null : jump,
            icon: const Icon(Icons.search, color: Colors.white),
            label: Text('${ratios.isEmpty ? 0 : page}/${ratios.length}',
                style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: error.isNotEmpty
          ? Center(child: Text('تعذرت قراءة الملف:\n$error'))
          : ratios.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  controller: scroll,
                  itemCount: ratios.length,
                  itemExtentBuilder: (i, _) =>
                      i < heights.length ? heights[i] : null,
                  itemBuilder: (context, i) => GestureDetector(
                    onDoubleTap: () => zoom(i),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: FutureBuilder<Uint8List?>(
                        future: image(i),
                        builder: (context, data) => data.data == null
                            ? const ColoredBox(color: Colors.white)
                            : Image.memory(data.data!,
                                fit: BoxFit.fill, gaplessPlayback: true),
                      ),
                    ),
                  ),
                ),
    );
  }
}
