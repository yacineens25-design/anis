import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart' hide Border, BorderStyle;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

const signs = {'-': Colors.red, '+': Colors.green, '=': Colors.amber};

class StudentNotesPage extends StatefulWidget {
  const StudentNotesPage({super.key});
  @override
  State<StudentNotesPage> createState() => _StudentNotesState();
}

class _StudentNotesState extends State<StudentNotesPage> {
  List<Map<String, dynamic>> classes = [];
  int current = 0;
  DateTime day = DateTime.now();

  String get date => day.toIso8601String().substring(0, 10);
  List get students => classes[current]['students'] as List;
  Map get marks => classes[current]['marks'] as Map;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<File> dataFile() async => File(
      '${(await getApplicationDocumentsDirectory()).path}/student_notes.json');

  Future<void> load() async {
    try {
      final data = jsonDecode(await (await dataFile()).readAsString()) as Map;
      if (!mounted) return;
      setState(() {
        classes = [
          for (final c in data['classes'] as List)
            Map<String, dynamic>.from(c as Map)
        ];
        current = data['current'] as int;
        // Older marks used a cross: show them as a minus.
        for (final c in classes) {
          for (final days in (c['marks'] as Map).values) {
            (days as Map).updateAll((k, v) => v == '×' ? '-' : v);
          }
        }
      });
    } catch (_) {}
  }

  Future<void> change(VoidCallback fn) async {
    setState(fn);
    await (await dataFile()).writeAsString(
        jsonEncode({'classes': classes, 'current': current}), flush: true);
  }

  Future<String?> ask(String title, [String initial = '']) {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: TextFormField(
            initialValue: initial,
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
  }

  Future<String?> choose(String title, List<String> options) =>
      showDialog<String>(
        context: context,
        builder: (d) => SimpleDialog(title: Text(title), children: [
          for (final o in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, o),
              child: Text(o,
                  style: TextStyle(fontSize: 20, color: signs[o])),
            ),
        ]),
      );

