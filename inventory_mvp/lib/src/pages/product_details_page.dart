// lib/src/pages/product_details_page.dart
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart' as storage;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:firebase_auth/firebase_auth.dart';

import '../services/inventory_service.dart';
import '../controllers/cart_controller.dart';
import '../widgets/cart_summary_sheet.dart';

class ProductDetailsPage extends StatefulWidget {
  final String productId;
  const ProductDetailsPage({super.key, required this.productId});

  @override
  State<ProductDetailsPage> createState() => _ProductDetailsPageState();
}

class _ProductDetailsPageState extends State<ProductDetailsPage> {
  final _pageCtrl = PageController();
  int _currentIdx = 0;

  // Reservation UI state
  int _reserveQty = 1;
  String _reserveMsg = '';

  // Cart controller + live qty of this product
  final _cart = CartController();
  int _cartQty = 0;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _cartSub;

  @override
  void initState() {
    super.initState();
    // Escucha cambios en el carrito para este producto
    _cartSub = _cart.myCartItemsStream().listen((snap) {
      int q = 0;
      for (final d in snap.docs) {
        if (d.id == widget.productId) {
          q = (d.data()['qty'] as int?) ?? 0;
          break;
        }
      }
      if (mounted) setState(() => _cartQty = q);
    });
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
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
      final summary = await _cart.buildCartSummary();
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
              final id = await _cart.submitRequestFromCart(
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

  @override
  Widget build(BuildContext context) {
    final productRef =
        FirebaseFirestore.instance.collection('products').doc(widget.productId);
    final user = FirebaseAuth.instance.currentUser;

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: productRef.snapshots(),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (!snap.hasData || !snap.data!.exists) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Product not found')),
          );
        }

        final data = snap.data!.data()!;
        final name = (data['name'] as String?) ?? 'Unnamed';
        final desc = (data['description'] as String?) ?? '';
        final priceText = _formatPrice(data);
        final available = (data['available'] as num?)?.toInt() ?? 0;

        // Collect images in any supported shape
        final List<dynamic> rawImages = [];
        final imgs = data['images'];
        if (imgs is List && imgs.isNotEmpty) {
          rawImages.addAll(imgs);
        } else if (data['imageUrl'] is String) {
          rawImages.add(data['imageUrl']);
        } else if (data['storagePath'] is String) {
          rawImages.add({'storagePath': data['storagePath']});
        }

        return Scaffold(
          appBar: AppBar(title: Text(name)),
          body: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ====== IMAGE GALLERY (bounded height) ======
                      SizedBox(
                        height: 300, // bound height so huge images don't overflow
                        child: rawImages.isEmpty
                            ? _placeholderHero()
                            : Stack(
                                children: [
                                  PageView.builder(
                                    controller: _pageCtrl,
                                    itemCount: rawImages.length,
                                    onPageChanged: (i) => setState(() => _currentIdx = i),
                                    itemBuilder: (_, i) => _GalleryImage(image: rawImages[i]),
                                  ),
                                  if (rawImages.length > 1)
                                    Positioned(
                                      bottom: 8,
                                      left: 0,
                                      right: 0,
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: List.generate(
                                          rawImages.length,
                                          (i) => Container(
                                            width: 8,
                                            height: 8,
                                            margin: const EdgeInsets.symmetric(horizontal: 3),
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: i == _currentIdx
                                                  ? Colors.white
                                                  : Colors.white.withOpacity(0.4),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                      ),

                      const SizedBox(height: 16),

                      // ====== NAME + PRICE ======
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            priceText,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 8),

                      // ====== DESCRIPTION ======
                      if (desc.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12.0),
                          child: Text(
                            desc,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),

                      // ====== AVAILABILITY ======
                      Row(
                        children: [
                          Icon(
                            available > 0 ? Icons.inventory_2 : Icons.remove_shopping_cart,
                            color: available > 0
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            available > 0 ? 'Available: $available' : 'Out of stock',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: available > 0
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),
                      const Divider(height: 1),
                      const SizedBox(height: 16),

                      // ====== RESERVATIONS ======
                      const Text('Reserve stock',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),

                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          const Text('Qty'),
                          SizedBox(
                            width: 120,
                            child: TextField(
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(border: OutlineInputBorder()),
                              onChanged: (v) => _reserveQty = int.tryParse(v) ?? 0,
                            ),
                          ),

                          FilledButton.icon(
                            onPressed: (_reserveQty <= 0 || _reserveQty > available)
                                ? null
                                : () async {
                                    try {
                                      await postReservationTxn(
                                        productId: widget.productId,
                                        qty: _reserveQty,
                                      );
                                      setState(() => _reserveMsg = '✅ Reserved +$_reserveQty');
                                    } catch (e) {
                                      setState(() => _reserveMsg = 'Error: $e');
                                    }
                                  },
                            icon: const Icon(Icons.lock),
                            label: const Text('Reserve'),
                          ),

                          OutlinedButton.icon(
                            onPressed: (_reserveQty <= 0)
                                ? null
                                : () async {
                                    try {
                                      await postReservationTxn(
                                        productId: widget.productId,
                                        qty: -_reserveQty,
                                      );
                                      setState(() => _reserveMsg = '✅ Released -$_reserveQty');
                                    } catch (e) {
                                      setState(() => _reserveMsg = 'Error: $e');
                                    }
                                  },
                            icon: const Icon(Icons.lock_open),
                            label: const Text('Release'),
                          ),

                          // Quick nudges
                          Wrap(spacing: 6, children: [
                            TextButton(
                              onPressed: () => setState(() => _reserveQty = 1),
                              child: const Text('1'),
                            ),
                            TextButton(
                              onPressed: () => setState(() => _reserveQty = 5),
                              child: const Text('5'),
                            ),
                            TextButton(
                              onPressed: () => setState(() => _reserveQty = 10),
                              child: const Text('10'),
                            ),
                          ]),
                        ],
                      ),

                      if (_reserveMsg.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8.0),
                          child: Text(_reserveMsg),
                        ),

                      const SizedBox(height: 20),
                      const Divider(height: 1),
                      const SizedBox(height: 12),

                      // ====== CART CONTROLS (alineados con CatalogPage) ======
                      Text('Add to cart',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600)),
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
                                      await _cart.incrementCartQty(
                                        productId: widget.productId,
                                        delta: -1,
                                      );
                                    } catch (e) {
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Error: $e')),
                                      );
                                    }
                                  },
                          ),
                          Text('$_cartQty',
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                          IconButton(
                            icon: const Icon(Icons.add_circle_outline),
                            tooltip: 'Add one',
                            onPressed: user == null
                                ? null
                                : () async {
                                    try {
                                      await _cart.incrementCartQty(
                                        productId: widget.productId,
                                        delta: 1,
                                      );
                                    } catch (e) {
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Error: $e')),
                                      );
                                    }
                                  },
                          ),
                          const Spacer(),
                          if (_cartQty > 0)
                            Text(
                              'In cart: $_cartQty',
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.primary),
                            ),
                        ],
                      ),

                      const SizedBox(height: 12),

                      if (FirebaseAuth.instance.currentUser != null && _cartQty > 0)
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            onPressed: _openSummary,
                            icon: const Icon(Icons.shopping_cart_checkout),
                            label: const Text('Review & Send Request'),
                          ),
                        ),

                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _placeholderHero() {
    return Container(
      color: Colors.black12,
      child: const Center(
        child: Icon(Icons.image_not_supported, size: 48),
      ),
    );
  }
}

