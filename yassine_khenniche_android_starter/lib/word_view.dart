import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

// Draws the Word pages (fonts, tables, pictures) with docx-preview, offline.
class WordScreen extends StatefulWidget {
  const WordScreen({super.key, required this.file});
  final File file;
  @override
  State<WordScreen> createState() => _WordScreenState();
}

class _WordScreenState extends State<WordScreen> {
  final WebViewController web = WebViewController();
  String error = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final zipLib = await rootBundle.loadString('assets/jszip.min.js');
      final docLib = await rootBundle.loadString('assets/docx-preview.min.js');
      final data = base64Encode(await widget.file.readAsBytes());
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.enableZoom(true);
      await web.loadHtmlString('''
<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=840">
<style>body{margin:0;background:#888}#msg{padding:20px;font-size:28px}</style>
<script>$zipLib</script><script>$docLib</script></head>
<body><div id="msg">...</div><div id="doc"></div><script>
var bytes=Uint8Array.from(atob("$data"),function(c){return c.charCodeAt(0)});
var msg=document.getElementById("msg");
docx.renderAsync(bytes,document.getElementById("doc"),null,
  {experimental:true,breakPages:true,renderHeaders:true,renderFooters:true})
.then(function(){msg.remove()})
.catch(function(e){msg.textContent="تعذرت قراءة الملف: "+e});
</script></body></html>''');
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.file.uri.pathSegments.last)),
      body: error.isEmpty
          ? WebViewWidget(controller: web)
          : Center(child: Text('تعذرت قراءة الملف:\n$error')),
    );
  }
}
