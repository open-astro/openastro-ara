import 'dart:async';

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_platform_interface/webview_platform_interface.dart';

/// A web view that shows nothing, so Full's Planning tab opens in a widget
/// test (the sky itself is a web page; its own buttons are read from the page).
///
/// It counts what the app asks of it: [views] made, pages [loaded], and how many
/// views are in the tree now ([shown]). [fail] ends the last view's process.
class NoWebView extends WebViewPlatform {
  int views = 0;
  int shown = 0;

  /// Times a native view was put in the tree: a move within it is none.
  int embedded = 0;
  final loaded = <Uri>[];
  final scripts = <String>[];
  _Controller? _last;

  void fail(WebViewProcessRecovery recovery) => _last!.fail(recovery);

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    views++;
    return _last = _Controller(params, this);
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _View(params, this);
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params, this.host) : super.implementation();
  final NoWebView host;

  void fail(WebViewProcessRecovery recovery) => unawaited(
    notifyProcessFailed(
      WebViewProcessFailure(
        kind: WebViewProcessFailureKind.values.first,
        recovery: recovery,
      ),
    ),
  );

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> setOnConsoleMessage(
    void Function(JavaScriptConsoleMessage message) onConsoleMessage,
  ) async {}
  @override
  Future<void> setOnProcessFailed(
    FutureOr<void> Function(WebViewProcessFailure)? callback,
  ) async => updateProcessFailureCallback(callback);
  @override
  Future<void> loadRequest(LoadRequestParams params) async =>
      host.loaded.add(params.uri);
  @override
  Future<void> runJavaScript(String javaScript) async =>
      host.scripts.add(javaScript);
}

class _View extends PlatformWebViewWidget {
  _View(super.params, this.host) : super.implementation();
  final NoWebView host;

  @override
  Widget build(BuildContext context) => _Embedded(host);
}

class _Embedded extends StatefulWidget {
  const _Embedded(this.host);
  final NoWebView host;

  @override
  State<_Embedded> createState() => _EmbeddedState();
}

class _EmbeddedState extends State<_Embedded> {
  @override
  void initState() {
    super.initState();
    widget.host.embedded++;
    widget.host.shown++;
  }

  @override
  void dispose() {
    widget.host.shown--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(
    key: Key('native-sky'),
    color: Color(0xFF000000),
    child: SizedBox.expand(),
  );
}
