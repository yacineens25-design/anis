import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:share_plus/share_plus.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() => runApp(const YassineApp());

const navy = Color(0xFF071B49);
const gold = Color(0xFFF2C85C);

class YassineApp extends StatelessWidget {
  const YassineApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ياسين خنيش',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: navy),
        scaffoldBackgroundColor: const Color(0xFFF4F6FA),
        appBarTheme: const AppBarTheme(
          backgroundColor: navy, foregroundColor: Colors.white,
          centerTitle: true,
        ),
      ),
      home: const ExcelHome(),
    );
  }
}

class ExcelHome extends StatefulWidget {
  const ExcelHome({super.key});
  @override
  State<ExcelHome> createState() => _ExcelHomeState();
}

class _ExcelHomeState extends State<ExcelHome> {
  final stt.SpeechToText speech = stt.SpeechToText();
  final FlutterTts tts = FlutterTts();

  Excel? workbook;
  String? fileName;
  String? activeSheet;
  List<String> sheetNames = [];
  List<List<String>> rows = [];
  int selectedRow = 1;
  int selectedCol = 1;
  int nameColumn = 0;
  int targetColumn = 1;
  bool autoMove = true;
  bool verticalMove = true;
  bool listening = false;
  String recognized = '';
  String language = 'ar';
  String status = 'استورد ملف Excel للبدء';

  List<String> get headers =>
      rows.isNotEmpty ? rows.first : <String>[];

  String cell(int r, int c) =>
      r < rows.length && c < rows[r].length ? rows[r][c] : '';

