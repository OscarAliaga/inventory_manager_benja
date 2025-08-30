import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'firebase_options.dart';
import 'src/widgets/auth_gate.dart';
import 'src/pages/admin_page.dart';
import 'src/pages/catalog_page.dart';
import 'package:flutter/material.dart';

// Clave global para mostrar SnackBars aunque el context local no tenga Scaffold.
final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

Future<void> _bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // (Opcional) App Check para web
  // if (kIsWeb) {
  //   await FirebaseAppCheck.instance.activate(
  //     webRecaptchaSiteKey: 'YOUR_RECAPTCHA_V3_SITE_KEY',
  //   );
  // }

  // Menos cache en dev web
  try {
    FirebaseFirestore.instance.settings = const Settings(persistenceEnabled: false);
  } catch (_) {}

  // Persistir sesión en web
  try {
    await FirebaseAuth.instance.setPersistence(Persistence.LOCAL);
  } catch (_) {}

  // ❌ IMPORTANTE: NO iniciar sesión anónima automáticamente
  // if (FirebaseAuth.instance.currentUser == null) {
  //   await FirebaseAuth.instance.signInAnonymously();
  // }

  // Refrescar claims al iniciar
  try {
    await FirebaseAuth.instance.currentUser?.getIdToken(true);
  } catch (_) {}

  // Asegurar/actualizar perfil /users/{uid}
  await _ensureUserProfile();

  // Logs de contexto
  await _logAuthContext();
}

Future<void> _ensureUserProfile() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return;

  final uid = user.uid;
  final ref = FirebaseFirestore.instance.collection('users').doc(uid);
  final snap = await ref.get();

  if (!snap.exists) {
    await ref.set({
      'role': 'customer',
      'email': user.email,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  } else {
    await ref.set({
      'email': user.email,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }
}

Future<void> _logAuthContext() async {
  final o = Firebase.app().options;
  debugPrint('[CFG] projectId=${o.projectId}  storageBucket=${o.storageBucket}  authDomain=${o.authDomain}');
  try {
    final user = FirebaseAuth.instance.currentUser;
    final uid = user?.uid;
    if (uid == null) {
      debugPrint('[AUTH] No user signed in');
      return;
    }
    final token = await user!.getIdTokenResult(true);
    final claimRole = token.claims?['role'];
    final isAdminBool = token.claims?['admin'] == true;
    final snap = await FirebaseFirestore.instance.collection('users').doc(uid).get();
    final docRole = snap.data()?['role'];
    debugPrint('[AUTH] uid=$uid  isAnonymous=${user.isAnonymous}  email=${user.email}');
    debugPrint('[ROLE] claims.role=$claimRole  claims.admin=$isAdminBool  doc.role=$docRole  userDocExists=${snap.exists}');
  } catch (e) {
    debugPrint('[ROLE] error: $e');
  }
}

/// Úsalo SOLO una vez para promover el usuario actual a admin; luego coméntalo.
// Future<void> seedAdminRole() async {
//   final user = FirebaseAuth.instance.currentUser;
//   if (user == null) {
//     debugPrint('⚠️ No user signed in, cannot seed role.');
//     return;
//   }
//   final uid = user.uid;
//   final email = user.email ?? '';
//   final userDoc = FirebaseFirestore.instance.collection('users').doc(uid);
//   await userDoc.set({
//     'role': 'admin',
//     'email': email,
//     'updatedAt': FieldValue.serverTimestamp(),
//   }, SetOptions(merge: true));
//   debugPrint('✅ User $uid seeded as ADMIN');
// }

void main() async {
  await runZonedGuarded(() async {
    await _bootstrap();
    // await seedAdminRole(); // <- correr solo 1 vez si necesitas
    runApp(const InventoryApp());
  }, (error, stack) {
    debugPrint('🔥 Uncaught bootstrap error: $error');
  });
}

class InventoryApp extends StatelessWidget {
  const InventoryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Inventory MVP',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true),
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      home: const AuthGate(
        child: RoleHome(),
      ),
    );
  }
}

/// Decide qué pantalla mostrar según el rol.
/// Admin => AdminPage (envuelta en Scaffold)
/// Cliente => CatalogPage real (con controles y resumen)
class RoleHome extends StatelessWidget {
  const RoleHome({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser!;
    final uid = user.uid;

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final role = snap.data!.data()?['role']?.toString() ?? 'customer';
        if (role == 'admin') {
          return const Scaffold(
            body: SafeArea(child: AdminPage()),
          );
        }
        // ✅ usa tu CatalogPage real
        return const CatalogPage();
      },
    );
  }
}

