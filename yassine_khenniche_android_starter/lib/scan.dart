import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart' hide Border, BorderStyle;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'main.dart' show patchXlsx;

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  List<int>? original;
  String fileName = '', sheet = '', key = '', model = 'gemini-3.8-flash';
  List<List<String>> before = [], rows = [];
  bool busy = false;

  @override
  void initState() {
    super.initState();
    loadKey();
  }

  Future<File> keyFile() async =>
      File('${(await getApplicationDocumentsDirectory()).path}/gemini.json');

  Future<void> loadKey() async {
    try {
      final data = jsonDecode(await (await keyFile()).readAsString()) as Map;
      if (!mounted) return;
      setState(() {
        key = '${data['key']}';
        model = '${data['model']}';
      });
    } catch (_) {}
  }

  void say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> settings() async {
    var newKey = key, newModel = model;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('إعداد الذكاء الاصطناعي'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('أنشئ مفتاحا من aistudio.google.com ثم الصقه هنا. '
                'الصور ترسل إلى Google، وفي الخطة المجانية قد تستعملها '
                'لتحسين خدماتها.'),
            TextFormField(
                initialValue: key,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'API key'),
                onChanged: (v) => newKey = v.trim()),
            TextFormField(
                initialValue: model,
                decoration: const InputDecoration(labelText: 'Model'),
                onChanged: (v) => newModel = v.trim()),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      key = newKey;
      model = newModel;
    });
    await (await keyFile())
        .writeAsString(jsonEncode({'key': key, 'model': model}), flush: true);
  }

  Future<void> importExcel() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
      final bytes = picked?.files.single.bytes;
      if (bytes == null) return;
      final book = Excel.decodeBytes(bytes);
      final name = book.tables.keys.first;
      final read = book.tables[name]!.rows
          .map((r) => r.map((c) => c?.value?.toString() ?? '').toList())
          .toList();
      final width =
          read.fold<int>(0, (m, r) => r.length > m ? r.length : m);
      for (final r in read) {
        while (r.length < width) {
          r.add('');
        }
      }
      if (!mounted) return;
      setState(() {
        original = bytes;
        fileName = picked!.files.single.name;
        sheet = name;
        rows = read;
        before = [for (final r in read) List<String>.from(r)];
      });
    } catch (e) {
      say('تعذر فتح الملف: $e');
    }
  }

  Future<List<dynamic>> readImage(List<int> image, String mime) async {
    final prompt = 'This is the current spreadsheet as a JSON array of rows '
        '(indices start at 0): ${jsonEncode(rows)}\n'
        'The photo holds handwritten data. Match it to the right rows '
        '(by student name when present) and columns (by header). '
        'Reply only with a JSON array of {"row":int,"col":int,"value":string} '
        'for cells to fill. Skip anything you cannot read with confidence. '
        'Write numbers with western digits.';
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent'));
      request.headers.set('x-goog-api-key', key);
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode({
        'contents': [
          {
            'parts': [
              {'text': prompt},
              {
                'inlineData': {'mimeType': mime, 'data': base64Encode(image)}
              },
            ]
          }
        ],
        'generationConfig': {'responseMimeType': 'application/json'},
      })));
      final response =
          await request.close().timeout(const Duration(seconds: 90));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw Exception('${response.statusCode}: '
            '${(jsonDecode(body) as Map)['error']?['message']}');
      }
      final parts =
          (jsonDecode(body) as Map)['candidates'][0]['content']['parts'] as List;
      final text = parts
          .where((p) => p['thought'] != true)
          .map((p) => p['text'] ?? '')
          .join();
      return jsonDecode(text) as List;
    } finally {
      client.close();
    }
  }

  // The result is shown for checking before anything is written.
  Future<bool> review(List<Map<String, dynamic>> changes) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (d) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('راجع القيم (امسح القيمة لتجاهلها)'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(shrinkWrap: true, children: [
              for (final c in changes)
                TextFormField(
                  initialValue: c['value'] as String,
                  decoration: InputDecoration(
                      labelText:
                          '${rows[c['row']].join(' ').trim()} ← ${rows[0][c['col']]}'),
                  onChanged: (v) => c['value'] = v,
                ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.pop(d, true),
                child: const Text('اعتماد')),
          ],
        ),
      ),
    );
    return ok == true;
  }

  Future<void> scan(ImageSource source) async {
    if (key.isEmpty) return settings();
    try {
      final photo = await ImagePicker()
          .pickImage(source: source, imageQuality: 85, maxWidth: 2000);
      if (photo == null || !mounted) return;
      setState(() => busy = true);
      final mime =
          photo.path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
      final answer = await readImage(await photo.readAsBytes(), mime);
      final changes = <Map<String, dynamic>>[];
      for (final item in answer) {
        final r = item['row'], c = item['col'];
        if (r is int && c is int && r >= 0 && r < rows.length &&
            c >= 0 && c < rows[r].length) {
          changes.add({'row': r, 'col': c, 'value': '${item['value']}'});
        }
      }
      if (!mounted) return;
      if (changes.isEmpty) return say('لم تتم قراءة أي قيمة من الصورة');
      if (await review(changes) && mounted) {
        setState(() {
          for (final c in changes) {
            final value = (c['value'] as String).trim();
            if (value.isNotEmpty) rows[c['row']][c['col']] = value;
          }
        });
      }
    } catch (e) {
      say('تعذرت القراءة: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  // Keeps a copy in "my saved files" and opens the share sheet.
  Future<void> export() async {
    try {
      final bytes = patchXlsx(original!, {sheet: before}, {sheet: rows});
      final dir = await Directory(
              '${(await getApplicationDocumentsDirectory()).path}/files')
          .create(recursive: true);
      final file = File(
          '${dir.path}/scan_${DateTime.now().millisecondsSinceEpoch}_$fileName');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles([XFile(file.path)]);
    } catch (e) {
      say('تعذر التصدير: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('المسح الضوئي'), actions: [
          IconButton(icon: const Icon(Icons.key), onPressed: settings),
        ]),
        body: Column(children: [
          if (busy) const LinearProgressIndicator(),
          Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
            FilledButton.icon(
                onPressed: busy ? null : importExcel,
                icon: const Icon(Icons.upload_file),
                label: const Text('استيراد جدول')),
            if (original != null) ...[
              OutlinedButton.icon(
                  onPressed: busy ? null : () => scan(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera),
                  label: const Text('تصوير')),
              OutlinedButton.icon(
                  onPressed: busy ? null : () => scan(ImageSource.gallery),
                  icon: const Icon(Icons.photo),
                  label: const Text('من المعرض')),
              OutlinedButton.icon(
                  onPressed: busy ? null : export,
                  icon: const Icon(Icons.share),
                  label: const Text('تصدير')),
            ],
          ]),
          Expanded(
            child: rows.isEmpty
                ? const Center(child: Text('استورد جدول Excel أولا'))
                : SingleChildScrollView(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: [
                          for (final h in rows.first) DataColumn(label: Text(h)),
                        ],
                        rows: [
                          for (final r in rows.skip(1))
                            DataRow(cells: [for (final v in r) DataCell(Text(v))]),
                        ],
                      ),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}
