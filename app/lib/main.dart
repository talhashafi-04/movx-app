import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/admin.dart';
import 'screens/analyze.dart';
import 'screens/home.dart';
import 'screens/learn.dart';
import 'screens/sessions.dart';
import 'screens/signin.dart';
import 'screens/squad.dart';
import 'store.dart';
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
      MaterialApp(title: 'movx', theme: buildTheme(), debugShowCheckedModeBanner: false, home: const Root());
}

/// Opens the sign-in, the coach tabs or the admin tabs, depending on who is signed in.
class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  @override
  void initState() {
    super.initState();
    Store.instance.load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Store.instance,
        builder: (context, _) {
          final s = Store.instance;
          if (!s.loaded) return const Scaffold(body: SizedBox.shrink());
          if (s.account?.mustChangePassword ?? false) return const ChangePasswordScreen();
          return switch (s.account?.role) {
            null => const SignInScreen(),
            Role.admin => const AdminShell(),
            Role.coach => const Shell(),
          };
        },
      );
}

/// Coach tabs: Home, Analyze, Squad, Sessions, Learn.
class Shell extends StatefulWidget {
  const Shell({super.key});
  static void goTab(BuildContext context, int i) => context.findAncestorStateOfType<_ShellState>()?.go(i);

  /// Open the Analyze tab with [b] chosen as the bowler.
  static void analyzeFor(BuildContext context, Bowler b) {
    Store.instance.analyzeBowler.value = b.id;
    goTab(context, 1);
  }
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
      SquadScreen(key: ValueKey('squad$sessionsVersion')),
      SessionsScreen(key: ValueKey('sessions$sessionsVersion')),
      const LearnScreen(),
    ];
    return Scaffold(
      // Only the open tab is built, so each visit shows fresh data without the hidden tabs loading too.
      body: SafeArea(child: pages[tab]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: go,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.camera_outlined), selectedIcon: Icon(Icons.camera), label: 'Analyze'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Squad'),
          NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: 'Sessions'),
          NavigationDestination(icon: Icon(Icons.school_outlined), selectedIcon: Icon(Icons.school), label: 'Learn'),
        ],
      ),
    );
  }
}
