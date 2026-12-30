import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;
import 'package:flutter/material.dart';
import 'package:xml/xml.dart' as x;

// Edits the text of paragraphs and table cells; everything else is kept.
class WordEditScreen extends StatefulWidget {
  const WordEditScreen({super.key, required this.file});
  final File file;
  @override
  State<WordEditScreen> createState() => _WordEditState();
}

class _WordEditState extends State<WordEditScreen> {
  zip.Archive? archive;
  x.XmlDocument? doc;
  List<x.XmlElement> paragraphs = [];
  String error = '';
  bool changed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  static Iterable<x.XmlElement> all(x.XmlNode node, String name) => node
      .descendants
      .whereType<x.XmlElement>()
      .where((e) => e.name.local == name);

  // Text pieces of this paragraph only (not of a text box inside it).
  List<x.XmlElement> pieces(x.XmlElement p) => all(p, 't')
      .where((t) =>
          t.ancestors
              .whereType<x.XmlElement>()
              .firstWhere((a) => a.name.local == 'p') ==
          p)
      .toList();

  String textOf(x.XmlElement p) => pieces(p).map((t) => t.innerText).join();

  Future<void> load() async {
    try {
      final data =
          zip.ZipDecoder().decodeBytes(await widget.file.readAsBytes());
      final xml = x.XmlDocument.parse(utf8
          .decode(data.findFile('word/document.xml')!.content as List<int>));
      final list = all(xml, 'p')
          .where((p) =>
              textOf(p).trim().isNotEmpty ||
              p.parentElement?.name.local == 'tc')
          .toList();
      if (!mounted) return;
      setState(() {
        archive = data;
        doc = xml;
        paragraphs = list;
      });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> edit(x.XmlElement p) async {
    final old = textOf(p);
    var value = old;
    final result = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        content: TextFormField(
            initialValue: old,
            autofocus: true,
            minLines: 1,
            maxLines: 8,
            onChanged: (v) => value = v),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(d, value),
              child: const Text('تم')),
        ],
      ),
    );
    if (result == null || result == old || !mounted) return;
    setState(() {
      changed = true;
      final texts = pieces(p);
      x.XmlElement first;
      if (texts.isEmpty) {
        // An empty cell: a new run with the paragraph's own letter style.
        final prefix = p.name.prefix;
        first = x.XmlElement(x.XmlName('t', prefix));
        final run = x.XmlElement(x.XmlName('r', prefix));
        final style = all(p, 'rPr').firstOrNull;
        if (style != null) run.children.add(style.copy());
        run.children.add(first);
        p.children.add(run);
      } else {
        first = texts.first;
        for (final other in texts.skip(1)) {
          other.innerText = '';
        }
      }
      first.innerText = result;
      first.setAttribute('xml:space', 'preserve');
    });
  }

  // The original stays untouched: changes go to a copy.
  Future<void> save() async {
    final data = utf8.encode(doc!.toXmlString());
    archive!.addFile(
        zip.ArchiveFile('word/document.xml', data.length, data));
    final path = widget.file.path;
    final base = path.substring(0, path.length - '.docx'.length);
    final target = base.endsWith(' - معدل') ? path : '$base - معدل.docx';
    await File(target)
        .writeAsBytes(zip.ZipEncoder().encode(archive!)!, flush: true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تم الحفظ: ${target.split('/').last}')));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('تعديل النص'), actions: [
          IconButton(
              icon: const Icon(Icons.save),
              onPressed: changed ? save : null),
        ]),
        body: error.isNotEmpty
            ? Center(child: Text('تعذر فتح الملف:\n$error'))
            : ListView.separated(
                itemCount: paragraphs.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final p = paragraphs[i];
                  final inTable = p.parentElement?.name.local == 'tc';
                  final text = textOf(p);
                  return ListTile(
                    leading: Icon(inTable ? Icons.grid_on : Icons.notes),
                    title: Text(text.isEmpty ? '(خانة فارغة)' : text),
                    onTap: () => edit(p),
                  );
                },
              ),
      ),
    );
  }
}
