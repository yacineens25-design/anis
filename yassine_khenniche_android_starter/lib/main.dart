import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:excel/excel.dart';
import 'package:xml/xml.dart' as x;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

final ValueNotifier<bool> darkMode = ValueNotifier<bool>(false);

Future<File> _darkFile() async =>
    File('${(await getApplicationDocumentsDirectory()).path}/dark_mode.txt');

Future<void> setDarkMode(bool value) async {
  darkMode.value = value;
  await (await _darkFile()).writeAsString('$value');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    darkMode.value = await (await _darkFile()).readAsString() == 'true';
  } catch (_) {}
  runApp(const YassineApp());
}

const navy = Color(0xFF071B49);
const gold = Color(0xFFF2C85C);

// Turns a spoken number into digits. Any other text is returned unchanged.
String _plain(String w) => w
    .toLowerCase()
    .replaceAll(RegExp('[\u064B-\u0652\u0640]'), '')
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll('ئ', 'ي');

final Map<String, int> _numbers = () {
  const groups = <int, String>{
    0: 'صفر zero zéro',
    1: 'واحد واحده احد احدي one un une',
    2: 'اثنان اثنين اثنتان اثنتين اثنا اثني اتنين زوج two deux',
    3: 'ثلاثه ثلاث تلاته three trois',
    4: 'اربعه اربع four quatre',
    5: 'خمسه خمس five cinq',
    6: 'سته ست six',
    7: 'سبعه سبع seven sept',
    8: 'ثمانيه ثماني ثمان تمنيه eight huit',
    9: 'تسعه تسع nine neuf',
    10: 'عشره عشر ten dix',
    11: 'eleven onze احدعشر',
    12: 'twelve douze اثناعشر',
    13: 'thirteen treize',
    14: 'fourteen quatorze',
    15: 'fifteen quinze',
    16: 'sixteen seize',
    17: 'seventeen',
    18: 'eighteen',
    19: 'nineteen',
    20: 'عشرون عشرين twenty vingt vingts',
    30: 'ثلاثون ثلاثين thirty trente',
    40: 'اربعون اربعين forty quarante',
    50: 'خمسون خمسين fifty cinquante',
    60: 'ستون ستين sixty soixante',
    70: 'سبعون سبعين seventy septante',
    80: 'ثمانون ثمانين eighty',
    90: 'تسعون تسعين ninety nonante',
    100: 'ميه مايه hundred cent cents',
    200: 'ميتان ميتين مايتان مايتين',
    1000: 'الف thousand mille',
    2000: 'الفان الفين',
  };
  final map = <String, int>{};
  groups.forEach((value, words) {
    for (final w in words.split(' ')) {
      map[_plain(w)] = value;
    }
  });
  const units = ['ثلاث', 'اربع', 'خمس', 'ست', 'سبع', 'ثمان', 'تسع', 'ثماني'];
  const values = [3, 4, 5, 6, 7, 8, 9, 8];
  for (var i = 0; i < units.length; i++) {
    for (final end in ['ميه', 'مايه']) {
      map['${units[i]}$end'] = values[i] * 100;
    }
  }
  return map;
}();

int? _wholeNumber(List<String> words) {
  var total = 0, current = 0, last = 0;
  var found = false;
  for (var w in words) {
    if (w == 'و' || w == 'et' || w == 'and') continue;
    if (!_numbers.containsKey(w) && w.startsWith('و')) w = w.substring(1);
    final v = _numbers[w] ?? int.tryParse(w);
    if (v == null) return null;
    found = true;
    if (v == 100 && last >= 2 && last <= 9) {
      current += last * 99;
    } else if (v == 20 && last == 4) {
      current += 76;
    } else if (v == 1000) {
      total += (current == 0 ? 1 : current) * 1000;
      current = 0;
    } else {
      current += v;
    }
    last = v;
  }
  return found ? total + current : null;
}

