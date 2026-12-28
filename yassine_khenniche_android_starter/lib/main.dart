import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:excel/excel.dart' hide Border, BorderStyle, TextSpan;
import 'package:xml/xml.dart' as x;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'documents.dart';
import 'notes.dart';

final ValueNotifier<int> hijriOffset = ValueNotifier<int>(0);

Future<File> _hijriFile() async =>
    File('${(await getApplicationDocumentsDirectory()).path}/hijri.txt');

Future<void> setHijri(int value) async {
  hijriOffset.value = value.clamp(-3, 3);
  await (await _hijriFile()).writeAsString('${hijriOffset.value}');
}

String appPin = ''; // empty: no code

Future<File> _pinFile() async =>
    File('${(await getApplicationDocumentsDirectory()).path}/pin.txt');

Future<void> setPin(String value) async {
  await (await _pinFile()).writeAsString(value, flush: true);
  appPin = value;
}

Future<String?> askPin(BuildContext context, String title) {
  var value = '';
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title, textDirection: TextDirection.rtl),
      content: TextFormField(
        autofocus: true,
        obscureText: true,
        maxLength: 4,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        onChanged: (v) => value = v,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
        FilledButton(
            onPressed: () => Navigator.pop(d, value),
            child: const Text('موافق')),
      ],
    ),
  );
}

// Sets, changes or removes the code. The old code is required first.
Future<void> managePin(BuildContext context, {bool remove = false}) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));
  if (appPin.isNotEmpty) {
    final old = await askPin(context, 'أدخل الرمز الحالي');
    if (old == null) return;
    if (old != appPin) return say('الرمز غير صحيح');
  }
  if (remove) {
    await setPin('');
    return say('تم إلغاء الرمز');
  }
  if (!context.mounted) return;
  final first = await askPin(context, 'اختر رمزا من 4 أرقام');
  if (first == null) return;
  if (!RegExp(r'^[0-9]{4}$').hasMatch(first)) {
    return say('يجب أن يتكون الرمز من 4 أرقام');
  }
  if (!context.mounted) return;
  final second = await askPin(context, 'أعد كتابة الرمز');
  if (second == null) return;
  if (second != first) return say('الرمزان غير متطابقين');
  await setPin(first);
  say('تم حفظ الرمز');
}

class Gate extends StatefulWidget {
  const Gate({super.key});
  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  bool open = appPin.isEmpty;

  @override
  Widget build(BuildContext context) {
    if (open) return const HomePage();
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock, size: 60, color: gold),
            const SizedBox(height: 16),
            const Text('أدخل رمز التطبيق', textDirection: TextDirection.rtl),
            TextField(
              autofocus: true,
              obscureText: true,
              maxLength: 4,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              onChanged: (v) {
                if (v == appPin) setState(() => open = true);
              },
            ),
          ]),
        ),
      ),
    );
  }
}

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
  try {
    appPin = await (await _pinFile()).readAsString();
  } catch (_) {}
  try {
    hijriOffset.value = int.parse(await (await _hijriFile()).readAsString());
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
  // A centred copy of a cell style is made once and reused.
  final styles = archive.findFile('xl/styles.xml') == null
      ? null
      : read('xl/styles.xml');
  final centred = <int, int>{};
  int centre(int index) => centred.putIfAbsent(index, () {
        final list = named(styles!, 'cellXfs').first;
        final xfs = list.childElements.toList();
        if (index >= xfs.length) return index;
        final copy = xfs[index].copy();
        final found = copy.childElements
            .where((e) => e.name.local == 'alignment').firstOrNull;
        if (found?.getAttribute('horizontal') == 'center' &&
            found?.getAttribute('vertical') == 'center') {
          return index;
        }
        var alignment = found;
        if (alignment == null) {
          alignment = x.XmlElement(x.XmlName('alignment', copy.name.prefix));
          copy.children.insert(0, alignment);
        }
        alignment.setAttribute('horizontal', 'center');
        alignment.setAttribute('vertical', 'center');
        copy.setAttribute('applyAlignment', '1');
        list.children.add(copy);
        list.setAttribute('count', '${xfs.length + 1}');
        return xfs.length;
      });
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
      if (styles != null) {
        final style = int.tryParse(cellNode.getAttribute('s') ?? '') ?? 0;
        cellNode.setAttribute('s', '${centre(style)}');
      }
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
  if (centred.isNotEmpty) write('xl/styles.xml', styles!);
  // Ask Excel to recalculate formulas when the file is opened.
  final calc = named(book, 'calcPr').firstOrNull;
  if (calc != null) {
    calc.setAttribute('fullCalcOnLoad', '1');
    write('xl/workbook.xml', book);
  }
  return zip.ZipEncoder().encode(archive)!;
}

const String userGuide = """
الصفحة الرئيسية
• أربعة أقسام: تسجيل الغيابات، التعبئة الصوتية لملفات Excel، الملاحظات، وثائقي.
• رمز المسنن: الإعدادات. وفوق الشعار التاريخ الهجري والميلادي.

تسجيل الغيابات
• استورد قائمة التلاميذ. زر القسم: إضافة قسم أو اسم، وحذفهما.
• لكل تلميذ مربعان: ص (صباحا) و م (مساءا). ضغطتان لتسجيل الغياب، و4 ضغطات لحذفه.
• بالصوت: محمد أحمد غائب صباحا.
• اضغط على التاريخ لعرض يوم سابق.
• إظهار الشهر: أزرق للجمعة والسبت، أصفر للعطل، أحمر للغياب.
• حصيلة الشهر: نسب الحضور والغياب.
• رمز الساعة: ساعات الغياب لعدة أشهر (الصباح 3 ساعات، المساء ساعتان).
• رمز +: أيام العطل والندوات. زر المشاركة: تصدير الملف.

التعبئة الصوتية لملفات Excel
• استورد الملف. يحفظ عملك في ملفاتي المحفوظة، واضغط مطولا واسحب لترتيبها.
• خانات الاسم واللقب وبداية التعبئة مخفية: اضغط على التلميذ الحالي لإظهارها أو إخفائها.
• الضغط المطول على خانة: بداية التعبئة أو اللقب أو الاسم.
• عنوان العمود يظهر تحت ورقة العمل.
• الوضع العمودي: بعد آخر تلميذ ينتقل إلى العمود التالي.
• الوضع الأفقي: بعد آخر خانة ينتقل إلى السطر التالي.
• ضغطتان لعرض النص، و3 ضغطات للتصحيح، وإصبعان للتكبير.
• صدّر الملف: تبقى بنيته الأصلية، والقيم الجديدة في وسط الخانة.

تقييم المكتسبات (الزر الأحمر)
• بالصوت: أقصى = أ، مقبول = ب، جزئي = ج، أدنى = د.
• باللمس: ضغطة = ب، ضغطتان = أ، 3 ضغطات = ج، 4 ضغطات = د.
• الضغط المطول: تصحيح الخانة.

الملاحظات
• ملاحظة باليد أو بالصوت، مع تذكير اختياري (ذكرني) باليوم والساعة.
• قائمة التلاميذ: اضغط مطولا على المربع لاختيار - أو + أو =.
• ضغطة على مربع فارغ للكتابة. وللملاحظة المكتوبة: ضغطة للعرض وضغطتان للتعديل.
• حوصلة الشهر، وإضافة وحذف الأقسام والتلاميذ.

وثائقي
• ارفع PDF وWord وExcel والصور، للقراءة داخل التطبيق.
• رمز المجلد +: مجلد جديد. رمز النقاط الثلاث: نقل أو تعديل أو حذف.
• اضغط مطولا واسحب للترتيب، وضغطتان على الاسم لتعديله.
• PDF: اسحب للتنقل، ورمز البحث لرقم الصفحة، وضغطتان للتكبير.
• Excel: زر السهمين يعكس اتجاه الجدول عند الحاجة.

الإعدادات
• الوضع المظلم، ورمز قفل اختياري من 4 أرقام (لا يمكن استرجاعه).
• اتجاه التعبئة: عمودي أو أفقي. واللغة.
• تصحيح التاريخ الهجري.

تنبيه: حذف التطبيق يمسح كل البيانات، فصدّر ملفاتك المهمة.
""";