/// Catálogo mínimo de respaldo (ya no se usa si tienes CatalogPage),
/// pero lo dejamos por si quieres probar aisladamente.
/// Ajustado para cumplir reglas: set(..., merge:false) y serverTimestamp().
class CustomerCatalogPage extends StatelessWidget {
  const CustomerCatalogPage({super.key});

  Future<void> _addToCart(BuildContext context, String productId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Debes iniciar sesión')),
      );
      return;
    }
    final db = FirebaseFirestore.instance;
    final ref = db.collection('carts').doc(uid).collection('items').doc(productId);

    try {
      final cur = await ref.get();
      final currentQty = (cur.data()?['qty'] is int)
          ? (cur.data()!['qty'] as int)
          : (cur.data()?['qty'] is num ? (cur.data()!['qty'] as num).toInt() : 0);
      final nextQty = (currentQty <= 0) ? 1 : currentQty + 1;

      await ref.set({
        'qty': nextQty,
        'addedAt': FieldValue.serverTimestamp(), // ✅ timestamp del servidor
      }, SetOptions(merge: false)); // ✅ solo keys permitidas (limpia legados)

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Añadido al carrito (qty=$nextQty)')),
      );
    } on FirebaseException catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo agregar: ${e.code}')),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    }
  }

  String _fmtPrice(Map<String, dynamic> d) {
    if (d['priceCents'] is num) {
      final cents = (d['priceCents'] as num).toInt();
      return '\$${(cents / 100).toStringAsFixed(0)}';
    }
    final price = (d['price'] as num?)?.toDouble() ?? 0.0;
    return '\$${price.toStringAsFixed(0)}';
  }

  @override
  Widget build(BuildContext context) {
    final stream = FirebaseFirestore.instance
        .collection('products')
        .where('isActive', isEqualTo: true)
        .orderBy('name')
        .limit(200)
        .snapshots();

    return Scaffold(
  appBar: AppBar(
    title: const Text('Catálogo'),
    actions: [
      IconButton(
        icon: const Icon(Icons.logout),
        tooltip: 'Log out',
        onPressed: () async {
          try {
            await FirebaseAuth.instance.signOut();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Sesión cerrada')),
            );
            // Opcional: volver a la raíz si tienes rutas apiladas
            // Navigator.of(context).popUntil((route) => route.isFirst);
          } catch (e) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Error al cerrar sesión: $e')),
            );
          }
        },
      ),
      const SizedBox(width: 8),
    ],
  ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: stream,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('Error: ${snap.error}'));
          }
          final docs = snap.data?.docs ?? [];
          if (docs.isEmpty) {
            return const Center(child: Text('No hay productos disponibles'));
          }

          return ListView.separated(
            itemCount: docs.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final doc = docs[i];
              final data = doc.data();
              final name = (data['name'] as String?) ?? 'Producto';
              final price = _fmtPrice(data);
              final img = (data['images'] is List && (data['images'] as List).isNotEmpty)
                  ? ((data['images'][0] is Map && data['images'][0]['url'] is String)
                      ? data['images'][0]['url'] as String
                      : null)
                  : null;

              return ListTile(
                leading: CircleAvatar(
                  backgroundImage: (img != null) ? NetworkImage(img) : null,
                  child: (img == null) ? const Icon(Icons.inventory_2_outlined) : null,
                ),
                title: Text(name),
                subtitle: Text(price),
                trailing: FilledButton.icon(
                  icon: const Icon(Icons.add_shopping_cart),
                  label: const Text('Agregar'),
                  onPressed: () => _addToCart(context, doc.id),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