String wordsToDigits(String input) {
  var text = _plain(input.trim()).replaceAll('-', ' ');
  for (var i = 0; i < 10; i++) {
    text = text.replaceAll('٠١٢٣٤٥٦٧٨٩'[i], '$i');
  }
  var half = false;
  final halfEnd = RegExp(r'\s+(و\s*نصف|et demie?|and a half)$');
  if (halfEnd.hasMatch(text)) {
    half = true;
    text = text.replaceFirst(halfEnd, '');
  }
  final parts = text.split(RegExp(r'\s+(?:فاصل|فاصله|virgule|point|comma)\s+'));
  if (parts.length > 2) return input;
  final whole = _wholeNumber(parts[0].split(RegExp(r'\s+')));
  if (whole == null) return input;
  if (parts.length == 1) return half ? '$whole.5' : '$whole';
  if (half) return input;
  final words = parts[1].split(RegExp(r'\s+'));
  var zeros = '';
  while (words.length > 1 && (_numbers[words.first] == 0 || words.first == '0')) {
    zeros += '0';
    words.removeAt(0);
  }
  if (words.length == 1 && RegExp(r'^\d+$').hasMatch(words.first)) {
    return '$whole.$zeros${words.first}';
  }
  final fraction = _wholeNumber(words);
  return fraction == null ? input : '$whole.$zeros$fraction';
}

// Shows only the first two words of a long text.
String shortText(String text) {
  final words = text.trim().split(RegExp(r'\s+'));
  return words.length <= 2 ? text : '${words[0]} ${words[1]} ...';
}

// Writes only the changed cells into the original xlsx, so that direction,
// styles, merged cells, widths and formulas stay as they were.
List<int> patchXlsx(List<int> original,
    Map<String, List<List<String>>> before, Map<String, List<List<String>>> after) {
  final archive = zip.ZipDecoder().decodeBytes(original);
  x.XmlDocument read(String path) => x.XmlDocument.parse(
      utf8.decode(archive.findFile(path)!.content as List<int>));
  void write(String path, x.XmlDocument doc) {
    final data = utf8.encode(doc.toXmlString());
    archive.addFile(zip.ArchiveFile(path, data.length, data));
  }
  Iterable<x.XmlElement> named(x.XmlNode node, String name) =>
      node.descendants.whereType<x.XmlElement>().where((e) => e.name.local == name);

  final book = read('xl/workbook.xml');
  final rels = read('xl/_rels/workbook.xml.rels');
  for (final name in after.keys) {
    final old = before[name]!, now = after[name]!;
    final changes = <List<int>>[];
    for (var r = 0; r < now.length; r++) {
      for (var c = 0; c < now[r].length; c++) {
        final previous = r < old.length && c < old[r].length ? old[r][c] : '';
        if (now[r][c] != previous) changes.add([r, c]);
      }
    }
    if (changes.isEmpty) continue;

    final sheet = named(book, 'sheet').firstWhere((e) => e.getAttribute('name') == name);
    final id = sheet.attributes.firstWhere((a) => a.name.local == 'id').value;
    final target = named(rels, 'Relationship')
        .firstWhere((e) => e.getAttribute('Id') == id)
        .getAttribute('Target')!;
    final path = target.startsWith('/') ? target.substring(1) : 'xl/$target';
    final doc = read(path);
    final data = named(doc, 'sheetData').first;
    x.XmlName tag(String local) => x.XmlName(local, data.name.prefix);

    for (final change in changes) {
      final r = change[0], c = change[1];
      var letters = '';
      for (var n = c + 1; n > 0; n = (n - 1) ~/ 26) {
        letters = String.fromCharCode(65 + (n - 1) % 26) + letters;
      }
      final ref = '$letters${r + 1}';

      var row = data.childElements
          .where((e) => e.getAttribute('r') == '${r + 1}').firstOrNull;
      if (row == null) {
        row = x.XmlElement(tag('row'), [x.XmlAttribute(x.XmlName('r'), '${r + 1}')]);
        final next = data.childElements
            .where((e) => int.parse(e.getAttribute('r')!) > r + 1).firstOrNull;
        data.children.insert(
            next == null ? data.children.length : data.children.indexOf(next), row);
      }

      var cellNode = row.childElements
          .where((e) => e.getAttribute('r') == ref).firstOrNull;
      if (cellNode == null) {
        cellNode = x.XmlElement(tag('c'), [x.XmlAttribute(x.XmlName('r'), ref)]);
        int column(x.XmlElement e) => e.getAttribute('r')!
            .replaceAll(RegExp(r'\d'), '')
            .codeUnits.fold(0, (n, u) => n * 26 + u - 64);
        final next = row.childElements.where((e) => column(e) > c + 1).firstOrNull;
        row.children.insert(
            next == null ? row.children.length : row.children.indexOf(next), cellNode);
      }

      // The style attribute "s" is kept.
      cellNode.children.clear();
      cellNode.removeAttribute('t');
      final value = now[r][c];
      if (value.isEmpty) continue;
      if (value.length <= 15 && RegExp(r'^-?(0|[1-9]\d*)(\.\d+)?$').hasMatch(value)) {
        cellNode.children.add(x.XmlElement(tag('v'), [], [x.XmlText(value)]));
      } else {
        cellNode.setAttribute('t', 'inlineStr');
        cellNode.children.add(x.XmlElement(tag('is'), [], [
          x.XmlElement(tag('t'),
              [x.XmlAttribute(x.XmlName('space', 'xml'), 'preserve')],
              [x.XmlText(value)]),
        ]));
      }
    }
    write(path, doc);
  }
  // Ask Excel to recalculate formulas when the file is opened.
  final calc = named(book, 'calcPr').firstOrNull;
  if (calc != null) {
    calc.setAttribute('fullCalcOnLoad', '1');
    write('xl/workbook.xml', book);
  }
  return zip.ZipEncoder().encode(archive)!;
}

