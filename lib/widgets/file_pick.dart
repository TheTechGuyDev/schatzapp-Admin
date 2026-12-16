import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Opens the browser's file chooser and returns (name, bytes), or null.
/// With [capture] ('user' for the front camera) phones open the camera.
Future<(String, List<int>)?> pickFile({String accept = 'image/*,.pdf', String? capture}) {
  final done = Completer<(String, List<int>)?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = accept;
  if (capture != null) input.setAttribute('capture', capture);
  input.onchange = ((web.Event _) {
    final f = input.files?.item(0);
    if (f == null) {
      done.complete(null);
      return;
    }
    final reader = web.FileReader();
    reader.onload = ((web.Event _) {
      final buf = (reader.result as JSArrayBuffer).toDart;
      done.complete((f.name, buf.asUint8List()));
    }).toJS;
    reader.onerror = ((web.Event _) => done.complete(null)).toJS;
    reader.readAsArrayBuffer(f);
  }).toJS;
  input.click();
  return done.future;
}

/// Downloads text as a file (CSV exports).
void downloadText(String name, String text, {String type = 'text/csv'}) {
  final blob = web.Blob([text.toJS].toJS, web.BlobPropertyBag(type: type));
  final url = web.URL.createObjectURL(blob);
  (web.HTMLAnchorElement()
        ..href = url
        ..download = name)
      .click();
  web.URL.revokeObjectURL(url);
}

/// Opens a link in a new tab.
void openUrl(String url) => web.window.open(url, '_blank');
