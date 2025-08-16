import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firebase_options.dart';
import 'src/auth_gate.dart';

Future<void> _initFirebaseAndAuth() async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Ensure we are authenticated (needed for Storage writes with dev rules)
  if (FirebaseAuth.instance.currentUser == null) {
    await FirebaseAuth.instance.signInAnonymously();
  }

  // One-time sanity log
  final o = Firebase.app().options;
  debugPrint('[CFG] projectId=${o.projectId}  storageBucket=${o.storageBucket}  authDomain=${o.authDomain}');
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _initFirebaseAndAuth();
  runApp(const InventoryApp());
}

class InventoryApp extends StatelessWidget {
  const InventoryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Inventory MVP',
      theme: ThemeData(useMaterial3: true),
      home: const AuthGate(),
    );
  }
}
