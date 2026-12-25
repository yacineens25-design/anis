import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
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
                      title: Text(nameOf(file)),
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
    return Scaffold(
      appBar: AppBar(title: Text(file.uri.pathSegments.last)),
      body: file.path.toLowerCase().endsWith('.pdf')
          ? PDFView(filePath: file.path)
          : FutureBuilder<List<String>>(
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
