import 'package:url_launcher/url_launcher.dart';

/// Opens [page] in the browser. False: it did not open, and the caller says so.
Future<bool> openInBrowser(Uri page) async {
  try {
    return await launchUrl(page, mode: LaunchMode.externalApplication);
  } on Exception {
    return false;
  }
}
