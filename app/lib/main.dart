import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/analyze.dart';
import 'screens/home.dart';
import 'screens/learn.dart';
import 'screens/sessions.dart';
import 'theme.dart';

void main() {
  // Show build errors as readable text instead of release mode's blank grey box.
  ErrorWidget.builder = (details) => Material(
        color: const Color(0xFF2B1A14),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText('Something went wrong\n\n${details.exceptionAsString()}\n\n${details.stack}',
              style: const TextStyle(color: Colors.white, fontSize: 12)),
        ),
      );
  runApp(const MovxApp());
}

class MovxApp extends StatelessWidget {
  const MovxApp({super.key});
  @override
  Widget build(BuildContext context) =>
      MaterialApp(title: 'movx', theme: buildTheme(), debugShowCheckedModeBanner: false, home: const Shell());
}

/// Tabs from the prototype: Home, Analyze, Sessions, Learn.
class Shell extends StatefulWidget {
  const Shell({super.key});
  static void goTab(BuildContext context, int i) => context.findAncestorStateOfType<_ShellState>()?.go(i);
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  int sessionsVersion = 0;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) WidgetsBinding.instance.addPostFrameCallback((_) => _showLastCrash());
  }

  Future<void> _showLastCrash() async {
    final crash = await const MethodChannel('movx/pipeline').invokeMethod<String>('lastCrash');
    if (crash == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('movx crashed last time'),
        content: SingleChildScrollView(child: SelectableText(crash, style: const TextStyle(fontSize: 11))),
        actions: [
          TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: crash)), child: const Text('Copy')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close')),
        ],
      ),
    );
  }
  void go(int i) => setState(() {
        tab = i;
        sessionsVersion++;
      });

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(key: ValueKey('home$sessionsVersion')),
      const AnalyzeScreen(),
      SessionsScreen(key: ValueKey('sessions$sessionsVersion')),
      const LearnScreen(),
    ];
    return Scaffold(
      body: SafeArea(child: IndexedStack(index: tab, children: pages)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: go,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.camera_outlined), selectedIcon: Icon(Icons.camera), label: 'Analyze'),
          NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: 'Sessions'),
          NavigationDestination(icon: Icon(Icons.school_outlined), selectedIcon: Icon(Icons.school), label: 'Learn'),
        ],
      ),
    );
  }
}
