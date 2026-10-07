import 'package:flutter/material.dart';
import '../utils/responsive.dart';
import '../widgets_defaults/app_sidebar.dart';
import '../widgets_defaults/app_drawer.dart';

class DesktopLayout extends StatelessWidget {
  final Widget child;
  final String currentRoute;
  final String title;
  final bool showAppBar;

  const DesktopLayout({
    super.key,
    required this.child,
    required this.currentRoute,
    this.title = '',
    this.showAppBar = true,
  });

  @override
  Widget build(BuildContext context) {
    if (context.isDesktop) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Row(
          children: [
            AppSidebar(currentRoute: currentRoute),
            Expanded(
              child: Column(
                children: [
                  if (showAppBar && title.isNotEmpty)
                    Container(
                      height: 64,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(
                          bottom: BorderSide(color: Color(0xFFE0E0E0), width: 1),
                        ),
                      ),
                      child: Row(
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF000000),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      return Scaffold(
        appBar: showAppBar && title.isNotEmpty
            ? AppBar(
                title: Text(title),
              )
            : null,
        drawer: AppDrawer(currentRoute: currentRoute),
        body: SafeArea(
          top: false,
          child: child,
        ),
      );
    }
  }
}