class YassineApp extends StatelessWidget {
  const YassineApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: darkMode,
      builder: (context, dark, _) => MaterialApp(
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: navy, brightness: Brightness.dark),
        appBarTheme: const AppBarTheme(
          backgroundColor: navy, foregroundColor: Colors.white,
          centerTitle: true,
        ),
      ),
      debugShowCheckedModeBanner: false,
      title: 'YACINE KHENNICHE',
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
    ));
  }
}

class ExcelHome extends StatefulWidget {
  const ExcelHome({super.key});
  @override
  State<ExcelHome> createState() => _ExcelHomeState();
}

class _ExcelHomeState extends State<ExcelHome> {
  final stt.SpeechToText speech = stt.SpeechToText();

  Excel? workbook;
  List<int>? originalBytes;
  final Map<String, List<List<String>>> sheetRows = {};
  final Map<String, List<List<String>>> originalRows = {};
  String? fileName;
  String? activeSheet;
  List<String> sheetNames = [];
  List<List<String>> rows = [];
  int selectedRow = 1;
  int startRow = 1;
  int tapCount = 0;
  String tappedCell = '';
  Timer? tapTimer;
  int selectedCol = 1;
  int nameColumn = 0;
  int targetColumn = 1;
  bool verticalMove = true;
  bool listening = false;
  bool showTable = true;
  int? nameColumn2;
  int tableFingers = 0;
  final GlobalKey tableKey = GlobalKey();
  final GlobalKey viewKey = GlobalKey();
  final TransformationController tableZoom = TransformationController();
  String recognized = '';
  String language = 'ar';
  String status = 'استورد ملف Excel للبدء';
  final TextEditingController manualController = TextEditingController();

