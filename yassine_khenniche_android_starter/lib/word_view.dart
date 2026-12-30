import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:xml/xml.dart' as x;

import 'word_edit.dart';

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

  // Floating tables are written before the text shown above them. Their
  // height on the page is noted so they can be put back in place.
  Map<String, List<Object>> floatingTables(List<int> bytes) {
    final entry = zip.ZipDecoder()
        .decodeBytes(bytes)
        .findFile('word/document.xml')!;
    final xml =
        x.XmlDocument.parse(utf8.decode(entry.content as List<int>));
    final found = <String, List<Object>>{};
    var index = 0;
    for (final table in xml.descendants
        .whereType<x.XmlElement>()
        .where((e) => e.name.local == 'tbl')) {
      final position = table.childElements
          .where((e) => e.name.local == 'tblPr')
          .expand((e) => e.childElements)
          .where((e) => e.name.local == 'tblpPr')
          .firstOrNull;
      if (position != null) {
        String read(String name) => position.attributes
            .where((a) => a.name.local == name)
            .map((a) => a.value)
            .join();
        // 15 twips are one screen pixel.
        found['$index'] = [
          (int.tryParse(read('tblpY')) ?? 0) / 15,
          read('vertAnchor'),
        ];
      }
      index++;
    }
    return found;
  }

  Future<void> load() async {
    try {
      final zipLib = await rootBundle.loadString('assets/jszip.min.js');
      final docLib = await rootBundle.loadString('assets/docx-preview.min.js');
      final bytes = await widget.file.readAsBytes();
      final data = base64Encode(bytes);
      final floating = jsonEncode(floatingTables(bytes));
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.enableZoom(true);
      await web.loadHtmlString('''
<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>body{margin:0;background:#888;direction:ltr}#msg{padding:20px;font-size:18px}
#doc{width:max-content}
.docx-wrapper{align-items:flex-start!important;padding:8px!important}
.docx-wrapper>section.docx{margin-bottom:8px!important}</style>
<script>$zipLib</script><script>$docLib</script></head>
<body><div id="msg">...</div><div id="doc"></div><script>
var bytes=Uint8Array.from(atob("$data"),function(c){return c.charCodeAt(0)});
var msg=document.getElementById("msg");
docx.renderAsync(bytes,document.getElementById("doc"),null,
  {experimental:true,breakPages:true,renderHeaders:true,renderFooters:true})
.then(function(){
  msg.remove();
  var floating=$floating;
  var tables=document.querySelectorAll("#doc article table");
  if(!tables.length){tables=document.querySelectorAll("#doc table");}
  Object.keys(floating).reverse().forEach(function(key){
    var t=tables[key];if(!t){return;}
    var y=floating[key][0],anchor=floating[key][1];
    t.style.cssFloat="none";
    var page=t.closest("section");
    var limit=(anchor==="page"||anchor==="margin")&&page
      ?page.getBoundingClientRect().top+y:t.getBoundingClientRect().top+y;
    var last=null,next=t.nextElementSibling;
    while(next&&next.tagName==="P"&&next.getBoundingClientRect().top<limit){
      last=next;next=next.nextElementSibling;
    }
    if(last){last.after(t);}
  });
  // Fit the whole page, including anything sticking out on either side.
  setTimeout(function(){
    var d=document.getElementById("doc"),left=0,right=d.scrollWidth;
    d.querySelectorAll("section.docx,table,img").forEach(function(e){
      var r=e.getBoundingClientRect();
      left=Math.min(left,r.left);right=Math.max(right,r.right);
    });
    d.style.marginLeft=(-left)+"px";
    var fit=document.documentElement.clientWidth/(right-left+8);
    if(fit<1){d.style.zoom=fit;}
  },400);
})
.catch(function(e){msg.textContent="تعذرت قراءة الملف: "+e});
</script></body></html>''');
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.file.uri.pathSegments.last),
          actions: [
            IconButton(
              icon: const Icon(Icons.edit),
              tooltip: 'تعديل',
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => WordEditScreen(file: widget.file))),
            ),
          ]),
      body: error.isEmpty
          ? WebViewWidget(controller: web)
          : Center(child: Text('تعذرت قراءة الملف:\n$error')),
    );
  }
}
