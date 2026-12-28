import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart' as x;

import 'sheet_view.dart';

const _images = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'];
bool _isImage(String path) =>
    _images.contains(path.split('.').last.toLowerCase());

class DocumentsPage extends StatefulWidget {
  const DocumentsPage({super.key, this.path});
  final String? path; // null: the main folder
  @override
  State<DocumentsPage> createState() => _DocumentsPageState();
}

class _DocumentsPageState extends State<DocumentsPage> {
  List<FileSystemEntity> items = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<Directory> root() async => Directory(
          '${(await getApplicationDocumentsDirectory()).path}/documents')
      .create(recursive: true);

  Future<Directory> folder() async =>
      widget.path == null ? await root() : Directory(widget.path!);

  String nameOf(FileSystemEntity f) =>
      f.path.substring(f.path.lastIndexOf('/') + 1);

  Future<void> load() async {
    final dir = await folder();
    final list = dir
        .listSync()
        .where((e) => nameOf(e) != 'order.json')
        .toList();
    var order = <String>[];
    try {
      order = (jsonDecode(await File('${dir.path}/order.json').readAsString())
              as List)
          .cast<String>();
    } catch (_) {}
    int rank(FileSystemEntity e) {
      final i = order.indexOf(nameOf(e));
      if (i >= 0) return i;
      // New items: folders first.
      return order.length + (e is Directory ? 0 : 1);
    }
    list.sort((x, y) {
      final r = rank(x).compareTo(rank(y));
      return r != 0 ? r : x.path.compareTo(y.path);
    });
    if (mounted) setState(() => items = list);
  }

  Future<void> saveOrder() async => File('${(await folder()).path}/order.json')
      .writeAsString(jsonEncode([for (final e in items) nameOf(e)]));

  void say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> add() async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'docx', 'xlsx', ..._images],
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

  Future<String?> ask(String title, String initial) {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title, textDirection: TextDirection.rtl),
        content: TextFormField(
            initialValue: initial,
            autofocus: true,
            onChanged: (v) => value = v),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () =>
                  Navigator.pop(d, value.trim().replaceAll('/', '-')),
              child: const Text('حفظ')),
        ],
      ),
    );
  }

  Future<bool> exists(String path) async =>
      await FileSystemEntity.type(path) != FileSystemEntityType.notFound;

  Future<void> newFolder() async {
    final name = await ask('اسم المجلد', '');
    if (name == null || name.isEmpty || name.startsWith('.')) return;
    final path = '${(await folder()).path}/$name';
    if (await exists(path)) return say('الاسم موجود من قبل');
    await Directory(path).create();
    await load();
  }

  Future<void> rename(FileSystemEntity item) async {
    final full = nameOf(item);
    final dot = item is File ? full.lastIndexOf('.') : -1;
    final ending = dot < 0 ? '' : full.substring(dot);
    final name =
        await ask('تعديل الاسم', dot < 0 ? full : full.substring(0, dot));
    if (name == null || name.isEmpty || name.startsWith('.')) return;
    final target = '${item.parent.path}/$name$ending';
    if (target == item.path) return;
    if (await exists(target)) return say('الاسم موجود من قبل');
    final i = items.indexOf(item);
    final renamed = await item.rename(target);
    if (i >= 0) items[i] = renamed;
    await saveOrder();
    await load();
  }

  // Moves a document into any folder, or back to the main page.
  Future<void> move(File file) async {
    final base = await root();
    final folders = [
      base,
      ...base.listSync(recursive: true).whereType<Directory>()
    ].where((d) => d.path != file.parent.path).toList();
    if (!mounted) return;
    final target = await showDialog<Directory>(
      context: context,
      builder: (d) => SimpleDialog(
        title: const Text('انقل إلى', textDirection: TextDirection.rtl),
        children: [
          for (final f in folders)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, f),
              child: Text(
                  f.path == base.path
                      ? 'الصفحة الرئيسية لوثائقي'
                      : f.path.substring(base.path.length + 1),
                  textDirection: TextDirection.rtl),
            ),
        ],
      ),
    );
    if (target == null) return;
    final path = '${target.path}/${nameOf(file)}';
    if (await exists(path)) return say('يوجد ملف بهذا الاسم هناك');
    await file.rename(path);
    await load();
  }

  Future<void> remove(FileSystemEntity item) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        content: Text(
            item is Directory
                ? 'حذف المجلد ${nameOf(item)} وكل ما بداخله؟'
                : 'حذف ${nameOf(item)}؟',
            textDirection: TextDirection.rtl),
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
    await item.delete(recursive: true);
    await load();
  }

  Widget tile(FileSystemEntity item) {
    final pdf = item.path.toLowerCase().endsWith('.pdf');
    final isFolder = item is Directory;
    return ListTile(
      key: ValueKey(item.path),
      leading: Icon(
          isFolder
              ? Icons.folder
              : pdf
                  ? Icons.picture_as_pdf
                  : _isImage(item.path)
                      ? Icons.image
                      : item.path.toLowerCase().endsWith('.xlsx')
                          ? Icons.table_chart
                          : Icons.description,
          color: isFolder
              ? Colors.amber
              : pdf
                  ? Colors.red
                  : _isImage(item.path)
                      ? Colors.purple
                      : item.path.toLowerCase().endsWith('.xlsx')
                          ? Colors.green
                          : Colors.blue),
      title: GestureDetector(
        onDoubleTap: () => rename(item),
        child: Text(nameOf(item)),
      ),
      onTap: () async {
        await Navigator.push(
            context,
            MaterialPageRoute<void>(
                builder: (_) => item is File
                    ? ViewerPage(file: item)
                    : DocumentsPage(path: item.path)));
        await load();
      },
      trailing: PopupMenuButton<String>(
        onSelected: (choice) {
          if (choice == 'rename') rename(item);
          if (choice == 'move' && item is File) move(item);
          if (choice == 'delete') remove(item);
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'rename', child: Text('تعديل الاسم')),
          if (item is File)
            const PopupMenuItem(value: 'move', child: Text('نقل إلى مجلد')),
          const PopupMenuItem(value: 'delete', child: Text('حذف')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
            title: Text(widget.path == null
                ? 'وثائقي'
                : widget.path!.substring(widget.path!.lastIndexOf('/') + 1)),
            actions: [
              IconButton(
                  icon: const Icon(Icons.create_new_folder),
                  tooltip: 'مجلد جديد',
                  onPressed: newFolder),
            ]),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: add,
            icon: const Icon(Icons.upload_file),
            label: const Text('رفع وثيقة')),
        body: items.isEmpty
            ? const Center(child: Text('لا توجد وثائق'))
            : ReorderableListView(
                padding: const EdgeInsets.only(bottom: 90),
                onReorder: (from, to) {
                  setState(() {
                    if (to > from) to--;
                    items.insert(to, items.removeAt(from));
                  });
                  saveOrder();
                },
                children: [for (final item in items) tile(item)],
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
    if (file.path.toLowerCase().endsWith('.xlsx')) {
      return SheetScreen(file: file);
    }
    if (_isImage(file.path)) {
      return Scaffold(
        appBar: AppBar(title: Text(file.uri.pathSegments.last)),
        body: InteractiveViewer(
            maxScale: 6, child: Center(child: Image.file(file))),
      );
    }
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