  Future<void> importExcel() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
      withData: true,
    );
    if (result == null || result.files.single.bytes == null) return;
    try {
      final bytes = result.files.single.bytes!;
      final book = Excel.decodeBytes(bytes);
      final names = book.tables.keys.toList();
      if (names.isEmpty) throw Exception('لا توجد أوراق عمل في الملف');
      setState(() {
        workbook = book;
        fileName = result.files.single.name;
        sheetNames = names;
        activeSheet = names.first;
        _loadSheet(names.first);
        status = 'تم استيراد الملف بنجاح';
      });
    } catch (e) {
      _message('تعذر فتح الملف: $e');
    }
  }

  void _loadSheet(String name) {
    final table = workbook?.tables[name];
    if (table == null) return;
    rows = table.rows.map((row) =>
      row.map((v) => v?.value?.toString() ?? '').toList()
    ).toList();
    final width = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    for (final row in rows) {
      while (row.length < width) { row.add(''); }
    }
    selectedRow = rows.length > 1 ? 1 : 0;
    selectedCol = rows.isNotEmpty && rows.first.length > 1 ? 1 : 0;
    targetColumn = selectedCol;
  }

  Future<void> chooseSheet(String name) async {
    if (workbook == null) return;
    setState(() {
      activeSheet = name;
      _loadSheet(name);
      status = 'الورقة الحالية: $name';
    });
  }

  Future<void> speakStudentName() async {
    if (rows.isEmpty || selectedRow >= rows.length) return;
    final name = cell(selectedRow, nameColumn);
    if (name.trim().isEmpty) {
      _message('لا يوجد اسم في عمود الأسماء لهذا الصف');
      return;
    }
    await tts.setLanguage(language == 'ar' ? 'ar-SA' : 'fr-FR');
    await tts.speak(name);
  }

  Future<void> startListening() async {
    final available = await speech.initialize(
      onStatus: (s) => setState(() => listening = s == 'listening'),
      onError: (e) => setState(() {
        listening = false;
        status = 'تعذر التعرف على الصوت: ${e.errorMsg}';
      }),
    );
    if (!available) {
      _message('التعرف الصوتي غير متاح. تحقق من صلاحية الميكروفون.');
      return;
    }
    setState(() { recognized = ''; listening = true; });
    await speech.listen(
      localeId: language == 'ar' ? 'ar_SA' : 'fr_FR',
      onResult: (result) => setState(() {
        recognized = result.recognizedWords;
      }),
    );
  }

  void stopListening() {
    speech.stop();
    setState(() => listening = false);
  }

  String normalizeNumber(String input) {
    var s = input.trim().replaceAll(',', '.').replaceAll('٫', '.');
    // Convert common Arabic-Indic digits to Western digits.
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    for (var i = 0; i < arabic.length; i++) {
      s = s.replaceAll(arabic[i], '$i');
    }
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    for (var i = 0; i < persian.length; i++) {
      s = s.replaceAll(persian[i], '$i');
    }
    // Numeric strings remain numeric; spoken number words require confirmation
    // and a dedicated number parser before they can be converted safely.
    return s;
  }

  bool get recognizedIsNumeric =>
      double.tryParse(normalizeNumber(recognized)) != null;

  void applyRecognized() {
    if (rows.isEmpty || recognized.trim().isEmpty) return;
    final value = normalizeNumber(recognized);
    final numeric = double.tryParse(value);
    if (numeric == null) {
      _message('لم أتعرف على قيمة رقمية مؤكدة. راجع النص أو أدخل الرقم بالأرقام قبل الحفظ.');
      return;
    }
    setState(() {
      while (rows[selectedRow].length <= targetColumn) {
        rows[selectedRow].add('');
      }
      rows[selectedRow][targetColumn] = value;
      recognized = '';
      if (autoMove) _moveNext();
      status = 'تم تسجيل القيمة الرقمية';
    });
  }

  void _moveNext() {
    if (verticalMove) {
      selectedRow = selectedRow + 1 < rows.length ? selectedRow + 1 : selectedRow;
    } else {
      final maxCols = rows.isEmpty ? 0 : rows.first.length;
      selectedCol = selectedCol + 1 < maxCols ? selectedCol + 1 : selectedCol;
      targetColumn = selectedCol;
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> exportExcel() async {
    if (workbook == null || activeSheet == null) {
      _message('استورد ملفاً أولاً');
      return;
    }
    try {
      final table = workbook!.tables[activeSheet!]!;
      for (var r = 0; r < rows.length; r++) {
        for (var c = 0; c < rows[r].length; c++) {
          final value = rows[r][c];
          final number = double.tryParse(value);
          table.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r))
            .value = number == null ? TextCellValue(value) : DoubleCellValue(number);
        }
      }
      final encoded = workbook!.encode();
      if (encoded == null) throw Exception('فشل إنشاء ملف Excel');
      final dir = await Directory.systemTemp.createTemp('yassine_excel_');
      final path = '${dir.path}/filled_${fileName ?? "workbook.xlsx"}';
      await File(path).writeAsBytes(encoded);
      await Share.shareXFiles([XFile(path)], text: 'ملف Excel بعد التعبئة');
      setState(() => status = 'تم تجهيز الملف للتصدير');
    } catch (e) {
      _message('تعذر تصدير الملف: $e');
    }
  }

  @override
  void dispose() {
    speech.stop();
    tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final student = rows.isNotEmpty && selectedRow < rows.length
        ? cell(selectedRow, nameColumn) : '—';
    return Scaffold(
      appBar: AppBar(
        title: const Column(children: [
          Text('ياسين خنيش', style: TextStyle(fontWeight: FontWeight.bold)),
          Text('YASSINE KHENNICHE', style: TextStyle(fontSize: 10, color: gold)),
        ]),
        actions: [
          IconButton(onPressed: importExcel, icon: const Icon(Icons.file_open)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: navy, borderRadius: BorderRadius.circular(20)),
            child: const Column(children: [
              Icon(Icons.school, color: gold, size: 38),
              SizedBox(height: 8),
              Text('مساعد التعبئة الصوتية لملفات Excel',
                style: TextStyle(color: Colors.white, fontSize: 17,
                  fontWeight: FontWeight.bold)),
              Text('المدرسة العليا للأساتذة',
                style: TextStyle(color: gold, fontSize: 12)),
            ]),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: importExcel,
            icon: const Icon(Icons.upload_file),
            label: const Text('استيراد ملف Excel'),
          ),
          if (workbook != null) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: activeSheet,
              decoration: const InputDecoration(
                labelText: 'اختر ورقة العمل', border: OutlineInputBorder()),
              items: sheetNames.map((s) =>
                DropdownMenuItem(value: s, child: Text(s))).toList(),
              onChanged: (v) { if (v != null) chooseSheet(v); },
            ),
            const SizedBox(height: 12),
            Card(child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('التلميذ الحالي', style: TextStyle(color: navy)),
                Text(student, style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.bold)),
                OutlinedButton.icon(
                  onPressed: speakStudentName,
                  icon: const Icon(Icons.volume_up),
                  label: const Text('نطق اسم التلميذ'),
                ),
                Row(children: [
                  Expanded(child: DropdownButtonFormField<int>(
                    value: nameColumn,
                    decoration: const InputDecoration(labelText: 'عمود الاسم'),
                    items: List.generate(headers.length, (i) =>
                      DropdownMenuItem(value: i, child: Text(
                        headers[i].isEmpty ? 'عمود ${i + 1}' : headers[i],
                        overflow: TextOverflow.ellipsis))),
                    onChanged: (v) => setState(() => nameColumn = v ?? 0),
                  )),
                  const SizedBox(width: 10),
                  Expanded(child: DropdownButtonFormField<int>(
                    value: targetColumn.clamp(0, (headers.length - 1).clamp(0, 999)),
                    decoration: const InputDecoration(labelText: 'الخانة المستهدفة'),
                    items: List.generate(headers.length, (i) =>
                      DropdownMenuItem(value: i, child: Text(
                        headers[i].isEmpty ? 'عمود ${i + 1}' : headers[i],
                        overflow: TextOverflow.ellipsis))),
                    onChanged: (v) => setState(() => targetColumn = v ?? 0),
                  )),
                ]),
              ]),
            )),
            const SizedBox(height: 8),
            Card(child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('إعدادات التعبئة', style: TextStyle(
                  fontWeight: FontWeight.bold, color: navy)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('التنقل الآلي بعد الاعتماد'),
                  value: autoMove,
                  onChanged: (v) => setState(() => autoMove = v)),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('عمودي')),
                    ButtonSegment(value: false, label: Text('أفقي')),
                  ],
                  selected: {verticalMove},
                  onSelectionChanged: (v) => setState(() => verticalMove = v.first),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ar', label: Text('العربية')),
                    ButtonSegment(value: 'fr', label: Text('Français')),
                  ],
                  selected: {language},
                  onSelectionChanged: (v) => setState(() => language = v.first),
                ),
              ]),
            )),
            const SizedBox(height: 8),
            Card(child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(children: [
                const Text('التعبئة الصوتية', style: TextStyle(
                  fontWeight: FontWeight.bold, color: navy)),
                const SizedBox(height: 8),
                Text(recognized.isEmpty ? 'اضغط على الميكروفون وقل القيمة' : recognized,
                  style: const TextStyle(fontSize: 20)),
                if (recognized.isNotEmpty)
                  Text(recognizedIsNumeric
                    ? 'القيمة الرقمية: ${normalizeNumber(recognized)}'
                    : 'راجع القيمة: لم يتم تأكيد أنها رقم مكتوب بالأرقام',
                    style: TextStyle(color: recognizedIsNumeric
                      ? Colors.green : Colors.deepOrange)),
                Row(children: [
                  Expanded(child: FilledButton.icon(
                    onPressed: listening ? stopListening : startListening,
                    icon: Icon(listening ? Icons.stop : Icons.mic),
                    label: Text(listening ? 'إيقاف' : 'ابدأ الاستماع'))),
                  const SizedBox(width: 8),
                  Expanded(child: OutlinedButton.icon(
                    onPressed: applyRecognized,
                    icon: const Icon(Icons.check),
                    label: const Text('اعتماد القيمة'))),
                ]),
              ]),
            )),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => setState(() {}),
              icon: const Icon(Icons.table_view),
              label: const Text('عرض جدول Excel'),
            ),
            if (rows.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: List.generate(rows.first.length, (c) =>
                    DataColumn(label: Text(headers[c].isEmpty ? 'عمود ${c+1}' : headers[c]))),
                  rows: List.generate(rows.length > 30 ? 30 : rows.length, (r) =>
                    DataRow(
                      selected: r == selectedRow,
                      onSelectChanged: (_) => setState(() {
                        selectedRow = r;
                        selectedCol = 0;
                      }),
                      cells: List.generate(rows[r].length, (c) =>
                        DataCell(
                          Text(rows[r][c], overflow: TextOverflow.ellipsis),
                          onTap: () => setState(() {
                            selectedRow = r;
                            selectedCol = c;
                            targetColumn = c;
                          }),
                        )),
                    )),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: exportExcel,
              icon: const Icon(Icons.download),
              label: const Text('تصدير ملف Excel بعد التعبئة'),
              style: FilledButton.styleFrom(backgroundColor: navy),
            ),
          ],
          const SizedBox(height: 12),
          Text(status, textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.black54)),
        ],
      ),
    );
  }
}
