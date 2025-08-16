import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'home.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  final emailCtrl = TextEditingController();
  final passCtrl = TextEditingController();
  String? error;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final user = snap.data;
        if (user != null) return const Home();

        return Scaffold(
          appBar: AppBar(title: const Text('Sign in')),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: emailCtrl, decoration: const InputDecoration(labelText: 'Email')),
                    const SizedBox(height: 12),
                    TextField(controller: passCtrl, decoration: const InputDecoration(labelText: 'Password'), obscureText: true),
                    const SizedBox(height: 16),
                    if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: () async {
                            setState(() => error = null);
                            try {
                              await FirebaseAuth.instance.signInWithEmailAndPassword(
                                email: emailCtrl.text.trim(), password: passCtrl.text,
                              );
                            } catch (e) { setState(() => error = e.toString()); }
                          },
                          child: const Text('Sign in'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            setState(() => error = null);
                            try {
                              await FirebaseAuth.instance.createUserWithEmailAndPassword(
                                email: emailCtrl.text.trim(), password: passCtrl.text,
                              );
                            } catch (e) { setState(() => error = e.toString()); }
                          },
                          child: const Text('Create account'),
                        ),
                      ),
                    ])
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