///
/// Gallery image widget (supports direct URLs and storage paths)
///
class _GalleryImage extends StatelessWidget {
  final dynamic image;
  const _GalleryImage({required this.image});

  bool _looksLikeHttp(String s) => s.startsWith('http://') || s.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: Theme.of(context).colorScheme.surfaceVariant,
      child: const Center(child: Icon(Icons.image_not_supported)),
    );

    Widget networkImg(String url) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 300),
          child: Image.network(
            url,
            fit: BoxFit.contain, // avoid stretching huge images
            errorBuilder: (_, __, ___) => placeholder,
            loadingBuilder: (c, child, prog) => prog == null
                ? child
                : Container(
                    color: Theme.of(context).colorScheme.surfaceVariant,
                    child: const Center(
                      child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                    ),
                  ),
          ),
        ),
      );
    }

    // String case
    if (image is String) {
      final s = image as String;
      if (_looksLikeHttp(s)) return networkImg(s);
      return FutureBuilder<String>(
        future: storage.FirebaseStorage.instance.ref(s).getDownloadURL(),
        builder: (context, snap) {
          if (snap.hasError) return placeholder;
          if (!snap.hasData) {
            return Container(
              color: Theme.of(context).colorScheme.surfaceVariant,
              child: const Center(
                child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
              ),
            );
          }
          return networkImg(snap.data!);
        },
      );
    }

    // Map case
    if (image is Map) {
      final m = image as Map;
      if (m['url'] is String) {
        return networkImg(m['url'] as String);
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
                  child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              );
            }
            return networkImg(snap.data!);
          },
        );
      }
    }

    // Fallback
    return placeholder;
  }
}
