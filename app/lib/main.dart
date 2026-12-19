import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  runApp(const AmoyDictionaryApp());
}

class AmoyDictionaryApp extends StatelessWidget {
  const AmoyDictionaryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Amoy Dictionary',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFFF3EEE2),
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF8A4B2A)),
      ),
      home: const DictionaryWebView(),
    );
  }
}

class DictionaryWebView extends StatefulWidget {
  const DictionaryWebView({super.key});

  @override
  State<DictionaryWebView> createState() => _DictionaryWebViewState();
}

class _DictionaryWebViewState extends State<DictionaryWebView> {
  static const int _port = 8734;

  late final WebViewController _controller;
  HttpServer? _server;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFF3EEE2))
      ..setOnConsoleMessage((message) {
        debugPrint('WebView: ${message.message}');
      })
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final url = request.url;
            // Keep navigation inside the bundled app. External websites do not
            // work well inside the WebView, so block them (the web build hides
            // these links in app mode anyway).
            if (!url.startsWith('http://127.0.0.1')) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onWebResourceError: (error) {
            debugPrint('WebView error: ${error.description} ${error.url}');
          },
        ),
      );
    _startServer();
  }

  Future<void> _startServer() async {
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
    } on SocketException {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }
    _server!.listen(_handleRequest);
    await _controller.loadRequest(
      Uri.parse('http://127.0.0.1:${_server!.port}/index.html?app=1'),
    );
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      var path = Uri.decodeComponent(request.uri.path);
      if (path == '/') path = '/index.html';
      if (path.contains('..')) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }
      final ByteData data = await rootBundle.load('assets/web$path');
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      request.response.headers.contentType = _contentType(path);
      request.response.headers.set('Cache-Control', 'public, max-age=86400');
      request.response.add(bytes);
      await request.response.close();
    } catch (_) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    }
  }

  ContentType _contentType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.html')) return ContentType.html;
    if (lower.endsWith('.js')) {
      return ContentType('text', 'javascript', charset: 'utf-8');
    }
    if (lower.endsWith('.css')) {
      return ContentType('text', 'css', charset: 'utf-8');
    }
    if (lower.endsWith('.json')) return ContentType.json;
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return ContentType('image', 'jpeg');
    }
    if (lower.endsWith('.png')) return ContentType('image', 'png');
    if (lower.endsWith('.svg')) return ContentType('image', 'svg+xml');
    return ContentType.binary;
  }

  @override
  void dispose() {
    _server?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (await _controller.canGoBack()) {
          await _controller.goBack();
        } else {
          await SystemNavigator.pop();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: WebViewWidget(controller: _controller),
        ),
      ),
    );
  }
}
