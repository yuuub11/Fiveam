import 'dart:js_interop';

extension type _Root(JSObject _) implements JSObject {
  external String get lang;
  external set lang(String value);
}

@JS('document.documentElement')
external _Root? get _root;

/// Sets `<html lang>` to [lang] ('uk' or 'en').
void setHtmlLang(String lang) {
  final root = _root;
  if (root != null && root.lang != lang) root.lang = lang;
}