  String tx(String ar, String en) => language == 'en' ? en : ar;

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
        originalBytes = bytes;
        sheetRows.clear();
        originalRows.clear();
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
    final saved = sheetRows[name];
    if (saved != null) {
      rows = saved;
    } else {
      rows = table.rows.map((row) =>
        row.map((v) => v?.value?.toString() ?? '').toList()
      ).toList();
      final width = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
      for (final row in rows) {
        while (row.length < width) { row.add(''); }
      }
      sheetRows[name] = rows;
      originalRows[name] = rows.map((row) => List<String>.from(row)).toList();
    }
    selectedRow = rows.length > 1 ? 1 : 0;
    startRow = selectedRow;
    selectedCol = rows.isNotEmpty && rows.first.length > 1 ? 1 : 0;
    targetColumn = selectedCol;
    showTableStart();
  }

  // Scrolls so the first column (on the right) is visible.
  void showTableStart() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final table = tableKey.currentContext?.size;
      final view = viewKey.currentContext?.size;
      if (table == null || view == null) return;
      final dx = table.width > view.width ? view.width - table.width : 0.0;
      tableZoom.value = Matrix4.identity()..translate(dx);
    });
  }

  Color get accent => darkMode.value ? gold : navy;

  void openSettings() {
    Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(tx('الإعدادات', 'Settings'))),
        body: ValueListenableBuilder<bool>(
          valueListenable: darkMode,
          builder: (context, dark, _) => StatefulBuilder(
            builder: (context, refresh) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.dark_mode),
                  title: Text(tx('الوضع المظلم', 'Dark mode')),
                  value: dark,
                  onChanged: setDarkMode,
                ),
                const Divider(),
                Text(tx('إعدادات التعبئة', 'Entry settings')),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: true, label: Text(tx('عمودي', 'Down'))),
                    ButtonSegment(value: false, label: Text(tx('أفقي', 'Across'))),
                  ],
                  selected: {verticalMove},
                  onSelectionChanged: (v) {
                    setState(() => verticalMove = v.first);
                    refresh(() {});
                  },
                ),
                const Divider(height: 32),
                Text(tx('اللغة', 'Language')),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ar', label: Text('العربية')),
                    ButtonSegment(value: 'fr', label: Text('Français')),
                    ButtonSegment(value: 'en', label: Text('English')),
                  ],
                  selected: {language},
                  onSelectionChanged: (v) {
                    setState(() => language = v.first);
                    refresh(() {});
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> chooseSheet(String name) async {
    if (workbook == null) return;
    setState(() {
      activeSheet = name;
      _loadSheet(name);
      status = 'الورقة الحالية: $name';
    });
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
      localeId: language == 'ar' ? 'ar_DZ' : language == 'en' ? 'en_US' : 'fr_FR',
      pauseFor: const Duration(seconds: 2),
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        listenMode: stt.ListenMode.confirmation,
      ),
      onResult: (result) => setState(() {
        // Prefer the first guess that reads as a number.
        var best = wordsToDigits(result.recognizedWords);
        if (double.tryParse(best) == null) {
          for (final guess in result.alternates) {
            final value = wordsToDigits(guess.recognizedWords);
            if (double.tryParse(value) != null) {
              best = value;
              break;
            }
          }
        }
        recognized = best;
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
    final value = recognized.trim();
    if (rows.isEmpty || value.isEmpty) return;
    _saveValue(value);
    setState(() {
      recognized = '';
      manualController.clear();
      _moveNext();
      status = tx('تم تسجيل القيمة', 'Value saved');
    });
  }

  void applyManual() {
    final value = manualController.text.trim();
    if (rows.isEmpty || value.isEmpty) return;
    _saveValue(value);
    setState(() {
      manualController.clear();
      _moveNext();
      status = tx('تم تسجيل النص يدوياً', 'Text entered manually');
    });
  }

  void _saveValue(String value) {
    while (rows[selectedRow].length <= targetColumn) {
      rows[selectedRow].add('');
    }
    rows[selectedRow][targetColumn] = value;
  }

  void _moveNext() {
    if (verticalMove) {
      var lastRow = rows.length - 1;
      while (lastRow > 0 &&
          (cell(lastRow, nameColumn).trim().isEmpty ||
              (nameColumn2 != null && cell(lastRow, nameColumn2!).trim().isEmpty))) {
        lastRow--;
      }
      if (selectedRow < lastRow) {
        selectedRow++;
        return;
      }
      var next = targetColumn + 1;
      while (next == nameColumn || next == nameColumn2) {
        next++;
      }
      if (next < rows.first.length) {
        targetColumn = next;
        selectedCol = next;
        selectedRow = startRow < rows.length ? startRow : 0;
      } else {
        _message(tx('اكتملت تعبئة كل الأعمدة', 'All columns are filled'));
      }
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
      final encoded = patchXlsx(originalBytes!, originalRows, sheetRows);
      final dir = await Directory.systemTemp.createTemp('yassine_excel_');
      final path = '${dir.path}/filled_${fileName ?? "workbook.xlsx"}';
      await File(path).writeAsBytes(encoded);
      await Share.shareXFiles([XFile(path)], text: 'ملف Excel بعد التعبئة');
      setState(() => status = 'تم تجهيز الملف للتصدير');
    } catch (e) {
      _message('تعذر تصدير الملف: $e');
    }
  }

  Future<void> showCellMenu(int r, int c) async {
    tapTimer?.cancel();
    tapCount = 0;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        Widget option(String value, IconData icon, String label) =>
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, value),
              child: Row(children: [
                Icon(icon), const SizedBox(width: 12), Text(label),
              ]),
            );
        return SimpleDialog(children: [
          option('start', Icons.play_arrow, tx('خانة بداية التعبئة', 'Start cell')),
          option('surname', Icons.badge, tx('اللقب', 'Surname')),
          option('name', Icons.person, tx('الاسم', 'Name')),
        ]);
      },
    );
    if (choice == null || !mounted) return;
    if (choice == 'start') {
      setStartCell(r, c);
    } else {
      setState(() {
        if (choice == 'name') {
          nameColumn = c;
        } else {
          nameColumn2 = c;
        }
      });
    }
  }

  void setStartCell(int r, int c) {
    tapTimer?.cancel();
    tapCount = 0;
    setState(() {
      selectedRow = r;
      startRow = r;
      selectedCol = c;
      targetColumn = c;
    });
    _message(tx('تم تحديد خانة بداية التعبئة', 'Start cell selected'));
  }

  // 1 tap selects, 2 taps show the full text, 3 taps edit the cell.
  void handleCellTap(int r, int c) {
    final key = '$r:$c';
    tapCount = key == tappedCell ? tapCount + 1 : 1;
    tappedCell = key;
    tapTimer?.cancel();
    if (tapCount == 3) {
      tapCount = 0;
      editCell(r, c);
      return;
    }
    tapTimer = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      final taps = tapCount;
      tapCount = 0;
      if (taps == 2) {
        showFullText(rows[r][c]);
      } else {
        setState(() {
          selectedRow = r;
          startRow = r;
          selectedCol = c;
          targetColumn = c;
        });
      }
    });
  }

  Future<void> editCell(int r, int c) async {
    var value = rows[r][c];
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tx('تصحيح الخانة', 'Edit cell')),
        content: TextFormField(
          initialValue: value,
          autofocus: true,
          minLines: 1,
          maxLines: 4,
          onChanged: (v) => value = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tx('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, value),
            child: Text(tx('حفظ', 'Save')),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    setState(() => rows[r][c] = result.trim());
  }

  void showFullText(String text) {
    if (text.trim().isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: SingleChildScrollView(child: Text(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tx('إغلاق', 'Close')),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    speech.stop();
    manualController.dispose();
    tableZoom.dispose();
    tapTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final second = nameColumn2 != null && nameColumn2! < headers.length
        ? nameColumn2 : null;
    final student = rows.isNotEmpty && selectedRow < rows.length
        ? [
            cell(selectedRow, nameColumn),
            if (second != null && second != nameColumn) cell(selectedRow, second),
          ].where((part) => part.trim().isNotEmpty).join(' ')
        : '—';
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.settings),
          tooltip: tx('الإعدادات', 'Settings'),
          onPressed: openSettings,
        ),
        title: Column(children: [
          Text(tx('ياسين خنيش', 'Yacine Khenniche'), style: const TextStyle(fontWeight: FontWeight.bold)),
          const Text('YACINE KHENNICHE', style: TextStyle(fontSize: 10, color: gold)),
        ]),
        actions: [
          IconButton(onPressed: importExcel, icon: const Icon(Icons.file_open)),
        ],
      ),
      body: ListView(
        physics: tableFingers > 0 ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: navy, borderRadius: BorderRadius.circular(20)),
            child: Column(children: [
              const Icon(Icons.school, color: gold, size: 38),
              const SizedBox(height: 8),
              Text(tx('التعبئة الصوتية لملفات Excel', 'Voice-assisted Excel Entry'),
                textDirection: language == 'en' ? TextDirection.ltr : TextDirection.rtl,
                style: const TextStyle(color: Colors.white, fontSize: 17,
                  fontWeight: FontWeight.bold)),
              Text(tx('المدرسة العليا للأساتذة قسنطينة', 'Higher School for Teachers, Constantine'),
                style: const TextStyle(color: gold, fontSize: 12)),
            ]),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: importExcel,
            icon: const Icon(Icons.upload_file),
            label: Text(tx('استيراد ملف Excel', 'Import Excel file')),
          ),
          if (workbook != null) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: activeSheet,
              decoration: InputDecoration(
                labelText: tx('اختر ورقة العمل', 'Select worksheet'), border: const OutlineInputBorder()),
              items: sheetNames.map((s) =>
                DropdownMenuItem(value: s, child: Text(s))).toList(),
              onChanged: (v) { if (v != null) chooseSheet(v); },
            ),
            const SizedBox(height: 12),
            Card(child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tx('التلميذ الحالي', 'Current student'), style: TextStyle(color: accent)),
                Text(student, style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.bold)),
                Row(children: [
                  Expanded(child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface),
                    value: nameColumn,
                    decoration: InputDecoration(labelText: tx('الاسم', 'Name')),
                    items: List.generate(headers.length, (i) =>
                      DropdownMenuItem(value: i, child: Text(headers[i].isEmpty ? 'عمود ${i + 1}' : shortText(headers[i]), overflow: TextOverflow.ellipsis))),
                    onChanged: (v) => setState(() => nameColumn = v ?? 0),
                  )),
                  const SizedBox(width: 6),
                  Expanded(child: DropdownButtonFormField<int?>(
                    isExpanded: true,
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface),
                    value: second,
                    decoration: InputDecoration(labelText: tx('اللقب', 'Surname')),
                    items: [
                      DropdownMenuItem<int?>(value: null, child: Text(tx('بدون', 'None'))),
                      ...List.generate(headers.length, (i) =>
                        DropdownMenuItem<int?>(value: i, child: Text(headers[i].isEmpty ? 'عمود ${i + 1}' : shortText(headers[i]), overflow: TextOverflow.ellipsis))),
                    ],
                    onChanged: (v) => setState(() => nameColumn2 = v),
                  )),
                  const SizedBox(width: 6),
                  Expanded(child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface),
                    value: targetColumn.clamp(0, (headers.length - 1).clamp(0, 999)),
                    decoration: InputDecoration(labelText: tx('خانة بداية التعبئة', 'Start column'), labelStyle: const TextStyle(fontSize: 13)),
                    items: List.generate(headers.length, (i) =>
                      DropdownMenuItem(value: i, child: Text(headers[i].isEmpty ? 'عمود ${i + 1}' : shortText(headers[i]), overflow: TextOverflow.ellipsis))),
                    onChanged: (v) => setState(() => targetColumn = v ?? 0),
                  )),
                ]),
              ]),
            )),
            const SizedBox(height: 8),
            Card(child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tx('الإدخال اليدوي', 'Manual entry'), style: TextStyle(
                  fontWeight: FontWeight.bold, color: accent)),
                const SizedBox(height: 8),
                TextField(
                  controller: manualController,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    hintText: tx('اكتب رقماً أو كلمة أو عبارة هنا', 'Type a number, word, or sentence here'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: FilledButton.icon(
                  onPressed: applyManual,
                  icon: const Icon(Icons.edit),
                  label: Text(tx('حفظ الإدخال اليدوي', 'Save manual entry')),
                )),
              ]),
            )),
            const SizedBox(height: 8),
            Card(child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(children: [
                Text(tx('التعبئة الصوتية', 'Voice entry'), style: TextStyle(
                  fontWeight: FontWeight.bold, color: accent)),
                const SizedBox(height: 8),
                Text(recognized.isEmpty ? tx('اضغط على الميكروفون وقل القيمة', 'Tap the microphone and say the value') : recognized,
                  style: const TextStyle(fontSize: 20)),
                if (recognized.isNotEmpty)
                  Text(recognizedIsNumeric
                    ? 'القيمة: ${normalizeNumber(recognized)}'
                    : tx('النص كما تم التعرف عليه (يمكن أن يكون كلمات)', 'Recognized text (words are allowed)'),
                    style: TextStyle(color: recognizedIsNumeric
                      ? Colors.green : Colors.deepOrange)),
                Row(children: [
                  Expanded(child: FilledButton.icon(
                    onPressed: listening ? stopListening : startListening,
                    icon: Icon(listening ? Icons.stop : Icons.mic),
                    label: Text(listening ? tx('إيقاف', 'Stop') : tx('ابدأ الاستماع', 'Start listening')))),
                  const SizedBox(width: 8),
                  Expanded(child: OutlinedButton.icon(
                    onPressed: applyRecognized,
                    icon: const Icon(Icons.check),
                    label: Text(tx('اعتماد القيمة', 'Save value')))),
                ]),
              ]),
            )),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () {
                setState(() => showTable = !showTable);
                showTableStart();
              },
              icon: Icon(showTable ? Icons.visibility_off : Icons.visibility),
              label: Text(showTable
                ? tx('إخفاء جدول Excel', 'Hide Excel table')
                : tx('إظهار جدول Excel', 'Show Excel table')),
            ),
            if (showTable && rows.isNotEmpty) ...[
              TextButton.icon(
                onPressed: showTableStart,
                icon: const Icon(Icons.zoom_out_map),
                label: Text(tx('الحجم الأصلي', 'Reset zoom')),
              ),
              Listener(
                onPointerDown: (_) => setState(() => tableFingers++),
                onPointerUp: (_) => setState(() => tableFingers--),
                onPointerCancel: (_) => setState(() => tableFingers--),
                child: SizedBox(
                  height: 420,
                  child: InteractiveViewer(
                    key: viewKey,
                    transformationController: tableZoom,
                    constrained: false,
                    boundaryMargin: const EdgeInsets.all(double.infinity),
                    minScale: 0.3,
                    maxScale: 3,
                    child: Directionality(textDirection: TextDirection.rtl, child: DataTable(
                  key: tableKey,
                  columns: List.generate(rows.first.length, (c) =>
                    DataColumn(label: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onDoubleTap: () => showFullText(headers[c]),
                      child: Text(headers[c].isEmpty ? 'عمود ${c+1}' : shortText(headers[c])),
                    ))),
                  rows: List.generate(rows.length, (r) =>
                    DataRow(
                      selected: r == selectedRow,
                      onSelectChanged: (_) => setState(() {
                        selectedRow = r;
                        startRow = r;
                        selectedCol = 0;
                      }),
                      cells: List.generate(rows[r].length, (c) =>
                        DataCell(
                          Text(shortText(rows[r][c]), overflow: TextOverflow.ellipsis),
                          onTap: () => handleCellTap(r, c),
                          onLongPress: () => showCellMenu(r, c),
                        )),
                    )),
                )),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: exportExcel,
              icon: const Icon(Icons.download),
              label: Text(tx('تصدير ملف Excel بعد التعبئة', 'Export completed Excel file')),
              style: FilledButton.styleFrom(backgroundColor: navy),
            ),
          ],
          const SizedBox(height: 12),
          Text(status, textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}
