import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:xml/xml.dart' as x;

import 'word_edit.dart';

// Draws the Word pages (fonts, tables, pictures) with docx-preview, offline.
// Makes every word tappable and reports where the tapped word is.
const _editJs = r'''
function yNorm(t){return t.replace(/\s+/g,"");}
function yPrepare(){
  document.querySelectorAll("#doc article p").forEach(function(p){
    var w=document.createTreeWalker(p,NodeFilter.SHOW_TEXT),nodes=[];
    while(w.nextNode()){nodes.push(w.currentNode);}
    nodes.forEach(function(n){
      if(!yNorm(n.textContent)){return;}
      var f=document.createDocumentFragment();
      n.textContent.split(/(\s+)/).forEach(function(part){
        if(!part){return;}
        if(!yNorm(part)){f.appendChild(document.createTextNode(part));return;}
        var s=document.createElement("span");s.className="yw";s.textContent=part;
        f.appendChild(s);
      });
      n.replaceWith(f);
    });
  });
}
document.addEventListener("click",function(e){
  var hit=e.target.closest(".yw");if(!hit){return;}
  var p=hit.closest("p"),spans=Array.from(p.querySelectorAll(".yw"));
  var full=p.textContent,pos=[],from=0;
  spans.forEach(function(s){
    var at=full.indexOf(s.textContent,from);pos.push(at);from=at+s.textContent.length;
  });
  var a=spans.indexOf(hit),b=a;
  while(a>0&&pos[a-1]+spans[a-1].textContent.length===pos[a]){a--;}
  while(b<spans.length-1&&pos[b]+spans[b].textContent.length===pos[b+1]){b++;}
  window.ySel=spans.slice(a,b+1);
  var word=window.ySel.map(function(s){return s.textContent;}).join("");
  var text=yNorm(full);
  var all=Array.from(document.querySelectorAll("#doc article p"))
    .filter(function(q){return yNorm(q.textContent)===text;});
  Edit.postMessage(JSON.stringify({text:text,n:all.indexOf(p),
    start:yNorm(full.slice(0,pos[a])).length,word:word}));
});
// Arabic paragraphs read right to left; tables follow the Word settings.
function yFormat(tables){
  document.querySelectorAll("#doc p").forEach(function(p){
    if(!/[\u0600-\u06FF]/.test(p.textContent)){return;}
    p.dir="rtl";p.style.direction="rtl";p.style.unicodeBidi="isolate";
    var a=getComputedStyle(p).textAlign;
    if(a!=="center"&&a!=="justify"){p.style.textAlign="right";}
  });
  var found=document.querySelectorAll("#doc article table");
  if(!found.length){found=document.querySelectorAll("#doc table");}
  found.forEach(function(t,i){
    var info=tables[i];if(!info){return;}
    t.dir=info.rtl?"rtl":"ltr";t.style.direction=t.dir;
    var cols=t.querySelectorAll(":scope > colgroup > col");
    if(info.widths.length&&cols.length===info.widths.length){
      var total=0;
      cols.forEach(function(c,k){c.style.width=info.widths[k]+"px";total+=info.widths[k];});
      t.style.tableLayout="fixed";t.style.width=total+"px";
    }
  });
}
function yReplace(v){
  window.ySel.forEach(function(s,i){s.textContent=i?"":v;});
}
''';

class WordScreen extends StatefulWidget {
  const WordScreen({super.key, required this.file});
  final File file;
  @override
  State<WordScreen> createState() => _WordScreenState();
}

class _WordScreenState extends State<WordScreen> {
  final WebViewController web = WebViewController();
  String error = '';
  List<int> current = []; // the document with the edits
  File? copy; // edits are saved here; the original stays untouched

  @override
  void initState() {
    super.initState();
    load();
  }

  static final _space = RegExp(r'\s');

