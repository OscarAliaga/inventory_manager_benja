// lib/src/pages/catalog_page.dart
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart' as storage; // ⬅️ for Storage paths
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;

import '../controllers/cart_controller.dart';
import '../widgets/cart_summary_sheet.dart';
import 'product_details_page.dart';

class CatalogPage extends StatefulWidget {
  const CatalogPage({super.key});

  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  final _controller = CartController();
  final _qtyByProduct = <String, int>{};
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _cartSub;

  // Para evitar correr la migración múltiples veces
  bool _didRunMigration = false;

  @override
  void initState() {
    super.initState();

    // 1) Migración del carrito para limpiar campos legados (solo qty/addedAt)
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (_didRunMigration) return;
      _didRunMigration = true;
      try {
        if (FirebaseAuth.instance.currentUser != null) {
          await _controller.migrateCartSchemaOnce();
        }
      } catch (_) {
        // Silencioso; opcional: mostrar SnackBar si quieres notificar
      }
    });

    // 2) Suscripción al carrito del usuario para pintar cantidades en catálogo
    _cartSub = _controller.myCartItemsStream().listen((snap) {
      final next = <String, int>{};
      for (final d in snap.docs) {
        final q = (d.data()['qty'] as int?) ?? 0;
        if (q > 0) next[d.id] = q;
      }
      if (mounted) {
        setState(() {
          _qtyByProduct
            ..clear()
            ..addAll(next);
        });
      }
    });
  }

  @override
  void dispose() {
    _cartSub?.cancel();
    super.dispose();
  }

  String _formatPrice(Map<String, dynamic> d) {
    if (d['priceCents'] is num) {
      final cents = (d['priceCents'] as num).toInt();
      return NumberFormat.simpleCurrency().format(cents / 100.0);
    }
    final price = (d['price'] as num?)?.toDouble() ?? 0.0;
    return NumberFormat.simpleCurrency().format(price);
  }

  String _formatCents(int cents) => NumberFormat.simpleCurrency().format(cents / 100.0);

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
              final code = e.code;
              final msg = e.message ?? code;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Submit failed ($code): $msg')),
              );
            } catch (e) {
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Submit failed: $e')),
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

  // ====== Diálogo para fijar cantidad exacta ======
  Future<void> _editQtyDialog(String productId, int initialQty) async {
    final ctrl = TextEditingController(text: initialQty > 0 ? '$initialQty' : '');
    final formKey = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Set quantity'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Quantity',
              border: OutlineInputBorder(),
            ),
            validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              if (n == null || n < 0) return 'Enter 0 or a positive number';
              return null;
            },
            onFieldSubmitted: (_) {
              if (formKey.currentState!.validate()) Navigator.pop(context, true);
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );

    if (ok == true) {
      final n = int.parse(ctrl.text.trim());
      try {
        await _controller.setCartQty(productId: productId, qty: n);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  // ====== Limpiar todo el carrito ======
  Future<void> _clearCart() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sign in required')));
      return;
    }
    try {
      final col = FirebaseFirestore.instance.collection('carts').doc(uid).collection('items');
      final snap = await col.get();
      if (snap.docs.isEmpty) return;
      final batch = FirebaseFirestore.instance.batch();
      for (final d in snap.docs) {
        batch.delete(d.reference);
      }
      await batch.commit();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cart cleared')));
    } on FirebaseException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: ${e.message ?? e.code}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    final Query<Map<String, dynamic>> query = FirebaseFirestore.instance
        .collection('products')
        .where('isActive', isEqualTo: true)
        .orderBy('name') // needs composite index: isActive ASC, name ASC
        .limit(50);

    final Stream<QuerySnapshot<Map<String, dynamic>>> stream = query.snapshots();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(child: Text('Error loading products: ${snap.error}'));
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final docs = snap.data!.docs;
        if (docs.isEmpty) {
          return const Center(child: Text('No products yet'));
        }

        // Total items in cart (to show/hide CTA)
        final totalItems = _qtyByProduct.values.fold<int>(0, (a, b) => a + b);

        // ⬇️ AHORA todo vive dentro de un Scaffold (SnackBars seguros)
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
          body: Stack(
            children: [
              ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12)
                    .copyWith(bottom: 96), // leave room for the sticky CTA
                itemCount: docs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final doc = docs[i];
                  final data = doc.data();
                  final name = (data['name'] as String?) ?? 'Unnamed';
                  final desc = (data['description'] as String?) ?? '';
                  final available = (data['available'] as num?)?.toInt() ?? 0;
                  final priceText = _formatPrice(data);
                  final id = doc.id;
                  final qty = _qtyByProduct[id] ?? 0;

                  // Pick the first image in any supported shape
                  dynamic firstImg;
                  final images = data['images'];
                  if (images is List && images.isNotEmpty) {
                    firstImg = images.first; // could be String or Map
                  } else if (data['imageUrl'] is String) {
                    firstImg = data['imageUrl'];
                  } else if (data['storagePath'] is String) {
                    firstImg = {'storagePath': data['storagePath']};
                  }

                  return Card(
                    elevation: 0,
                    color: Theme.of(context).colorScheme.surface,
                    child: InkWell(
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ProductDetailsPage(productId: id),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Top row: thumb + name/price
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Thumbnail
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 72,
                                    height: 72,
                                    child: firstImg != null
                                        ? _ProductThumb(image: firstImg)
                                        : _placeholderThumb(context),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                // Texts
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      // Name + Price row
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              name,
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            priceText,
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                              color: Theme.of(context).colorScheme.primary,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      if (desc.isNotEmpty)
                                        Text(
                                          desc,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Theme.of(context).textTheme.bodySmall?.color,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),

                            // Stock chip
                            Align(
                              alignment: Alignment.centerLeft,
                              child: available > 0
                                  ? Chip(
                                      label: Text('Available: $available'),
                                      side: BorderSide.none,
                                      backgroundColor: Theme.of(context)
                                          .colorScheme
                                          .primaryContainer
                                          .withOpacity(.4),
                                    )
                                  : Chip(
                                      label: const Text('Out of stock'),
                                      side: BorderSide.none,
                                      backgroundColor:
                                          Theme.of(context).colorScheme.errorContainer,
                                    ),
                            ),

                            // Quantity controls
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline),
                                  tooltip: 'Remove one',
                                  onPressed: user == null
                                      ? null
                                      : () async {
                                          try {
                                            await _controller.incrementCartQty(productId: id, delta: -1);
                                          } catch (e) {
                                            if (!mounted) return;
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(content: Text('Error: $e')),
                                            );
                                          }
                                        },
                                ),
                                // Tocar cantidad para editar
                                InkWell(
                                  onTap: user == null ? null : () => _editQtyDialog(id, qty),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    child: Text(
                                      '$qty',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.add_circle_outline),
                                  tooltip: 'Add one',
                                  onPressed: user == null
                                      ? null
                                      : () async {
                                          try {
                                            await _controller.incrementCartQty(productId: id, delta: 1);
                                          } catch (e) {
                                            if (!mounted) return;
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(content: Text('Error: $e')),
                                            );
                                          }
                                        },
                                ),
                                const Spacer(),
                                if (qty > 0)
                                  Text(
                                    'In cart: $qty',
                                    style: TextStyle(color: Theme.of(context).colorScheme.primary),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),

              // Clear cart (bottom-left)
              if (FirebaseAuth.instance.currentUser != null && totalItems > 0)
                Positioned(
                  left: 16,
                  bottom: 16,
                  child: FloatingActionButton.small(
                    heroTag: 'catalog_clear_fab',
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (_) => AlertDialog(
                          title: const Text('Clear cart?'),
                          content: const Text('This will remove all items from your cart.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear')),
                          ],
                        ),
                      );
                      if (ok == true) {
                        await _clearCart();
                      }
                    },
                    tooltip: 'Clear cart',
                    child: const Icon(Icons.delete_sweep_outlined),
                  ),
                ),
            ],
          ),

          // Review & Send en floatingActionButton (SnackBars garantizados)
          floatingActionButton: (FirebaseAuth.instance.currentUser != null && totalItems > 0)
              ? FloatingActionButton.extended(
                  heroTag: 'catalog_cart_fab',
                  onPressed: _openSummary,
                  icon: const Icon(Icons.shopping_cart_checkout),
                  label: const Text('Review & Send Request'),
                )
              : null,
        );
      },
    );
  }

  Widget _placeholderThumb(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceVariant,
      child: const Center(child: Icon(Icons.image_not_supported)),
    );
  }
}

