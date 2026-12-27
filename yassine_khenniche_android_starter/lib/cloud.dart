import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:path_provider/path_provider.dart';

const _webClientId =
    '7546528442-8bv8dnl68e60jafkgvj8h97bildp2e8f.apps.googleusercontent.com';
const _scopes = ['https://www.googleapis.com/auth/drive.appdata'];
const _files = 'https://www.googleapis.com/drive/v3/files';
// The lock code and private keys stay on the phone.
const _skip = ['pin.txt', 'gemini.json', 'cloud.json', 'flutter_assets'];

GoogleSignInAccount? _account;
bool _ready = false;
bool _busy = false;

Future<Directory> _root() => getApplicationDocumentsDirectory();

Future<Map<String, dynamic>> _state() async {
  try {
    return jsonDecode(await File('${(await _root()).path}/cloud.json')
        .readAsString()) as Map<String, dynamic>;
  } catch (_) {
    return {};
  }
}

Future<void> _keep(Map<String, dynamic> state) async =>
    File('${(await _root()).path}/cloud.json')
        .writeAsString(jsonEncode(state), flush: true);

// interactive: the person pressed a button, so Google may show its windows.
Future<String> _token(bool interactive) async {
  final google = GoogleSignIn.instance;
  if (!_ready) {
    await google.initialize(serverClientId: _webClientId);
    _ready = true;
  }
  _account ??= await google.attemptLightweightAuthentication();
  if (_account == null && interactive) {
    _account = await google.authenticate(scopeHint: _scopes);
  }
  final client = _account?.authorizationClient;
  if (client == null) throw Exception('لم يتم تسجيل الدخول');
  var auth = await client.authorizationForScopes(_scopes);
  if (auth == null && interactive) {
    auth = await client.authorizeScopes(_scopes);
  }
  if (auth == null) throw Exception('لم تمنح الصلاحية');
  return auth.accessToken;
}

Future<List<int>> _call(String token, String method, String url,
    {List<int>? body, String? type}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse(url));
    request.headers.set('Authorization', 'Bearer $token');
    if (type != null) request.headers.set('Content-Type', type);
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    final response = await request.close();
    final data = await response.fold<List<int>>([], (all, part) => all..addAll(part));
    if (response.statusCode >= 300) {
      throw Exception('${response.statusCode}: ${utf8.decode(data)}');
    }
    return data;
  } finally {
    client.close();
  }
}

// Newest first.
Future<List<dynamic>> _copies(String token) async => (jsonDecode(utf8.decode(
        await _call(token, 'GET',
            '$_files?spaces=appDataFolder&orderBy=createdTime%20desc&fields=files(id,createdTime)')))
    as Map)['files'] as List;

Future<Map<String, File>> _localFiles() async {
  final root = await _root();
  final found = <String, File>{};
  for (final file in root.listSync(recursive: true).whereType<File>()) {
    final name = file.path.substring(root.path.length + 1);
    if (name.endsWith('.tmp') || _skip.contains(name.split('/').first)) continue;
    found[name] = file;
  }
  return found;
}

String _signature(Map<String, File> files) => (files.entries
        .map((e) {
          final s = e.value.statSync();
          return '${e.key}:${s.size}:${s.modified.millisecondsSinceEpoch}';
        })
        .toList()
      ..sort())
    .join('|');