// Spoken assessment words become their letters.
String gradeLetter(String text) {
  const letters = {
    'اقصي': 'أ', 'اقصا': 'أ', 'مقبول': 'ب', 'جزيي': 'ج', 'جزءي': 'ج',
    'ادني': 'د', 'ادنا': 'د',
  };
  return letters[_plain(text.trim())] ?? text;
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
      home: const Gate(),
    ));
  }
}

class SchoolBanner extends StatelessWidget {
  const SchoolBanner({super.key, this.language = 'ar', this.flush = false, this.compact = false});
  final bool compact;
  final bool flush;
  final String language;

  String tx(String ar, String en) => language == 'en' ? en : ar;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 8 : 18),
      decoration: BoxDecoration(
          color: navy,
          borderRadius: flush
              ? const BorderRadius.vertical(bottom: Radius.circular(24))
              : BorderRadius.circular(20)),
      child: Column(children: [
        Icon(Icons.school, color: gold, size: compact ? 24 : 38),
        SizedBox(height: compact ? 2 : 8),
        Text(tx('التعبئة الصوتية لملفات Excel', 'Voice-assisted Excel Entry'),
            textAlign: TextAlign.center,
            textDirection: language == 'en' ? TextDirection.ltr : TextDirection.rtl,
            style: const TextStyle(color: Colors.white, fontSize: 17,
                fontWeight: FontWeight.bold)),
        Text(tx('المدرسة العليا للأساتذة قسنطينة ENSC',
                'Higher School for Teachers, Constantine (ENSC)'),
            textDirection: language == 'en' ? TextDirection.ltr : TextDirection.rtl,
            textAlign: TextAlign.center,
            style: const TextStyle(color: gold, fontSize: 12)),
      ]),
    );
  }
}

void openSettings(BuildContext context) {
  String tx(String ar, String en) =>
      _ExcelHomeState.language == 'en' ? en : ar;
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
                ListTile(
                  leading: const Icon(Icons.lock),
                  title: const Text('تعيين أو تغيير رمز القفل (اختياري)',
                      textDirection: TextDirection.rtl),
                  onTap: () async {
                    await managePin(context);
                    refresh(() {});
                  },
                ),
                if (appPin.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.lock_open),
                    title: const Text('إلغاء رمز القفل',
                        textDirection: TextDirection.rtl),
                    onTap: () async {
                      await managePin(context, remove: true);
                      refresh(() {});
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.help_outline),
                  title: const Text('إرشادات استعمال التطبيق',
                      textDirection: TextDirection.rtl),
                  onTap: () => Navigator.push(context, MaterialPageRoute<void>(
                    builder: (_) => Directionality(
                      textDirection: TextDirection.rtl,
                      child: Scaffold(
                        appBar: AppBar(title: const Text('إرشادات استعمال التطبيق')),
                        body: const SingleChildScrollView(
                          padding: EdgeInsets.all(16),
                          child: Text(userGuide, style: TextStyle(fontSize: 16, height: 1.7)),
                        ),
                      ),
                    ),
                  )),
                ),
                const Divider(),
                Text(tx('إعدادات التعبئة', 'Entry settings')),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: true, label: Text(tx('عمودي', 'Down'))),
                    ButtonSegment(value: false, label: Text(tx('أفقي', 'Across'))),
                  ],
                  selected: {_ExcelHomeState.verticalMove},
                  onSelectionChanged: (v) {
                    _ExcelHomeState.verticalMove = v.first;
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
                  selected: {_ExcelHomeState.language},
                  onSelectionChanged: (v) {
                    _ExcelHomeState.language = v.first;
                    refresh(() {});
                  },
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.brightness_3),
                  title: const Text('التاريخ الهجري',
                      textDirection: TextDirection.rtl),
                  onTap: () async {
                    await editHijri(context);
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

// Arithmetic Hijri calendar: may differ by a day or two from moon sighting.
class DateFooter extends StatelessWidget {
  const DateFooter(
      {super.key, this.scrolling = false, this.delay = Duration.zero});
  final Duration delay;
  final bool scrolling;

  String text(DateTime now) {
    const days = ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];
    const hijri = ['محرم', 'صفر', 'ربيع الأول', 'ربيع الآخر', 'جمادى الأولى',
      'جمادى الآخرة', 'رجب', 'شعبان', 'رمضان', 'شوال', 'ذو القعدة', 'ذو الحجة'];
    const months = ['جانفي', 'فيفري', 'مارس', 'أفريل', 'ماي', 'جوان', 'جويلية',
      'أوت', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
    final julian = DateTime.utc(now.year, now.month, now.day)
            .difference(DateTime.utc(1970, 1, 1)).inDays + 2440588 +
        hijriOffset.value;
    var l = julian - 1948440 + 10632;
    final n = (l - 1) ~/ 10631;
    l = l - 10631 * n + 354;
    final j = ((10985 - l) ~/ 5316) * ((50 * l) ~/ 17719) +
        (l ~/ 5670) * ((43 * l) ~/ 15238);
    l = l - ((30 - j) ~/ 15) * ((17719 * j) ~/ 50) -
        (j ~/ 16) * ((15238 * j) ~/ 43) + 29;
    final month = (24 * l) ~/ 709;
    final day = l - (709 * month) ~/ 24;
    final year = 30 * n + j - 30;
    return '${days[now.weekday - 1]} $day ${hijri[month - 1]} $year\n'
        'الموافق ل ${now.day} ${months[now.month - 1]} ${now.year}';
  }

  @override
  Widget build(BuildContext context) {
    // Checks the phone's clock again every minute.
    return StreamBuilder<int>(
      stream: Stream<int>.periodic(const Duration(minutes: 1), (i) => i),
      builder: (context, _) => ValueListenableBuilder<int>(
        valueListenable: hijriOffset,
        builder: (context, _, __) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: scrolling
              ? MarqueeLine(text(DateTime.now()).replaceAll('\n', '  -  '),
                  delay: delay)
              : Text(text(DateTime.now()),
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                      fontSize: 11,
                      color: Colors.red)),
        ),
      )),
    );
  }
}