  Future<void> editWord(String message) async {
    final info = jsonDecode(message) as Map;
    final old = '${info['word']}';
    var value = old;
    final result = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        content: TextFormField(
            initialValue: old,
            autofocus: true,
            textDirection: TextDirection.rtl,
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
    try {
      if (!await apply(info['text'] as String, info['n'] as int,
          info['start'] as int, old.length, result)) {
        return say('لا يمكن تعديل هذا الموضع');
      }
      await web.runJavaScript('yReplace(${jsonEncode(result)})');
    } catch (e) {
      say('تعذر التعديل: $e');
    }
  }

  // Replaces one word inside its text pieces, keeping each piece's style.
  Future<bool> apply(
      String text, int n, int start, int length, String value) async {
    final archive = zip.ZipDecoder().decodeBytes(current);
    final xml = x.XmlDocument.parse(utf8.decode(
        archive.findFile('word/document.xml')!.content as List<int>));
    List<x.XmlElement> pieces(x.XmlElement p) => p.descendants
        .whereType<x.XmlElement>()
        .where((t) =>
            t.name.local == 't' &&
            t.ancestors
                    .whereType<x.XmlElement>()
                    .firstWhere((a) => a.name.local == 'p') ==
                p)
        .toList();
    final same = xml.descendants
        .whereType<x.XmlElement>()
        .where((e) =>
            e.name.local == 'p' &&
            pieces(e).map((t) => t.innerText).join().replaceAll(_space, '') ==
                text)
        .toList();
    if (same.isEmpty) return false;
    final target = same[n.clamp(0, same.length - 1)];
    var seen = 0, left = length;
    var placed = false;
    for (final t in pieces(target)) {
      final out = StringBuffer();
      var touched = false;
      for (final ch in t.innerText.split('')) {
        final solid = !_space.hasMatch(ch);
        if (solid && seen >= start && left > 0) {
          if (!placed) out.write(value);
          placed = true;
          touched = true;
          left--;
        } else {
          out.write(ch);
        }
        if (solid) seen++;
      }
      if (touched) {
        t.innerText = out.toString();
        t.setAttribute('xml:space', 'preserve');
      }
    }
    if (!placed) return false;
    final data = utf8.encode(xml.toXmlString());
    archive.addFile(zip.ArchiveFile('word/document.xml', data.length, data));
    current = zip.ZipEncoder().encode(archive)!;
    await save();
    return true;
  }

  Future<void> save() async {
    if (copy == null) {
      final path = widget.file.path;
      final base = path.substring(0, path.length - '.docx'.length);
      if (base.contains(' - معدل')) {
        copy = widget.file;
      } else {
        var file = File('$base - معدل.docx');
        for (var i = 2; await file.exists(); i++) {
          file = File('$base - معدل ($i).docx');
        }
        copy = file;
      }
    }
    await copy!.writeAsBytes(current, flush: true);
  }

  // Lets the person choose where to put the file on the phone.
  Future<void> export() async {
    try {
      final name = (copy ?? widget.file).path.split('/').last;
      final path = await FilePicker.platform
          .saveFile(fileName: name, bytes: Uint8List.fromList(current));
      if (path != null) say('تم التصدير إلى الهاتف');
    } catch (e) {
      say('تعذر التصدير: $e');
    }
  }

  void say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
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

  // Column order (right to left or not) and column widths of every table.
  List<Map<String, Object>> tableSettings(List<int> bytes) {
    final entry = zip.ZipDecoder()
        .decodeBytes(bytes)
        .findFile('word/document.xml')!;
    final xml =
        x.XmlDocument.parse(utf8.decode(entry.content as List<int>));
    Iterable<x.XmlElement> children(x.XmlElement e, String name) =>
        e.childElements.where((c) => c.name.local == name);
    return [
      for (final table in xml.descendants
          .whereType<x.XmlElement>()
          .where((e) => e.name.local == 'tbl'))
        {
          'rtl': children(table, 'tblPr')
              .expand((e) => children(e, 'bidiVisual'))
              .isNotEmpty,
          'widths': [
            for (final col in children(table, 'tblGrid')
                .expand((e) => children(e, 'gridCol')))
              for (final a
                  in col.attributes.where((a) => a.name.local == 'w'))
                (int.tryParse(a.value) ?? 0) / 15
          ],
        }
    ];
  }

  Future<void> load() async {
    try {
      final zipLib = await rootBundle.loadString('assets/jszip.min.js');
      final docLib = await rootBundle.loadString('assets/docx-preview.min.js');
      final bytes = await widget.file.readAsBytes();
      final data = base64Encode(bytes);
      final floating = jsonEncode(floatingTables(bytes));
      final tables = jsonEncode(tableSettings(bytes));
      current = bytes;
      await web.addJavaScriptChannel('Edit',
          onMessageReceived: (message) => editWord(message.message));
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.enableZoom(true);
      await web.loadHtmlString('''
<!DOCTYPE html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>body{margin:0;background:#888;direction:ltr}#msg{padding:20px;font-size:18px}
#doc{width:max-content}
.docx-wrapper{align-items:flex-start!important;padding:8px!important}
.docx-wrapper>section.docx{margin-bottom:8px!important}</style>
<script>$zipLib</script><script>$docLib</script><script>$_editJs</script></head>
<body><div id="msg">...</div><div id="doc"></div><script>
var bytes=Uint8Array.from(atob("$data"),function(c){return c.charCodeAt(0)});
var msg=document.getElementById("msg");
docx.renderAsync(bytes,document.getElementById("doc"),null,
  {experimental:true,breakPages:true,renderHeaders:true,renderFooters:true})
.then(function(){
  msg.remove();
  yFormat($tables);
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
    yPrepare();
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
              icon: const Icon(Icons.save_alt),
              tooltip: 'تصدير إلى الهاتف',
              onPressed: export,
            ),
            IconButton(
              icon: const Icon(Icons.list_alt),
              tooltip: 'تعديل من قائمة (للخانات الفارغة)',
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) =>
                          WordEditScreen(file: copy ?? widget.file))),
            ),
          ]),
      body: error.isEmpty
          ? WebViewWidget(controller: web)
          : Center(child: Text('تعذرت قراءة الملف:\n$error')),
    );
  }
}
