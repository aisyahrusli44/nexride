import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Saves [text] as a file in the browser (e.g. a CSV export).
bool wDownloadText(String filename, String text, {String mime = 'text/csv'}) {
  try {
    final doc = globalContext['document'] as JSObject;
    final a = doc.callMethod<JSObject>('createElement'.toJS, 'a'.toJS);
    // BOM so Excel reads names with accents correctly.
    a['href'] =
        'data:$mime;charset=utf-8,${Uri.encodeComponent('\uFEFF$text')}'.toJS;
    a['download'] = filename.toJS;
    final body = doc['body'] as JSObject;
    body.callMethod<JSAny?>('appendChild'.toJS, a);
    a.callMethod<JSAny?>('click'.toJS);
    body.callMethod<JSAny?>('removeChild'.toJS, a);
    return true;
  } catch (_) {
    return false;
  }
}
