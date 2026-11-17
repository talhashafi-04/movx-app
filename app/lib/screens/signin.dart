import 'package:flutter/material.dart';

import '../api.dart';
import '../brand.dart';
import '../store.dart';
import '../theme.dart';

/// Sign in with a movx account, or ask for a coach account (an admin approves it).
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  bool registering = false;
  bool busy = false;
  bool hide = true;
  String? error, notice = Store.instance.signedOutReason;
  final email = TextEditingController();
  final password = TextEditingController();
  final name = TextEditingController();
  final academy = TextEditingController();

  bool get ready =>
      email.text.contains('@') && password.text.length >= (registering ? 8 : 1) && (!registering || name.text.trim().isNotEmpty);

  Future<void> _submit() async {
    if (Api.instance.server.isEmpty) {
      await _editServer();
      if (Api.instance.server.isEmpty) return;
    }
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      if (registering) {
        await Store.instance.register(email: email.text, password: password.text, name: name.text, academy: academy.text);
        if (!mounted) return;
        setState(() {
          registering = false;
          password.clear();
          notice = 'Request sent. An admin has to approve your account before you can sign in.';
        });
      } else {
        await Store.instance.signIn(email.text, password.text);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _editServer() async {
    final ctl = TextEditingController(text: Api.instance.server);
    final url = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('movx server'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://api.example.org', helperText: 'Ask your admin for this address'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Save')),
        ],
      ),
    );
    if (url == null) return;
    await Api.instance.setServer(url);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final server = Api.instance.server;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: EdgeInsets.zero, children: [
          BrandPanel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Wordmark(height: 26, color: C.paper50),
              const SizedBox(height: 28),
              Text(registering ? 'Ask for a\ncoach account' : 'Sign in to\nmovx',
                  style: const TextStyle(fontSize: 34, height: 1.02, fontWeight: FontWeight.w800, color: C.paper50)),
              const SizedBox(height: 10),
              Text(
                  registering
                      ? 'An admin approves new coaches. You can sign in once they have.'
                      : 'Coaches record and review their bowlers. Admins look after the data, the review queue and the screening settings.',
                  style: const TextStyle(fontSize: 13, height: 1.5, color: C.paper100)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: AutofillGroup(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (notice != null) _Note(notice!, Icons.info_outline, C.ink700),
                if (error != null) _Note(error!, Icons.error_outline, C.ochre),
                if (registering) ...[
                  TextField(
                    controller: name,
                    onChanged: (_) => setState(() {}),
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    decoration: const InputDecoration(labelText: 'Your name', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: academy,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Academy or club (optional)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: email,
                  onChanged: (_) => setState(() {}),
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: password,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => ready && !busy ? _submit() : null,
                  obscureText: hide,
                  autofillHints: [registering ? AutofillHints.newPassword : AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: 'Password',
                    helperText: registering ? 'At least 8 characters' : null,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: hide ? 'Show password' : 'Hide password',
                      onPressed: () => setState(() => hide = !hide),
                      icon: Icon(hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: ready && !busy ? _submit : null,
                  child: busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: C.paper50))
                      : Text(registering ? 'Send request' : 'Sign in'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() {
                            registering = !registering;
                            error = null;
                          }),
                  child: Text(registering ? 'I have an account' : 'New coach? Ask for an account'),
                ),
                const SizedBox(height: 16),
                const Divider(),
                InkWell(
                  onTap: _editServer,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(children: [
                      const Icon(Icons.dns_outlined, size: 18, color: C.ink500),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(server.isEmpty ? 'Set the server address' : 'Server: ${server.replaceFirst(RegExp(r'^https?://'), '')}',
                            style: TextStyle(fontSize: 13, color: server.isEmpty ? C.ochre : C.ink500)),
                      ),
                      const Text('Change', style: TextStyle(fontSize: 13, color: C.ink700)),
                    ]),
                  ),
                ),
                const Text('Forgot your password? Your admin can reset it.', style: TextStyle(fontSize: 12, color: C.ink500)),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, this.icon, this.color);
  final String text;
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: C.paper100, borderRadius: BorderRadius.circular(8), border: Border.all(color: C.paper300)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: color, height: 1.4))),
        ]),
      );
}

/// After an admin made the account or reset its password, the user picks their own.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key, this.forced = true});
  final bool forced;
  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final current = TextEditingController();
  final next = TextEditingController();
  final again = TextEditingController();
  bool busy = false;
  String? error;

  bool get ready => current.text.isNotEmpty && next.text.length >= 8 && next.text == again.text;

  Future<void> _save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await Store.instance.changePassword(current.text, next.text);
      if (mounted && !widget.forced) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Password changed')));
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Choose a new password'),
          automaticallyImplyLeading: !widget.forced,
          actions: [if (widget.forced) TextButton(onPressed: () => Store.instance.signOut(), child: const Text('Sign out'))],
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
          if (widget.forced)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: Text('You signed in with a temporary password. Pick your own to continue.',
                  style: TextStyle(color: C.ink700, height: 1.4)),
            ),
          if (error != null) _Note(error!, Icons.error_outline, C.ochre),
          TextField(
              controller: current,
              obscureText: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: widget.forced ? 'Temporary password' : 'Current password', border: const OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: next,
              obscureText: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'New password', helperText: 'At least 8 characters', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: again,
              obscureText: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                  labelText: 'New password again',
                  errorText: again.text.isNotEmpty && again.text != next.text ? "Doesn't match" : null,
                  border: const OutlineInputBorder())),
          const SizedBox(height: 20),
          FilledButton(onPressed: ready && !busy ? _save : null, child: const Text('Save password')),
        ]),
      );
}