Future<void> _upload(String token, {bool force = false}) async {
  final state = await _state();
  final files = await _localFiles();
  final signature = _signature(files);
  if (!force && signature == state['sig']) return;
  final archive = zip.Archive();
  for (final e in files.entries) {
    final bytes = e.value.readAsBytesSync();
    archive.addFile(zip.ArchiveFile(e.key, bytes.length, bytes));
  }
  final meta = jsonEncode(
      {'name': 'yacine_backup.zip', 'parents': ['appDataFolder']});
  final body = <int>[
    ...utf8.encode('--yk\r\nContent-Type: application/json; charset=UTF-8'
        '\r\n\r\n$meta\r\n--yk\r\nContent-Type: application/zip\r\n\r\n'),
    ...zip.ZipEncoder().encode(archive)!,
    ...utf8.encode('\r\n--yk--'),
  ];
  await _call(token, 'POST',
      'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart',
      body: body, type: 'multipart/related; boundary=yk');
  // Keep the three newest copies.
  for (final old in (await _copies(token)).skip(3)) {
    await _call(token, 'DELETE', '$_files/${old['id']}');
  }
  await _keep({...state, 'on': true, 'sig': signature,
    'time': DateTime.now().toString().substring(0, 16)});
}

Future<void> _restore(String token, String id) async {
  final root = await _root();
  final archive = zip.ZipDecoder()
      .decodeBytes(await _call(token, 'GET', '$_files/$id?alt=media'));
  for (final item in archive.files) {
    final name = item.name;
    // Nothing may be written outside the app's folder.
    if (!item.isFile || name.startsWith('/') ||
        name.split('/').contains('..') ||
        _skip.contains(name.split('/').first)) {
      continue;
    }
    final file = File('${root.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(item.content as List<int>, flush: true);
  }
}

// Called when the app opens or goes to the background.
Future<void> cloudAutoSave() async {
  if (_busy || (await _state())['on'] != true) return;
  _busy = true;
  try {
    await _upload(await _token(false));
  } catch (_) {
    // No internet or not signed in: the next time will try again.
  } finally {
    _busy = false;
  }
}

Future<String?> _ask(BuildContext context, String title,
        Map<String, String> options) =>
    showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: Text(title, textDirection: TextDirection.rtl),
        children: [
          for (final o in options.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, o.key),
              child: Text(o.value, textDirection: TextDirection.rtl),
            ),
        ],
      ),
    );

Future<void> accountMenu(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));
  final state = await _state();
  if (!context.mounted) return;
  try {
    if (state['on'] != true) {
      final token = await _token(true);
      final copies = await _copies(token);
      if (copies.isNotEmpty) {
        if (!context.mounted) return;
        // Never overwrite a saved copy before the person chooses.
        final choice = await _ask(context, 'وجدنا نسخة محفوظة في حسابك', {
          'restore': 'استرجاع ملفاتي من الحساب',
          'replace': 'حفظ ملفات هذا الهاتف بدلا منها',
        });
        if (choice == null) return;
        if (choice == 'restore') {
          await _restore(token, copies.first['id'] as String);
          await _keep({'on': true});
          return say('تم الاسترجاع. أغلق التطبيق ثم افتحه');
        }
      }
      await _upload(token, force: true);
      return say('تم ربط الحساب وحفظ الملفات');
    }
    final choice = await _ask(context, 'آخر حفظ: ${state['time'] ?? '-'}', {
      'save': 'حفظ الآن',
      'restore': 'استرجاع من الحساب',
      'out': 'تسجيل الخروج',
    });
    if (choice == null) return;
    if (choice == 'out') {
      await _keep({});
      if (_ready) await GoogleSignIn.instance.signOut();
      _account = null;
      return say('تم تسجيل الخروج. ملفاتك باقية في الهاتف');
    }
    final token = await _token(true);
    if (choice == 'save') {
      await _upload(token, force: true);
      return say('تم الحفظ في حسابك');
    }
    final copies = await _copies(token);
    if (copies.isEmpty || !context.mounted) return say('لا توجد نسخة محفوظة');
    final picked = await _ask(context, 'اختر النسخة', {
      for (final c in copies)
        '${c['id']}': DateTime.parse('${c['createdTime']}')
            .toLocal().toString().substring(0, 16),
    });
    if (picked == null) return;
    await _restore(token, picked);
    say('تم الاسترجاع. أغلق التطبيق ثم افتحه');
  } catch (e) {
    say('تعذرت العملية: $e');
  }
}