  Future<void> importClass() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
      final bytes = picked?.files.single.bytes;
      if (bytes == null) return;
      final rows = Excel.decodeBytes(bytes)
          .tables
          .values
          .first
          .rows
          .map((r) => r.map((c) => c?.value?.toString().trim() ?? '').toList())
          .toList();
      final title = RegExp('اللقب|الاسم|الإسم|التلميذ|nom|name',
          caseSensitive: false);
      final header = rows.indexWhere(
          (r) => r.any((v) => v.length < 30 && title.hasMatch(v)));
      final columns = <int>[];
      if (header >= 0) {
        for (var c = 0; c < rows[header].length; c++) {
          if (title.hasMatch(rows[header][c])) columns.add(c);
        }
      }
      final names = <String>[];
      for (final row in rows.skip(header + 1)) {
        final used = columns.isNotEmpty
            ? columns.map((c) => c < row.length ? row[c] : '')
            : row.where((v) => double.tryParse(v) == null).take(1);
        var name = used.where((v) => v.isNotEmpty).join(' ');
        if (name.isEmpty) continue;
        if (names.contains(name)) name = '$name (${names.length + 1})';
        names.add(name);
      }
      if (names.isEmpty || !mounted) return;
      final label = await ask('اسم القسم', 'القسم ${classes.length + 1}');
      if (label == null) return;
      await change(() {
        classes.add({'name': label, 'students': names, 'marks': {}});
        current = classes.length - 1;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذر الاستيراد: $e')));
      }
    }
  }

  Future<void> manage(String action) async {
    if (action == 'class') return importClass();
    if (action == 'add') {
      final name = await ask('اسم التلميذ ولقبه');
      if (name == null || name.isEmpty || students.contains(name)) return;
      return change(() => students.add(name));
    }
    final student = action == 'remove'
        ? await choose('اختر التلميذ', List<String>.from(students))
        : null;
    if (action == 'remove' && student == null) return;
    if (!mounted) return;
    final what = student ?? '${classes[current]['name']}';
    if (await choose('حذف $what وملاحظاته؟', ['حذف', 'إلغاء']) != 'حذف') return;
    await change(() {
      if (student != null) {
        students.remove(student);
        marks.remove(student);
      } else {
        classes.removeAt(current);
        current = 0;
      }
    });
  }

  Future<void> setMark(String student, String? value) => change(() {
        final days = marks.putIfAbsent(student, () => {}) as Map;
        if (value == null || value.isEmpty) {
          days.remove(date);
        } else {
          days[date] = value;
        }
      });

  void summary() {
    var month = DateTime(day.year, day.month);
    showDialog<void>(
      context: context,
      builder: (d) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(builder: (context, refresh) {
          final key = month.toIso8601String().substring(0, 7);
          void move(int step) => refresh(
              () => month = DateTime(month.year, month.month + step));
          return AlertDialog(
            title: const Text('حوصلة الشهر'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                          onPressed: () => move(-1),
                          child: const Text('السابق')),
                      Text('${month.month}/${month.year}'),
                      TextButton(
                          onPressed: () => move(1),
                          child: const Text('التالي')),
                    ]),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final s in students)
                      Builder(builder: (context) {
                        final values = ((marks[s] ?? {}) as Map)
                            .entries
                            .where((e) => '${e.key}'.startsWith(key))
                            .map((e) => '${e.value}')
                            .toList();
                        return ListTile(
                          title: Text('$s'),
                          subtitle: Row(children: [
                            for (final sign in signs.entries)
                              Padding(
                                padding: const EdgeInsets.only(left: 16),
                                child: Text(
                                    '${values.where((v) => v == sign.key).length} ${sign.key}',
                                    style: TextStyle(
                                        color: sign.value, fontSize: 18)),
                              ),
                          ]),
                        );
                      }),
                  ]),
                ),
              ]),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(d),
                  child: const Text('إغلاق')),
            ],
          );
        }),
      ),
    );
  }

  Future<void> editNote(String student, String old) async {
    final text = await ask(student, old);
    if (text != null) await setMark(student, text);
  }

  void showNote(String student, String note) {
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(student, textDirection: TextDirection.rtl),
        content: SingleChildScrollView(
            child: Text(note, textDirection: TextDirection.rtl)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('إغلاق')),
        ],
      ),
    );
  }

  Widget square(String student) {
    final value = '${(marks[student] as Map?)?[date] ?? ''}';
    return InkWell(
      onLongPress: () async {
        final chosen = await choose(student, [...signs.keys, 'مسح']);
        if (chosen != null) {
          await setMark(student, chosen == 'مسح' ? null : chosen);
        }
      },
      // A written note: one tap shows it all, two taps edit it.
      onTap: () {
        if (value.isEmpty || signs.containsKey(value)) {
          editNote(student, '');
        } else {
          showNote(student, value);
        }
      },
      onDoubleTap: value.isEmpty || signs.containsKey(value)
          ? null
          : () => editNote(student, value),
      child: Container(
        width: 48,
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: signs[value],
          border: Border.all(color: Theme.of(context).colorScheme.outline),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: signs.containsKey(value) ? 24 : 10,
                color: signs.containsKey(value) ? Colors.white : null)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('ملاحظات التلاميذ')),
        body: classes.isEmpty
            ? Center(
                child: FilledButton.icon(
                    onPressed: importClass,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('استيراد قائمة التلاميذ')))
            : Column(children: [
                Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () async {
                          final chosen = await showDatePicker(
                              context: context,
                              initialDate: day,
                              firstDate: DateTime(2020),
                              lastDate: DateTime.now());
                          if (chosen != null) setState(() => day = chosen);
                        },
                        child: Text(date),
                      ),
                      FilledButton(
                          onPressed: summary,
                          child: const Text('حوصلة الشهر')),
                      PopupMenuButton<int>(
                        onSelected: (i) => change(() => current = i),
                        itemBuilder: (_) => [
                          for (var i = 0; i < classes.length; i++)
                            PopupMenuItem(
                                value: i,
                                child: Text('${classes[i]['name']}')),
                        ],
                        child: Chip(
                            label: Text('${classes[current]['name']} ▾')),
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.manage_accounts),
                        onSelected: manage,
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                              value: 'class', child: Text('إضافة قسم')),
                          PopupMenuItem(
                              value: 'delete', child: Text('حذف هذا القسم')),
                          PopupMenuItem(
                              value: 'add', child: Text('إضافة تلميذ')),
                          PopupMenuItem(
                              value: 'remove', child: Text('حذف تلميذ')),
                        ],
                      ),
                    ]),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(8),
                    itemCount: students.length,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: [
                        square('${students[i]}'),
                        const SizedBox(width: 10),
                        Expanded(child: Text('${i + 1} - ${students[i]}')),
                      ]),
                    ),
                  ),
                ),
              ]),
      ),
    );
  }
}
