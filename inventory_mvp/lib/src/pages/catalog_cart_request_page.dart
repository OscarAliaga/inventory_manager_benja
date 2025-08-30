import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;

import '../controllers/cart_controller.dart';
import '../widgets/cart_summary_sheet.dart';
import 'admin_requests_page.dart';

class CatalogCartRequestPage extends StatefulWidget {
  const CatalogCartRequestPage({super.key});
  @override
  State<CatalogCartRequestPage> createState() => _CatalogCartRequestPageState();
}

class _CatalogCartRequestPageState extends State<CatalogCartRequestPage> {
  final _controller = CartController();
  final _qty = <String, int>{};
  StreamSubscription? _sub;
  bool _didRunMigration = false;

  @override
  void initState() {
    super.initState();

    // 1) Migración de carrito (elimina claves legadas; deja solo {qty, addedAt})
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (_didRunMigration) return;
      _didRunMigration = true;
      try {
        if (FirebaseAuth.instance.currentUser != null) {
          await _controller.migrateCartSchemaOnce();
        }
      } catch (_) {
        // opcional: mostrar SnackBar si quieres notificar
      }
    });

    // 2) Suscripción al carrito para pintar cantidades
    _sub = _controller.myCartItemsStream().listen((snap) {
      final next = <String, int>{};
      for (final d in snap.docs) {
        final q = (d.data()['qty'] as int?) ?? 0;
        if (q > 0) next[d.id] = q;
      }
      if (mounted) {
        setState(() => _qty
          ..clear()
          ..addAll(next));
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String _formatCents(int cents) =>
      NumberFormat.simpleCurrency().format(cents / 100.0);

  Future<void> _openSummary() async {
    try {
      final summary = await _controller.buildCartSummary();
      if (!mounted) return;
      if (summary.lines.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Your cart is empty')),
        );
        return;
      }
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (_) => CartSummarySheet(
          lines: summary.lines,
          totalCents: summary.totalCents,
          formatCents: _formatCents,
          onSubmit: (note, createReservations) async {
            try {
              final id = await _controller.submitRequestFromCart(
                note: note,
                createReservations: createReservations,
              );
              if (!mounted) return;
              Navigator.of(context).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Request #$id submitted')),
              );
            } on FirebaseException catch (e) {
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Error: ${e.message ?? e.code}')),
              );
            }
          },
        ),
      );
    } on FirebaseException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: ${e.message ?? e.code}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    // Total de ítems en carrito (para habilitar/deshabilitar CTA)
    final totalItems = _qty.values.fold<int>(0, (a, b) => a + b);

    return Scaffold(
  appBar: AppBar(
    title: const Text('Catalog'),
    actions: [
      IconButton(
        icon: const Icon(Icons.work_outline),
        tooltip: 'Admin Requests',
        onPressed: () {
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => AdminRequestsPage(controller: _controller),
          ));
        },
      ),
      IconButton(
        icon: const Icon(Icons.logout),
        tooltip: 'Log out',
        onPressed: () async {
          try {
            await FirebaseAuth.instance.signOut();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Signed out')),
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
      body: Column(
        children: [
          if (user == null)
            const Padding(
              padding: EdgeInsets.all(12.0),
              child: Text('Please sign in to add items and submit a request.'),
            ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('products')
                  .where('isActive', isEqualTo: true)
                  .orderBy('name') // requiere índice compuesto: isActive ASC, name ASC
                  .snapshots(),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return Center(child: Text('Error: ${snap.error}'));
                }
                final docs = snap.data?.docs ?? [];
                if (docs.isEmpty) {
                  return const Center(child: Text('No products available.'));
                }
                return ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  itemCount: docs.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final d = docs[i];
                    final id = d.id;
                    final data = d.data();
                    final name = (data['name'] as String?) ?? 'Producto';
                    final priceCents = (data['priceCents'] as int?) ??
                        (((data['price'] as num?)?.toDouble() ?? 0) * 100).round();

                    // Imagen (primera)
                    String? imageUrl;
                    final images = (data['images'] as List?) ?? const [];
                    if (images.isNotEmpty && images.first is Map && images.first['url'] is String) {
                      imageUrl = images.first['url'] as String;
                    } else if (data['imageUrl'] is String) {
                      imageUrl = data['imageUrl'] as String;
                    }

                    final qty = _qty[id] ?? 0;

                    return ListTile(
                      leading: CircleAvatar(
                        backgroundImage: (imageUrl != null) ? NetworkImage(imageUrl) : null,
                        child: (imageUrl == null)
                            ? const Icon(Icons.image_not_supported)
                            : null,
                      ),
                      title: Text(name),
                      subtitle: Text(_formatCents(priceCents)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline),
                            tooltip: 'Remove one',
                            onPressed: user == null
                                ? null
                                : () async {
                                    try {
                                      await _controller.incrementCartQty(
                                        productId: id,
                                        delta: -1,
                                      );
                                    } catch (e) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Error: $e')),
                                      );
                                    }
                                  },
                          ),
                          Text('$qty',
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                          IconButton(
                            icon: const Icon(Icons.add_circle_outline),
                            tooltip: 'Add one',
                            onPressed: user == null
                                ? null
                                : () async {
                                    try {
                                      await _controller.incrementCartQty(
                                        productId: id,
                                        delta: 1,
                                      );
                                    } catch (e) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Error: $e')),
                                      );
                                    }
                                  },
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.shopping_cart_checkout),
                  label: const Text('Review & Send Request'),
                  onPressed: (user == null || totalItems == 0) ? null : _openSummary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
