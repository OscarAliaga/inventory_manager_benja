import 'package:firebase_auth/firebase_auth.dart';

Future<void> ensureSignedIn() async {
  if (FirebaseAuth.instance.currentUser == null) {
    await FirebaseAuth.instance.signInAnonymously();
  }
}