/// Resolves:
//  - String (direct https URL or a bare storage path)
//  - Map {url: "..."} (direct URL)
//  - Map {storagePath: "product-images/p1.jpg"} (Storage path → download URL)
class _ProductThumb extends StatelessWidget {
  final dynamic image;
  const _ProductThumb({required this.image});

  bool _looksLikeHttp(String s) => s.startsWith('http://') || s.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: Theme.of(context).colorScheme.surfaceVariant,
      child: const Center(child: Icon(Icons.image_not_supported)),
    );

    // Case 1: String
    if (image is String) {
      final s = image as String;
      if (_looksLikeHttp(s)) {
        return Image.network(
          s,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => placeholder,
          loadingBuilder: (c, child, p) => p == null
              ? child
              : Container(
                  color: Theme.of(context).colorScheme.surfaceVariant,
                  child: const Center(
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                ),
        );
      }
      // Maybe a bare storage path (e.g., "product-images/p1.jpg")
      return FutureBuilder<String>(
        future: storage.FirebaseStorage.instance.ref(s).getDownloadURL(),
        builder: (context, snap) {
          if (snap.hasError) return placeholder;
          if (!snap.hasData) {
            return Container(
              color: Theme.of(context).colorScheme.surfaceVariant,
              child: const Center(
                child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              ),
            );
          }
          return Image.network(snap.data!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => placeholder);
        },
      );
    }

    // Case 2: Map
    if (image is Map) {
      final m = image as Map;
      if (m['url'] is String) {
        final url = m['url'] as String;
        return Image.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => placeholder,
          loadingBuilder: (c, child, p) => p == null
              ? child
              : Container(
                  color: Theme.of(context).colorScheme.surfaceVariant,
                  child: const Center(
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                ),
        );
      } else if (m['storagePath'] is String) {
        final path = m['storagePath'] as String;
        return FutureBuilder<String>(
          future: storage.FirebaseStorage.instance.ref(path).getDownloadURL(),
          builder: (context, snap) {
            if (snap.hasError) return placeholder;
            if (!snap.hasData) {
              return Container(
                color: Theme.of(context).colorScheme.surfaceVariant,
                child: const Center(
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              );
            }
            return Image.network(snap.data!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => placeholder);
          },
        );
      }
    }

    return placeholder;
  }
}
