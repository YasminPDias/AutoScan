import 'package:flutter/material.dart';

void resetFailedWebChatImage(String url) {}

Widget buildWebChatImage({
  required String url,
  required BoxFit fit,
  required Widget placeholder,
  required Widget errorWidget,
  double? width,
  double? height,
  VoidCallback? onTap,
}) {
  throw UnsupportedError('buildWebChatImage é exclusivo para Web');
}
