import 'package:web/web.dart' as web;

void revokeBlobUrl(String? url) {
  if (url != null && url.startsWith('blob:')) web.URL.revokeObjectURL(url);
}
