import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:timezone/timezone.dart' as tz;

import 'student_notes.dart';

final FlutterLocalNotificationsPlugin _alerts = FlutterLocalNotificationsPlugin();

class NotesPage extends StatefulWidget {
  const NotesPage({super.key});
  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  final stt.SpeechToText speech = stt.SpeechToText();
  List<Map<String, dynamic>> notes = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    speech.cancel();
    super.dispose();
  }

  Future<File> dataFile() async =>
      File('${(await getApplicationDocumentsDirectory()).path}/notes.json');

  Future<void> load() async {
    try {
      final data = jsonDecode(await (await dataFile()).readAsString()) as List;
      if (!mounted) return;
      setState(() =>
          notes = [for (final n in data) Map<String, dynamic>.from(n as Map)]);
    } catch (_) {}
  }

  Future<void> save() async =>
      (await dataFile()).writeAsString(jsonEncode(notes), flush: true);

  void say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> prepare() => _alerts.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher')));

  // A failed cancel must not stop the new reminder from being set.
  Future<void> cancelReminder(int id) async {
    try {
      await prepare();
      await _alerts.cancel(id);
    } catch (e) {
      say('تعذر إلغاء التذكير القديم: $e');
    }
  }

  Future<bool> schedule(int id, String text, DateTime when) async {
    try {
      await prepare();
      final allowed = await _alerts
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      if (allowed == false) {
        say('اسمح للتطبيق بالإشعارات من إعدادات الهاتف');
        return false;
      }
      await _alerts.zonedSchedule(
        id,
        'تذكير',
        text,
        tz.TZDateTime.from(when, tz.UTC),
        const NotificationDetails(
          android: AndroidNotificationDetails('notes', 'تذكير الملاحظات',
              importance: Importance.max, priority: Priority.high),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      return true;
    } catch (e) {
      say('تعذر ضبط التذكير: $e');
      return false;
    }
  }

  Future<DateTime?> pickTime() async {
    final now = DateTime.now();
    final day = await showDatePicker(
        context: context,
        initialDate: now,
        firstDate: now,
        lastDate: DateTime(now.year + 5));
    if (day == null || !mounted) return null;
    final time =
        await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (time == null) return null;
    return DateTime(day.year, day.month, day.day, time.hour, time.minute);
  }

  Future<void> edit([Map<String, dynamic>? note]) async {
    final text = TextEditingController(text: note?['text'] ?? '');
    DateTime? when = DateTime.tryParse(note?['remind'] ?? '');
    var listening = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (context, refresh) => AlertDialog(
            title: const Text('ملاحظة'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                    controller: text,
                    minLines: 3,
                    maxLines: 8,
                    decoration: const InputDecoration(hintText: 'اكتب هنا')),
                TextButton.icon(
                  icon: Icon(listening ? Icons.stop : Icons.mic),
                  label: Text(listening ? 'إيقاف' : 'كتابة بالصوت'),
                  onPressed: () async {
                    if (listening) {
                      await speech.stop();
                      refresh(() => listening = false);
                      return;
                    }
                    if (!await speech.initialize()) {
                      return say('الميكروفون غير متاح');
                    }
                    final before = text.text;
                    refresh(() => listening = true);
                    await speech.listen(
                      localeId: 'ar_DZ',
                      onResult: (r) {
                        if (!context.mounted) return;
                        text.text = '$before ${r.recognizedWords}'.trim();
                        if (r.finalResult) refresh(() => listening = false);
                      },
                    );
                  },
                ),
                SwitchListTile(
                  title: const Text('ذكرني'),
                  subtitle: Text(when == null
                      ? 'بدون تذكير'
                      : when.toString().substring(0, 16)),
                  value: when != null,
                  onChanged: (v) async {
                    final chosen = v ? await pickTime() : null;
                    refresh(() => when = chosen);
                  },
                ),
              ]),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(d),
                  child: const Text('إلغاء')),
              FilledButton(
                  onPressed: () => Navigator.pop(d, true),
                  child: const Text('حفظ')),
            ],
          ),
        ),
      ),
    );
    await speech.cancel();
    final value = text.text.trim();
    if (ok != true || value.isEmpty || !mounted) return;
    final id = note?['id'] as int? ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final saved = <String, dynamic>{
      'id': id,
      'text': value,
      'remind': when?.toIso8601String(),
    };
    setState(() {
      final i = notes.indexWhere((n) => n['id'] == id);
      if (i < 0) {
        notes.insert(0, saved);
      } else {
        notes[i] = saved;
      }
    });
    await save();
    if (note?['remind'] != null) await cancelReminder(id);
    final time = when;
    if (time != null) {
      if (!time.isAfter(DateTime.now())) {
        say('وقت التذكير قد مضى');
      } else if (await schedule(id, value, time)) {
        say('تم ضبط التذكير: ${time.toString().substring(0, 16)}');
      }
    }
  }

  Future<void> remove(Map<String, dynamic> note) async {
    setState(() => notes.remove(note));
    await save();
    if (note['remind'] != null) await cancelReminder(note['id'] as int);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('الملاحظات'), actions: [
          TextButton.icon(
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(
                  builder: (_) => const StudentNotesPage())),
              icon: const Icon(Icons.groups),
              label: const Text('قائمة التلاميذ')),
        ]),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: () => edit(),
            icon: const Icon(Icons.add),
            label: const Text('ملاحظة جديدة')),
        body: notes.isEmpty
            ? const Center(child: Text('لا توجد ملاحظات'))
            : ListView(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 90),
                children: [
                  for (final note in notes)
                    Card(
                      child: ListTile(
                        title: Text('${note['text']}'),
                        subtitle: note['remind'] == null
                            ? null
                            : Text(
                                'تذكير: ${'${note['remind']}'.substring(0, 16).replaceFirst('T', ' ')}'),
                        onTap: () => edit(note),
                        trailing: IconButton(
                            icon: const Icon(Icons.delete),
                            onPressed: () => remove(note)),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