// Shows the full date; the correction is kept only after "موافق".
Future<void> editHijri(BuildContext context) async {
  final old = hijriOffset.value;
  var value = old;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(builder: (context, refresh) {
      void step(int n) => refresh(() {
            value = (value + n).clamp(-3, 3);
            hijriOffset.value = value;
          });
      return AlertDialog(
        title: const Text('التاريخ', textAlign: TextAlign.center),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(const DateFooter().text(DateTime.now()),
              textAlign: TextAlign.center,
              textDirection: TextDirection.rtl,
              style: const TextStyle(fontSize: 17, height: 1.8)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(icon: const Icon(Icons.remove_circle), onPressed: () => step(-1)),
            Text('$value'),
            IconButton(icon: const Icon(Icons.add_circle), onPressed: () => step(1)),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('موافق')),
        ],
      );
    }),
  );
  if (ok == true) {
    await setHijri(value);
  } else {
    hijriOffset.value = old;
  }
}

// One line that moves from left to right, in a new colour each time.
class MarqueeLine extends StatefulWidget {
  const MarqueeLine(this.text, {super.key, this.delay = Duration.zero});
  final Duration delay;
  final String text;
  @override
  State<MarqueeLine> createState() => _MarqueeLineState();
}

class _MarqueeLineState extends State<MarqueeLine>
    with SingleTickerProviderStateMixin {
  static const colors = [Colors.red, Colors.green, Colors.blue,
    Colors.orange, Colors.purple, Colors.teal];
  int turn = 0;
  bool waiting = false;
  late final AnimationController move =
      AnimationController(vsync: this, duration: const Duration(seconds: 12));

  @override
  void initState() {
    super.initState();
    move.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => turn = (turn + 1) % colors.length);
        move.forward(from: 0);
      }
    });
    waiting = widget.delay > Duration.zero;
    if (waiting) {
      turn = 1; // the first pass is not red, so the change is visible
      Future.delayed(widget.delay, () {
        if (!mounted) return;
        setState(() => waiting = false);
        move.forward();
      });
    } else {
      move.forward();
    }
  }

  @override
  void dispose() {
    move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.copyWith(
        fontSize: 12,
        color: waiting ? Colors.red : colors[turn],
        fontWeight: FontWeight.bold);
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: style),
      textDirection: TextDirection.rtl,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    if (waiting) {
      return SizedBox(
        height: painter.height,
        width: double.infinity,
        child: Text(widget.text,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            textDirection: TextDirection.rtl),
      );
    }
    return SizedBox(
      height: painter.height,
      child: LayoutBuilder(
        builder: (context, box) => ClipRect(
          child: AnimatedBuilder(
            animation: move,
            builder: (context, _) => Stack(children: [
              Positioned(
                left: move.value * (box.maxWidth + painter.width) - painter.width,
                child: Text(widget.text,
                    style: style,
                    maxLines: 1,
                    softWrap: false,
                    textDirection: TextDirection.rtl),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  Widget card(BuildContext context, String title, IconData icon,
      List<Color> colors, Widget page) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
          child: InkWell(
            onTap: () => Navigator.push(
                context, MaterialPageRoute<void>(builder: (_) => page)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              child: Row(children: [
                Icon(icon, color: gold, size: 34),
                const SizedBox(width: 18),
                Expanded(
                  child: Text(title,
                      style: const TextStyle(color: Colors.white, fontSize: 19,
                          fontWeight: FontWeight.bold)),
                ),
                const Icon(Icons.chevron_left, color: Colors.white70),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
            actions: [
              // The page is right-to-left, so "actions" sit on the left.
              IconButton(
                icon: const Icon(Icons.settings),
                tooltip: 'الإعدادات',
                onPressed: () => openSettings(context),
              ),
            ],
            backgroundColor: navy,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: const Column(children: [
          Text('ياسين خنيش', style: TextStyle(fontWeight: FontWeight.bold)),
          Text('YACINE KHENNICHE', style: TextStyle(fontSize: 10, color: gold)),
        ])),
        body: SingleChildScrollView(
          child: Column(children: [
            // One line: still for 7 seconds, then moving.
            const DateFooter(scrolling: true, delay: Duration(seconds: 7)),
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 0, 8, 0),
              child: SchoolBanner(compact: true),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(children: [
              card(context, 'تسجيل الغيابات', Icons.how_to_reg,
                  const [Color(0xFF0B4F4A), Color(0xFF168A7E)],
                  const AttendancePage()),
              card(context, 'التعبئة الصوتية لملفات Excel', Icons.mic,
                  const [Color(0xFF9A4A00), Color(0xFFD9741A)], const ExcelHome()),
              card(context, 'الملاحظات', Icons.edit_note,
                  const [Color(0xFF6B2D5C), Color(0xFFA34A86)],
                  const NotesPage()),
              card(context, 'وثائقي', Icons.folder_copy,
                  const [navy, Color(0xFF1B4B8F)],
                  const DocumentsPage()),
              ]),
            ),
          ]),
        ),
      ),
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
  int startCol = 1; // first filled column of each row (across mode)
  int fills = 0;
  bool showFields = false; // name, surname and start column
  int tapCount = 0;
  String tappedCell = '';
  Timer? tapTimer;
  int selectedCol = 1;
  int nameColumn = 0;
  int targetColumn = 1;
  static bool verticalMove = true;
  bool listening = false;
  bool showTable = true;
  int? nameColumn2;
  bool assess = false; // "تقييم المكتسبات"
  int tableFingers = 0;
  final GlobalKey tableKey = GlobalKey();
  final GlobalKey viewKey = GlobalKey();
  final TransformationController tableZoom = TransformationController();
  String recognized = '';
  static String language = 'ar';
  String status = 'استورد ملف Excel للبدء';
  final TextEditingController manualController = TextEditingController();

  String tx(String ar, String en) => language == 'en' ? en : ar;

  List<String> get headers =>
      rows.isNotEmpty ? rows.first : <String>[];

  String cell(int r, int c) =>
      r < rows.length && c < rows[r].length ? rows[r][c] : '';

  // Every imported file is copied into the app and stays until deleted.
  Timer? saveTimer;
  String? storedPath;
  String savedState = '';

  Future<Directory> filesDir() async => Directory(
          '${(await getApplicationDocumentsDirectory()).path}/files')
      .create(recursive: true);

  @override
  void initState() {
    super.initState();
    restoreLast();
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (storedPath == null) return;
    saveTimer?.cancel();
    saveTimer = Timer(const Duration(milliseconds: 500), saveWork);
  }

  // Writes the filled cells into the app's own copy of the file.
  void saveWork() {
    final path = storedPath, original = originalBytes;
    if (path == null || original == null) return;
    final state = jsonEncode(sheetRows);
    if (state == savedState) return;
    try {
      final temp = File('$path.tmp');
      temp.writeAsBytesSync(
          patchXlsx(original, originalRows, sheetRows), flush: true);
      temp.renameSync(path);
      savedState = state;
    } catch (e) {
      _message('تعذر الحفظ التلقائي: $e');
    }
  }

  Future<void> restoreLast() async {
    try {
      final dir = await filesDir();
      final name = await File('${dir.path}/last.txt').readAsString();
      final file = File('${dir.path}/$name');
      if (await file.exists() && workbook == null) await openStored(file);
    } catch (_) {}
  }

  Future<void> openStored(File file) async {
    try {
      saveTimer?.cancel();
      saveWork();
      final bytes = await file.readAsBytes();
      final book = Excel.decodeBytes(bytes);
      final names = book.tables.keys.toList();
      if (names.isEmpty) throw Exception('لا توجد أوراق عمل في الملف');
      if (!mounted) return;
      final name = file.uri.pathSegments.last;
      setState(() {
        storedPath = null;
        workbook = book;
        originalBytes = bytes;
        sheetRows.clear();
        originalRows.clear();
        fileName = name;
        sheetNames = names;
        activeSheet = names.first;
        _loadSheet(names.first);
        status = 'تم فتح الملف';
        storedPath = file.path;
        savedState = jsonEncode(sheetRows);
      });
      await File('${file.parent.path}/last.txt').writeAsString(name);
    } catch (e) {
      _message('تعذر فتح الملف: $e');
    }
  }

  Future<void> importExcel() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
      withData: true,
    );
    final bytes = result?.files.single.bytes;
    if (bytes == null) return;
    try {
      Excel.decodeBytes(bytes); // refuse unreadable files
      final dir = await filesDir();
      final name = result!.files.single.name;
      final dot = name.lastIndexOf('.');
      var file = File('${dir.path}/$name');
      // A file with the same name never replaces an earlier one.
      for (var n = 2; await file.exists(); n++) {
        file = File('${dir.path}/${name.substring(0, dot)} ($n).xlsx');
      }
      await file.writeAsBytes(bytes, flush: true);
      await openStored(file);
    } catch (e) {
      _message('تعذر فتح الملف: $e');
    }
  }

  Future<void> showSavedFiles() async {
    final dir = await filesDir();
    final files = dir.listSync().whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.xlsx')).toList();
    final orderFile = File('${dir.path}/order.json');
    try {
      final order = (jsonDecode(await orderFile.readAsString()) as List)
          .cast<String>();
      int rank(File f) {
        final i = order.indexOf(f.uri.pathSegments.last);
        return i < 0 ? order.length : i;
      }
      files.sort((a, b) => rank(a).compareTo(rank(b)));
    } catch (_) {}
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          title: Text(tx('ملفاتي المحفوظة', 'My saved files')),
          content: SizedBox(
            width: double.maxFinite,
            height: 400,
            // Long press a file and drag it up or down.
            child: ReorderableListView(
              onReorder: (from, to) {
                refresh(() {
                  if (to > from) to--;
                  files.insert(to, files.removeAt(from));
                });
                orderFile.writeAsString(jsonEncode(
                    [for (final f in files) f.uri.pathSegments.last]));
              },
              children: [
            for (final file in files)
              ListTile(
                key: ValueKey(file.path),
                title: Text(file.uri.pathSegments.last),
                selected: file.path == storedPath,
                onTap: () {
                  Navigator.pop(dialogContext);
                  openStored(file);
                },
                trailing: IconButton(
                  icon: const Icon(Icons.delete),
                  onPressed: () async {
                    final sure = await showDialog<bool>(
                      context: context,
                      builder: (d) => AlertDialog(
                        content: Text('حذف ${file.uri.pathSegments.last}؟'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
                          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('حذف')),
                        ],
                      ),
                    );
                    if (sure != true) return;
                    if (file.path == storedPath) {
                      saveTimer?.cancel();
                      setState(() {
                        storedPath = null;
                        workbook = null;
                        originalBytes = null;
                        sheetRows.clear();
                        originalRows.clear();
                        rows = [];
                        sheetNames = [];
                        activeSheet = null;
                        fileName = null;
                      });
                    }
                    await file.delete();
                    refresh(() => files.remove(file));
                  },
                ),
              ),
              ],
            ),
          ),
        ),
      ),
    );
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
    startCol = selectedCol;
    fills = 0;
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
        if (assess) {
          // Use the first guess that is one of the four words.
          best = gradeLetter(result.recognizedWords);
          for (final guess in result.alternates) {
            if (best.length == 1) break;
            final letter = gradeLetter(guess.recognizedWords);
            if (letter.length == 1) best = letter;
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

  // The title of the column being filled, always read from the table.
  String columnTitle() {
    String at(int r) => r >= 0 && r < rows.length && targetColumn >= 0 &&
            targetColumn < rows[r].length
        ? rows[r][targetColumn].trim()
        : '';
    // The nearest written cell above the start cell.
    for (var r = startRow - 1; r >= 0; r--) {
      if (at(r).isNotEmpty) return at(r);
    }
    return '';
  }

  void _saveValue(String value) {
    while (rows[selectedRow].length <= targetColumn) {
      rows[selectedRow].add('');
    }
    rows[selectedRow][targetColumn] = value;
  }

  void _moveNext() {
    fills++;
    if (fills == 2) showFields = false;
    var lastRow = rows.length - 1;
    while (lastRow > 0 &&
        (cell(lastRow, nameColumn).trim().isEmpty ||
            (nameColumn2 != null && cell(lastRow, nameColumn2!).trim().isEmpty))) {
      lastRow--;
    }
    final width = rows.isEmpty ? 0 : rows.first.length;
    var next = targetColumn + 1;
    while (next == nameColumn || next == nameColumn2) {
      next++;
    }
    if (verticalMove) {
      if (selectedRow < lastRow) {
        selectedRow++;
        return;
      }
      if (next < width) {
        targetColumn = next;
        selectedCol = next;
        selectedRow = startRow < rows.length ? startRow : 0;
      } else {
        _message(tx('اكتملت تعبئة كل الأعمدة', 'All columns are filled'));
      }
      return;
    }
    // The row ends at the last column that has a title above the start row.
    var end = width - 1;
    for (var r = startRow - 1; r >= 0; r--) {
      final last = rows[r].lastIndexWhere((v) => v.trim().isNotEmpty);
      if (last >= startCol) {
        end = last;
        break;
      }
    }
    if (next <= end) {
      targetColumn = next;
    } else if (selectedRow < lastRow) {
      selectedRow++;
      targetColumn = startCol;
    } else {
      _message(tx('اكتملت تعبئة كل الأسطر', 'All rows are filled'));
    }
    selectedCol = targetColumn;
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
      startCol = c;
      fills = 0;
    });
    _message(tx('تم تحديد خانة بداية التعبئة', 'Start cell selected'));
  }

  void gradeTap(int r, int c) {
    // Titles and names are never replaced by a letter.
    if (r == 0 || c == nameColumn || c == nameColumn2) return;
    final key = '$r:$c';
    // A pending letter for another cell is written before moving on.
    if (key != tappedCell && tapCount > 0) writeGrade();
    tapCount = key == tappedCell ? tapCount + 1 : 1;
    tappedCell = key;
    tapTimer?.cancel();
    if (tapCount >= 4) {
      writeGrade();
      return;
    }
    tapTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) writeGrade();
    });
  }

  void writeGrade() {
    tapTimer?.cancel();
    final count = tapCount;
    tapCount = 0;
    final parts = tappedCell.split(':');
    if (count < 1 || count > 4 || parts.length != 2) return;
    final r = int.parse(parts[0]), c = int.parse(parts[1]);
    if (r >= rows.length || c >= rows[r].length) return;
    setState(() => rows[r][c] = const ['ب', 'أ', 'ج', 'د'][count - 1]);
  }

  // 1 tap selects, 2 taps show the full text, 3 taps edit the cell.
  void handleCellTap(int r, int c) {
    if (assess) {
      gradeTap(r, c);
      return;
    }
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
          startCol = c;
          fills = 0;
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
    saveTimer?.cancel();
    saveWork();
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
        title: Column(children: [
          Text(tx('ياسين خنيش', 'Yacine Khenniche'), style: const TextStyle(fontWeight: FontWeight.bold)),
          const Text('YACINE KHENNICHE', style: TextStyle(fontSize: 10, color: gold)),
        ]),
        actions: [
        ],
      ),
      body: ListView(
        physics: tableFingers > 0 ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.all(16),
        children: [
          SchoolBanner(language: language),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: importExcel,
            icon: const Icon(Icons.upload_file),
            label: Text(tx('استيراد ملف Excel', 'Import Excel file')),
          ),
          OutlinedButton.icon(
            onPressed: showSavedFiles,
            icon: const Icon(Icons.folder),
            label: Text(tx('ملفاتي المحفوظة', 'My saved files')),
          ),
          if (workbook != null)
            Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                FilterChip(
                  label: Text(tx('تقييم المكتسبات', 'Skills assessment')),
                  labelStyle: const TextStyle(color: Colors.white),
                  color: WidgetStatePropertyAll(
                      assess ? Colors.red.shade900 : Colors.red.shade600),
                  checkmarkColor: Colors.white,
                  selected: assess,
                  onSelected: (v) {
                    tapTimer?.cancel();
                    tapCount = 0;
                    setState(() => assess = v);
                    final messenger = ScaffoldMessenger.of(context);
                    messenger.hideCurrentSnackBar();
                    if (v) {
                      messenger.showSnackBar(const SnackBar(
                        backgroundColor: Colors.red,
                        content: Text('تم تفعيل وضع تقييم المكتسبات',
                            textDirection: TextDirection.rtl,
                            style: TextStyle(color: Colors.white)),
                      ));
                    }
                  },
                ),
              ]),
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
            const SizedBox(height: 8),
            Text(
              '${tx('عنوان العمود', 'Column title')}: '
              '${columnTitle().isEmpty ? '—' : columnTitle()}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              textDirection:
                  language == 'en' ? TextDirection.ltr : TextDirection.rtl,
              style: TextStyle(
                  fontSize: 18, fontWeight: FontWeight.bold, color: accent),
            ),
            const SizedBox(height: 12),
            Card(child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                InkWell(
                  onTap: () => setState(() => showFields = !showFields),
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tx('التلميذ الحالي', 'Current student'), style: TextStyle(color: accent)),
                        Text(student, style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
                if (showFields) Row(children: [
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
                    onChanged: (v) => setState(() {
                      targetColumn = v ?? 0;
                      startCol = targetColumn;
                      fills = 0;
                    }),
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
                          onLongPress: () {
                            if (!assess) {
                              showCellMenu(r, c);
                              return;
                            }
                            tapTimer?.cancel();
                            tapCount = 0;
                            editCell(r, c);
                          },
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

class AttendancePage extends StatefulWidget {
  const AttendancePage({super.key});
  @override
  State<AttendancePage> createState() => _AttendancePageState();
}

class _AttendancePageState extends State<AttendancePage> {
  final stt.SpeechToText speech = stt.SpeechToText();
  List<String> students = [];
  Map<String, List<String>> absences = {};
  String heard = '';
  bool listening = false;

  DateTime? picked; // null means today
  List<String> holidays = [];
  List<Map<String, dynamic>> classes = [];
  int current = 0;
  int taps = 0;
  String tapped = '';
  Timer? timer;

  String format(DateTime d) => d.toIso8601String().substring(0, 10);
  String get today => format(DateTime.now());
  String get shown => format(picked ?? DateTime.now());

  Future<void> pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: picked ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (date == null || !mounted) return;
    setState(() => picked = format(date) == today ? null : date);
  }

  bool isAbsent(String name, String period) =>
      absences[name]?.contains('$shown|$period') ?? false;

  // 2 taps record an absence, 4 taps remove it.
  void tapBox(String name, String period) {
    final key = '$name|$period';
    taps = key == tapped ? taps + 1 : 1;
    tapped = key;
    timer?.cancel();
    final absent = isAbsent(name, period);
    if (taps == (absent ? 4 : 2)) {
      taps = 0;
      mark(name, !absent, period);
      return;
    }
    timer = Timer(const Duration(milliseconds: 600), () => taps = 0);
  }

  Widget box(String name, String period, String label) {
    final absent = isAbsent(name, period);
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => tapBox(name, period),
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        margin: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: absent ? Colors.red.shade600 : null,
          border: Border.all(color: colors.outline),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(label,
            style: absent ? const TextStyle(color: Colors.white) : null),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    speech.cancel();
    timer?.cancel();
    super.dispose();
  }

  Future<File> dataFile() async =>
      File('${(await getApplicationDocumentsDirectory()).path}/attendance.json');

  void useClass(int i) {
    current = i;
    students = classes[i]['students'] as List<String>;
    absences = classes[i]['absences'] as Map<String, List<String>>;
  }

  Map<String, dynamic> readClass(dynamic c, String name) => {
        'name': c['name'] ?? name,
        'students': List<String>.from(c['students']),
        'absences': <String, List<String>>{
          for (final e in (c['absences'] as Map).entries)
            e.key as String: List<String>.from(e.value)
                // Older records had a date only: count them as morning.
                .map((v) => v.contains('|') ? v : '$v|am').toList(),
        },
      };

  Future<void> load() async {
    try {
      final data = jsonDecode(await (await dataFile()).readAsString());
      if (!mounted) return;
      setState(() {
        holidays = List<String>.from(data['holidays'] ?? []);
        // The old format held a single list: it becomes the first class.
        final saved = (data['classes'] ?? [data]) as List;
        classes = [
          for (var i = 0; i < saved.length; i++)
            readClass(saved[i], 'القسم ${i + 1}')
        ];
        if (classes.isNotEmpty) {
          useClass(((data['current'] ?? 0) as int).clamp(0, classes.length - 1));
        }
      });
    } catch (_) {}
  }

  Future<void> save() async {
    if (classes.isNotEmpty) {
      classes[current]['students'] = students;
      classes[current]['absences'] = absences;
    }
    await (await dataFile()).writeAsString(jsonEncode(
        {'classes': classes, 'current': current, 'holidays': holidays}));
  }

  Future<String?> askName(String initial, [String label = 'اسم القسم']) {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(label),
        content: TextFormField(initialValue: initial, onChanged: (v) => value = v),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(d, value.trim()),
              child: const Text('حفظ')),
        ],
      ),
    );
  }

  Future<void> addStudent() async {
    final name = await askName('', 'اسم التلميذ ولقبه');
    if (name == null || name.isEmpty || !mounted) return;
    if (students.contains(name)) return say('هذا الاسم موجود في القائمة');
    setState(() => students.add(name));
    await save();
  }

  Future<void> removeStudent() async {
    final name = await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: const Text('اختر الاسم الذي تريد حذفه'),
        children: [
          for (final s in students)
            SimpleDialogOption(
                onPressed: () => Navigator.pop(d, s), child: Text(s)),
        ],
      ),
    );
    if (name == null || !mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        content: Text('حذف $name مع غياباته؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('حذف')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      students.remove(name);
      absences.remove(name);
    });
    await save();
  }

  Future<void> deleteClass() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        content: Text('حذف ${classes[current]['name']} وكل غياباته؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('حذف')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      classes.removeAt(current);
      if (classes.isEmpty) {
        current = 0;
        students = [];
        absences = {};
      } else {
        useClass(0);
      }
    });
    await save();
  }

  void say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> importList({bool newClass = true}) async {
    try {
      final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
      final bytes = picked?.files.single.bytes;
      if (bytes == null) return;
      final book = Excel.decodeBytes(bytes);
      final table = book.tables.values.first;
      final restoredDays = <String>[
        for (final row in book.tables['العطل']?.rows ?? [])
          if (row.isNotEmpty &&
              RegExp(r'^\d{4}-\d{2}-\d{2}$')
                  .hasMatch('${row.first?.value ?? ''}'))
            '${row.first!.value}'
      ];
      final rows = table.rows
          .map((r) => r.map((c) => c?.value?.toString().trim() ?? '').toList())
          .toList();
      final keys = ['اللقب', 'الاسم', 'اسم', 'nom', 'prénom', 'name'].map(_plain);
      var header = -1;
      var columns = <int>[];
      for (var r = 0; r < rows.length && header < 0; r++) {
        for (var c = 0; c < rows[r].length; c++) {
          final title = _plain(rows[r][c]);
          if (title.length < 30 && keys.any(title.contains)) columns.add(c);
        }
        if (columns.isNotEmpty) header = r;
      }
      if (header < 0) {
        // No title found: take the first column that holds words.
        for (var c = 0; c < table.maxColumns && columns.isEmpty; c++) {
          if (rows.any((r) => c < r.length && r[c].isNotEmpty &&
              double.tryParse(r[c]) == null)) {
            columns = [c];
          }
        }
      }
      // A file exported by this app has date columns: read the absences back.
      final dateTitle = RegExp(r'^(\d{4}-\d{2}-\d{2}) (صباحا|مساءا)$');
      final dated = <int, String>{};
      if (rows.isNotEmpty && rows.first.isNotEmpty && rows.first.first == 'التلميذ') {
        header = 0;
        columns = [0];
        for (var c = 1; c < rows.first.length; c++) {
          final m = dateTitle.firstMatch(rows.first[c]);
          if (m != null) dated[c] = '${m[1]}|${m[2] == 'صباحا' ? 'am' : 'pm'}';
        }
      }
      final found = <String, List<String>>{};
      final names = <String>[];
      for (var r = header + 1; r < rows.length; r++) {
        var name = columns
            .map((c) => c < rows[r].length ? rows[r][c] : '')
            .where((v) => v.isNotEmpty)
            .join(' ');
        if (name.isEmpty) continue;
        if (names.contains(name)) name = '$name (${names.length + 1})';
        names.add(name);
        final days = [
          for (final e in dated.entries)
            if (e.key < rows[r].length && rows[r][e.key] == 'غائب') e.value
        ];
        if (days.isNotEmpty) found[name] = days;
      }
      if (names.isEmpty) return say('لم أجد أسماء في الملف');
      if (!mounted) return;
      holidays = {...holidays, ...restoredDays}.toList()..sort();
      if (newClass || classes.isEmpty) {
        final title = await askName('القسم ${classes.length + 1}');
        if (title == null || !mounted) return;
        setState(() {
          classes.add({
            'name': title.isEmpty ? 'القسم ${classes.length + 1}' : title,
            'students': names,
            'absences': found,
          });
          useClass(classes.length - 1);
        });
      } else {
        setState(() {
          students = names;
          for (final e in found.entries) {
            absences[e.key] = {...?absences[e.key], ...e.value}.toList();
          }
        });
      }
      await save();
    } catch (e) {
      say('تعذر استيراد الملف: $e');
    }
  }

  void mark(String name, bool absent, String period) {
    final days = absences.putIfAbsent(name, () => []);
    final entry = '$shown|$period';
    setState(() {
      days.remove(entry);
      if (absent) days.add(entry);
    });
    save();
    final when = period == 'am' ? 'صباحا' : 'مساءا';
    say('$name: ${absent ? 'غائب' : 'حاضر'} $when ($shown)');
  }

  Future<void> handleSpeech(String text) async {
    final words = _plain(text).split(RegExp(r'\s+'));
    final present = words.any((w) => w == 'حاضر' || w == 'حاضره');
    final absent = words.any((w) => w == 'غايب' || w == 'غايبه');
    if (!present && !absent) return say('قل الاسم ثم كلمة غائب');
    final morning = words.any((w) => w.startsWith('صباح'));
    final evening = words.any((w) => w.startsWith('مسا'));
    final period = morning
        ? 'am'
        : evening || DateTime.now().hour >= 12 ? 'pm' : 'am';
    words.removeWhere((w) => w.startsWith('صباح') || w.startsWith('مسا'));
    words.removeWhere((w) =>
        ['حاضر', 'حاضره', 'غايب', 'غايبه'].contains(w) || w.isEmpty);
    if (words.isEmpty) return say('لم أسمع الاسم');
    final matches = students.where((s) {
      final parts = _plain(s).split(RegExp(r'\s+'));
      return words.every(parts.contains);
    }).toList();
    if (matches.isEmpty) return say('لم أجد هذا الاسم: ${words.join(' ')}');
    var chosen = matches.length == 1 ? matches.first : null;
    chosen ??= await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: const Text('أي تلميذ تقصد؟'),
        children: [
          for (final m in matches)
            SimpleDialogOption(
                onPressed: () => Navigator.pop(d, m), child: Text(m)),
        ],
      ),
    );
    if (chosen != null && mounted) mark(chosen, absent, period);
  }

  Future<void> listen() async {
    if (listening) {
      await speech.stop();
      return;
    }
    final ready = await speech.initialize(
      onStatus: (status) {
        if (mounted && status != 'listening') setState(() => listening = false);
      },
      onError: (e) => say('خطأ في الميكروفون: ${e.errorMsg}'),
    );
    if (!ready || !mounted) return say('الميكروفون غير متاح');
    setState(() => listening = true);
    await speech.listen(
      localeId: 'ar_DZ',
      pauseFor: const Duration(seconds: 3),
      onResult: (result) {
        if (!mounted) return;
        setState(() => heard = result.recognizedWords);
        if (result.finalResult) handleSpeech(result.recognizedWords);
      },
    );
  }

  Future<void> exportList() async {
    final dates = absences.values
        .expand((d) => d.map((e) => e.split('|').first))
        .toSet()
        .toList()
      ..sort();
    final book = Excel.createExcel();
    final sheet = book['Sheet1'];
    sheet.isRTL = true;
    sheet.appendRow([
      TextCellValue('التلميذ'),
      for (final d in dates) ...[
        TextCellValue('$d صباحا'),
        TextCellValue('$d مساءا'),
      ],
      TextCellValue('مجموع الغيابات'),
    ]);
    for (final name in students) {
      final days = absences[name] ?? [];
      sheet.appendRow([
        TextCellValue(name),
        for (final d in dates)
          for (final p in ['am', 'pm'])
            TextCellValue(days.contains('$d|$p') ? 'غائب' : ''),
        IntCellValue(days.length),
      ]);
    }
    final daysOff = holidays;
    if (daysOff.isNotEmpty) {
      final off = book['العطل'];
      off.isRTL = true;
      off.appendRow([TextCellValue('أيام العطل والندوات')]);
      for (final h in daysOff) {
        off.appendRow([TextCellValue(h)]);
      }
    }
    final file = File('${(await getTemporaryDirectory()).path}/غيابات_$today.xlsx');
    await file.writeAsBytes(book.encode()!);
    await Share.shareXFiles([XFile(file.path)]);
  }

  // Fixed Algerian national holidays; other days off are added by the user.
  bool isWorkDay(DateTime d) {
    final date = format(d);
    const national = ['01-01', '01-12', '05-01', '07-05', '11-01'];
    return d.weekday != DateTime.friday &&
        d.weekday != DateTime.saturday &&
        !national.contains(date.substring(5)) &&
        !holidays.contains(date);
  }

  Future<void> addHolidays() async {
    final range = await showDateRangePicker(
        context: context, firstDate: DateTime(2020), lastDate: DateTime(2040));
    if (range == null) return;
    for (var d = range.start;
        !d.isAfter(range.end);
        d = DateTime(d.year, d.month, d.day + 1)) {
      if (!holidays.contains(format(d))) holidays.add(format(d));
    }
    holidays.sort();
    await save();
  }

  void manageDaysOff() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, refresh) => AlertDialog(
            title: const Text('أيام العطل والندوات'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  FilledButton.icon(
                    onPressed: () async {
                      final day = await showDatePicker(
                        context: context,
                        initialDate: DateTime.now(),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2040),
                      );
                      if (day == null) return;
                      if (!holidays.contains(format(day))) holidays.add(format(day));
                      holidays.sort();
                      await save();
                      refresh(() {});
                    },
                    icon: const Icon(Icons.event),
                    label: const Text('إضافة يوم واحد'),
                  ),
                  FilledButton.icon(
                    onPressed: () async {
                      await addHolidays();
                      refresh(() {});
                    },
                    icon: const Icon(Icons.date_range),
                    label: const Text('عطلة من يوم إلى يوم'),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, children: [
                    for (final h in holidays)
                      InputChip(
                        label: Text(h),
                        onDeleted: () {
                          holidays.remove(h);
                          save();
                          refresh(() {});
                        },
                      ),
                  ]),
                ]),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('إغلاق')),
            ],
          ),
        ),
      ),
    );
  }

  // Hours of absence over any set of months (morning 3, evening 2).
  void showHours() {
    const names = ['جانفي', 'فيفري', 'مارس', 'أفريل', 'ماي', 'جوان', 'جويلية',
      'أوت', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
    final start = picked ?? DateTime.now();
    var year = start.year;
    final months = <String>{format(start).substring(0, 7)};
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(builder: (context, refresh) {
          return AlertDialog(
            title: const Text('ساعات الغياب'),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView(shrinkWrap: true, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  TextButton(onPressed: () => refresh(() => year--), child: const Text('السابق')),
                  Text('$year'),
                  TextButton(onPressed: () => refresh(() => year++), child: const Text('التالي')),
                ]),
                Wrap(spacing: 4, children: [
                  for (var m = 1; m <= 12; m++)
                    FilterChip(
                      label: Text(names[m - 1]),
                      selected: months.contains('$year-${'$m'.padLeft(2, '0')}'),
                      onSelected: (on) => refresh(() {
                        final key = '$year-${'$m'.padLeft(2, '0')}';
                        on ? months.add(key) : months.remove(key);
                      }),
                    ),
                ]),
                Text('الأشهر المختارة: ${(months.toList()..sort()).join('، ')}'),
                const Divider(),
                for (final s in students)
                  Builder(builder: (context) {
                    final missed = (absences[s] ?? []).where((e) {
                      final date = e.split('|').first;
                      final d = DateTime.tryParse(date);
                      return months.contains(date.substring(0, 7)) &&
                          d != null && isWorkDay(d);
                    }).toList();
                    final am = missed.where((e) => e.endsWith('|am')).length;
                    final pm = missed.length - am;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(s),
                      subtitle: Text('الغيابات: ${missed.length}  (صباح: $am، مساء: $pm)'),
                      trailing: Text('${am * 3 + pm * 2} سا'),
                    );
                  }),
              ]),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('إغلاق')),
            ],
          );
        }),
      ),
    );
  }

  // Popup with a month selector: class totals, or hours per student.
  void showMonth({required bool hours}) {
    const names = ['جانفي', 'فيفري', 'مارس', 'أفريل', 'ماي', 'جوان', 'جويلية',
      'أوت', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
    final start = picked ?? DateTime.now();
    var month = DateTime(start.year, start.month);
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(builder: (context, refresh) {
          final now = DateTime.now();
          final length = DateTime(month.year, month.month + 1, 0).day;
          final workDays = <String>{};
          for (var day = 1; day <= length; day++) {
            final d = DateTime(month.year, month.month, day);
            if (!d.isAfter(now) && isWorkDay(d)) workDays.add(format(d));
          }
          List<String> missedBy(String name) => (absences[name] ?? [])
              .where((e) => workDays.contains(e.split('|').first))
              .toList();

          final Widget content;
          if (hours) {
            content = ListView(shrinkWrap: true, children: [
              for (final s in students)
                Builder(builder: (context) {
                  final missed = missedBy(s);
                  final am = missed.where((e) => e.endsWith('|am')).length;
                  final pm = missed.length - am;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s),
                    subtitle: Text('الغيابات: ${missed.length}  (صباح: $am، مساء: $pm)'),
                    trailing: Text('${am * 3 + pm * 2} سا'),
                  );
                }),
            ]);
          } else {
            final total = workDays.length * students.length * 2;
            final missed = students.fold<int>(0, (n, s) => n + missedBy(s).length);
            final rate = total == 0 ? 0.0 : (total - missed) * 100 / total;
            Widget line(String text, [Color? color]) => Text(text,
                style: TextStyle(fontSize: 16, height: 1.9, color: color,
                    fontWeight: color == null ? null : FontWeight.bold));
            content = total == 0
                ? line('لا توجد أيام عمل في هذا الشهر إلى اليوم.')
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    line('الحضور الكلي: $total'),
                    line('عدد الغيابات: $missed'),
                    line('الحضور الفعلي: ${total - missed}'),
                    line('نسبة الحضور: ${rate.toStringAsFixed(2)}%', Colors.green),
                    line('نسبة الغياب: ${(100 - rate).toStringAsFixed(2)}%', Colors.red),
                  ]);
          }

          void move(int step) => refresh(
              () => month = DateTime(month.year, month.month + step));

          return AlertDialog(
            title: Text(hours ? 'ساعات الغياب' : 'حصيلة الشهر'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  TextButton(onPressed: () => move(-1), child: const Text('السابق')),
                  Text('${names[month.month - 1]} ${month.year}'),
                  TextButton(onPressed: () => move(1), child: const Text('التالي')),
                ]),
                const Divider(),
                Flexible(child: content),
              ]),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('إغلاق')),
            ],
          );
        }),
      ),
    );
  }

  // Whole month at once: one row per student, one column per day.
  void openMonthTable() {
    const names = ['جانفي', 'فيفري', 'مارس', 'أفريل', 'ماي', 'جوان', 'جويلية',
      'أوت', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
    final start = picked ?? DateTime.now();
    var month = DateTime(start.year, start.month);
    final zoom = TransformationController();
    final viewKey = GlobalKey();
    final tableKey = GlobalKey();
    // Start at the right edge, where the names are.
    var placed = false;
    void place() => WidgetsBinding.instance.addPostFrameCallback((_) {
          final table = tableKey.currentContext?.size;
          final view = viewKey.currentContext?.size;
          if (table == null || view == null) return;
          zoom.value = Matrix4.identity()..translate(view.width - table.width);
        });
    Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(builder: (context, refresh) {
          final length = DateTime(month.year, month.month + 1, 0).day;
          final days = [
            for (var d = 1; d <= length; d++) DateTime(month.year, month.month, d)
          ];
          final work = days.where(isWorkDay).length;
          // Blue: Friday and Saturday. Yellow: holidays and seminars.
          Color? dayColor(DateTime d) {
            if (d.weekday == DateTime.friday || d.weekday == DateTime.saturday) {
              return Colors.blue.shade300;
            }
            return isWorkDay(d) ? null : Colors.yellow.shade600;
          }
          Widget square(DateTime d, String text, {bool absent = false}) {
            final color = absent ? Colors.red.shade600 : dayColor(d);
            return Container(
              width: 34,
              height: 40,
              alignment: Alignment.center,
              color: color,
              child: Text(text, style: color == null
                  ? null
                  : TextStyle(color: absent ? Colors.white : Colors.black)),
            );
          }
          String mark(String name, DateTime d) {
            if (!isWorkDay(d)) return 'ع';
            final date = format(d);
            final list = absences[name] ?? [];
            final am = list.contains('$date|am');
            final pm = list.contains('$date|pm');
            if (am || pm) return [if (am) 'ص', if (pm) 'م'].join(' ');
            return date.compareTo(today) > 0 ? '' : '✓';
          }
          void move(int step) => refresh(
              () => month = DateTime(month.year, month.month + step));

          if (!placed) {
            placed = true;
            place();
          }

          return Scaffold(
            appBar: AppBar(title: Text('${names[month.month - 1]} ${month.year}')),
            body: Column(children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                TextButton(onPressed: () => move(-1), child: const Text('الشهر السابق')),
                TextButton(onPressed: () => move(1), child: const Text('الشهر التالي')),
              ]),
              Text('أيام العمل: $work    أيام بدون عمل: ${length - work}'),
              const Text('✓ حاضر   ص غياب صباحا   م غياب مساءا   ع بدون عمل'),
              Expanded(
                child: InteractiveViewer(
                  key: viewKey,
                  transformationController: zoom,
                  constrained: false,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  minScale: 0.25,
                  maxScale: 3,
                  child: DataTable(
                      key: tableKey,
                      columnSpacing: 4,
                      columns: [
                        const DataColumn(label: Text('التلميذ')),
                        for (final d in days) DataColumn(label: square(d, '${d.day}')),
                      ],
                      rows: [
                        for (final s in students)
                          DataRow(cells: [
                            DataCell(Text('${students.indexOf(s) + 1} - $s')),
                            for (final d in days)
                              DataCell(square(d, mark(s, d),
                                  absent: isWorkDay(d) &&
                                      (mark(s, d).contains('ص') ||
                                          mark(s, d).contains('م')))),
                          ]),
                      ],
                    ),
                ),
              ),
            ]),
          );
        }),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
            titleSpacing: 0,
            title: const FittedBox(fit: BoxFit.scaleDown, child: Text('تسجيل الغيابات')),
            actions: [
          IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'أيام العطل والندوات',
              onPressed: manageDaysOff),
          IconButton(
              icon: const Icon(Icons.share),
              tooltip: 'تصدير',
              onPressed: students.isEmpty ? null : exportList),
        ]),
        bottomNavigationBar: const DateFooter(scrolling: true),
        floatingActionButton: classes.isEmpty
            ? null
            : FloatingActionButton.extended(
                onPressed: listen,
                icon: Icon(listening ? Icons.stop : Icons.mic),
                label: Text(listening ? 'إيقاف' : 'سجل بالصوت'),
              ),
        body: classes.isEmpty
            ? Center(
                child: FilledButton.icon(
                    onPressed: () => importList(),
                    icon: const Icon(Icons.group_add),
                    label: const Text('استيراد قائمة التلاميذ')))
            : Column(children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: pickDate,
                          icon: const Icon(Icons.calendar_month),
                          label: Text(picked == null ? 'اليوم: $shown' : shown),
                        ),
                        PopupMenuButton<int>(
                          onSelected: (v) {
                            if (v == -1) {
                              importList();
                            } else if (v == -3) {
                              deleteClass();
                            } else if (v == -4) {
                              addStudent();
                            } else if (v == -5) {
                              removeStudent();
                            } else {
                              setState(() => useClass(v));
                              save();
                            }
                          },
                          itemBuilder: (_) => [
                            for (var i = 0; i < classes.length; i++)
                              CheckedPopupMenuItem(
                                  value: i,
                                  checked: i == current,
                                  child: Text('${classes[i]['name']}')),
                            const PopupMenuDivider(),
                            const PopupMenuItem(value: -1, child: Text('إضافة قسم جديد')),
                            const PopupMenuItem(value: -4, child: Text('إضافة اسم إلى القائمة')),
                            const PopupMenuItem(value: -5, child: Text('حذف اسم من القائمة')),
                            const PopupMenuItem(value: -3, child: Text('حذف هذا القسم')),
                          ],
                          child: Chip(
                            avatar: const Icon(Icons.group_add),
                            label: Text('${classes[current]['name']} ▾'),
                          ),
                        ),
                      ],
                    ),
                    Text(heard),
                  ]),
                ),
                Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                  OutlinedButton.icon(
                    onPressed: openMonthTable,
                    icon: const Icon(Icons.calendar_view_month),
                    label: const Text('إظهار الشهر'),
                  ),
                  FilledButton.icon(
                    onPressed: () => showMonth(hours: false),
                    icon: const Icon(Icons.bar_chart),
                    label: const Text('حصيلة الشهر'),
                  ),
                  IconButton.filledTonal(
                    onPressed: showHours,
                    icon: const Icon(Icons.access_time),
                    tooltip: 'ساعات الغياب',
                  ),
                ]),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.only(bottom: 90),
                    itemCount: students.length,
                    itemBuilder: (context, i) {
                      final name = students[i];
                      final total = absences[name]?.length ?? 0;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                        child: Row(children: [
                          Expanded(child: Text('${i + 1} - $name  ($total)')),
                          box(name, 'am', 'ص'),
                          box(name, 'pm', 'م'),
                        ]),
                      );
                    },
                  ),
                ),
              ]),
      ),
    );
  }
}
