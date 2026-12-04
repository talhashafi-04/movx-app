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
  // A plain message instead of release mode's blank grey box; the details stay in debug builds (UX9).
  ErrorWidget.builder = (details) => kReleaseMode
      ? const Material(
          color: C.paper100,
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text("This part of the screen couldn't be shown. Go back and try again.",
                  textAlign: TextAlign.center, style: TextStyle(color: C.ink700, fontSize: 15)),
            ),
          ),
        )
      : ErrorWidget(details.exception);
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
        title: const Text('movx closed unexpectedly'),
        content: const Text('Sorry about that. Your saved deliveries are safe. '
            'You can copy a short report for the movx team to help us fix it.'),
        actions: [
          TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: 'movx $appVersion crash report\n\n$crash'));
                Navigator.pop(c);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Report copied. Send it to the movx team.')));
              },
              child: const Text('Copy report for the team')),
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
