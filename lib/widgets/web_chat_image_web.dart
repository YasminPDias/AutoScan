// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:convert';
import 'dart:html' as html;
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';

final Set<String> _registeredChatImageFactories = <String>{};
final Set<String> _failedChatImageUrls = <String>{};
final Set<String> _loadedChatImageUrls = <String>{};
final Map<String, int> _retryCountByUrl = <String, int>{};
final Map<String, VoidCallback> _chatImageTapListeners = <String, VoidCallback>{};

void resetFailedWebChatImage(String url) {
  final normalized = url.trim();
  if (normalized.isEmpty) return;
  _failedChatImageUrls.remove(normalized);
  _loadedChatImageUrls.remove(normalized);
  _retryCountByUrl[normalized] = (_retryCountByUrl[normalized] ?? 0) + 1;
}

Widget buildWebChatImage({
  required String url,
  required BoxFit fit,
  required Widget placeholder,
  required Widget errorWidget,
  double? width,
  double? height,
  VoidCallback? onTap,
}) {
  final normalized = url.trim();
  // Se a URL já deu 404/falha, retorna o errorWidget imediatamente.
  // Isso evita que a cada rolagem o HtmlElementView seja montado e refaça a requisição 404.
  if (normalized.isEmpty || _failedChatImageUrls.contains(normalized)) {
    return errorWidget;
  }

  return _WebChatImageWidget(
    url: normalized,
    fit: fit,
    placeholder: placeholder,
    errorWidget: errorWidget,
    width: width,
    height: height,
    onTap: onTap,
  );
}

class _WebChatImageWidget extends StatefulWidget {
  final String url;
  final BoxFit fit;
  final Widget placeholder;
  final Widget errorWidget;
  final double? width;
  final double? height;
  final VoidCallback? onTap;

  const _WebChatImageWidget({
    required this.url,
    required this.fit,
    required this.placeholder,
    required this.errorWidget,
    this.width,
    this.height,
    this.onTap,
  });

  @override
  State<_WebChatImageWidget> createState() => _WebChatImageWidgetState();
}

class _WebChatImageWidgetState extends State<_WebChatImageWidget> {
  bool _hasError = false;
  bool _isLoaded = false;
  late String _viewType;

  String _buildViewType(String url, BoxFit fit) {
    final encoded = base64Url.encode(utf8.encode(url)).replaceAll('=', '');
    final retry = _retryCountByUrl[url] ?? 0;
    return 'chat-media-img-${fit.name}-r$retry-$encoded';
  }

  @override
  void initState() {
    super.initState();
    _initWidget();
  }

  void _initWidget() {
    final normalized = widget.url;
    if (_failedChatImageUrls.contains(normalized)) {
      _hasError = true;
      _viewType = '';
      return;
    }

    if (_loadedChatImageUrls.contains(normalized)) {
      _isLoaded = true;
    }

    _viewType = _buildViewType(normalized, widget.fit);

    _atualizarTapListener();
    _registerFactory(normalized, widget.fit);
  }

  @override
  void didUpdateWidget(covariant _WebChatImageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.fit != widget.fit) {
      if (oldWidget.onTap != null && _viewType.isNotEmpty) {
        if (_chatImageTapListeners[_viewType] == oldWidget.onTap) {
          _chatImageTapListeners.remove(_viewType);
        }
      }
      _initWidget();
    } else if (oldWidget.onTap != widget.onTap) {
      _atualizarTapListener();
    }
  }

  @override
  void dispose() {
    if (widget.onTap != null && _viewType.isNotEmpty) {
      if (_chatImageTapListeners[_viewType] == widget.onTap) {
        _chatImageTapListeners.remove(_viewType);
      }
    }
    super.dispose();
  }

  void _atualizarTapListener() {
    if (widget.onTap != null && _viewType.isNotEmpty) {
      _chatImageTapListeners[_viewType] = widget.onTap!;
    }
  }

  void _registerFactory(String normalized, BoxFit fit) {
    if (_registeredChatImageFactories.contains(_viewType)) {
      if (_failedChatImageUrls.contains(normalized)) {
        _hasError = true;
      } else {
        _isLoaded = true;
      }
      return;
    }

    _registeredChatImageFactories.add(_viewType);
    final viewTypeKey = _viewType;
    final cssFit = _toCssObjectFit(fit);

    ui_web.platformViewRegistry.registerViewFactory(viewTypeKey, (int viewId) {
      final image = html.ImageElement()
        ..src = normalized
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.objectFit = cssFit
        ..style.objectPosition = 'center'
        ..style.margin = '0'
        ..style.padding = '0'
        ..style.display = 'block';

      if (widget.onTap != null) {
        image.style.cursor = 'pointer';
      } else {
        image.style.cursor = 'default';
      }

      image.draggable = false;
      image.referrerPolicy = 'no-referrer';

      if (image.complete == true) {
        if (image.naturalWidth > 0) {
          _loadedChatImageUrls.add(normalized);
          if (mounted && !_isLoaded) setState(() => _isLoaded = true);
        } else {
          _failedChatImageUrls.add(normalized);
          if (mounted && !_hasError) setState(() => _hasError = true);
        }
      }

      image.onLoad.listen((_) {
        _loadedChatImageUrls.add(normalized);
        _failedChatImageUrls.remove(normalized);
        if (mounted && !_isLoaded) {
          setState(() => _isLoaded = true);
        }
      });

      image.onError.listen((_) {
        // Memoriza que esta URL falhou (404 / erro de rede)
        // para que a rolagem nunca mais refaça a requisição desta imagem.
        _failedChatImageUrls.add(normalized);
        _loadedChatImageUrls.remove(normalized);
        if (mounted && !_hasError) {
          setState(() => _hasError = true);
        }
      });

      image.onClick.listen((e) {
        final listener = _chatImageTapListeners[viewTypeKey];
        if (listener != null) {
          e.preventDefault();
          e.stopPropagation();
          listener();
        }
      });

      return image;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError || _failedChatImageUrls.contains(widget.url) || _viewType.isEmpty) {
      return widget.errorWidget;
    }

    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            HtmlElementView(viewType: _viewType),
            if (!_isLoaded) widget.placeholder,
          ],
        ),
      ),
    );
  }
}

String _toCssObjectFit(BoxFit fit) {
  switch (fit) {
    case BoxFit.contain:
      return 'contain';
    case BoxFit.fill:
      return 'fill';
    case BoxFit.fitWidth:
      return 'scale-down';
    case BoxFit.fitHeight:
      return 'scale-down';
    case BoxFit.none:
      return 'none';
    case BoxFit.scaleDown:
      return 'scale-down';
    case BoxFit.cover:
      return 'cover';
  }
}
