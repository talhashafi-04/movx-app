import 'package:flutter/material.dart';

import 'screens/analyze.dart';
import 'screens/home.dart';
import 'screens/learn.dart';
import 'screens/sessions.dart';
import 'theme.dart';

void main() => runApp(const MovxApp());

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
