import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/inventory_service.dart';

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
  String? _selectedLocationId; // set from stock docs; falls back to 'default'

  String _formatPrice(Map<String, dynamic> d) {
    if (d['priceCents'] is num) {
      final cents = (d['priceCents'] as num).toInt();
      return NumberFormat.simpleCurrency().format(cents / 100.0);
    }
    final price = (d['price'] as num?)?.toDouble() ?? 0.0;
    return NumberFormat.simpleCurrency().format(price);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final productRef =
        FirebaseFirestore.instance.collection('products').doc(widget.productId);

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

        // Collect images (can be empty)
        final List<Map<String, dynamic>> images = [];
        final imgs = data['images'];
        if (imgs is List) {
          for (final it in imgs) {
            if (it is Map && it['url'] is String) {
              images.add({'url': it['url'] as String, 'alt': (it['alt'] ?? '') as String});
            }
          }
        }

        // Tags (optional)
        final List<String> tags = [];
        final t = data['tags'];
        if (t is List) {
          for (final it in t) {
            if (it is String && it.trim().isNotEmpty) tags.add(it);
          }
        }

        return Scaffold(
          appBar: AppBar(title: Text(name)),
          body: Column(
            children: [
              // ====== IMAGE GALLERY ======
              AspectRatio(
                aspectRatio: 1.5,
                child: images.isEmpty
                    ? _placeholderHero()
                    : Stack(
                        children: [
                          PageView.builder(
                            controller: _pageCtrl,
                            itemCount: images.length,
                            onPageChanged: (i) => setState(() => _currentIdx = i),
                            itemBuilder: (_, i) {
                              final url = images[i]['url'] as String;
                              return Image.network(
                                url,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _placeholderThumb(context),
                                loadingBuilder: (context, child, progress) {
                                  if (progress == null) return child;
                                  return _loadingThumb(context);
                                },
                              );
                            },
                          ),
                          if (images.length > 1)
                            Positioned(
                              bottom: 8,
                              left: 0,
                              right: 0,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: List.generate(
                                  images.length,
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

              // ====== CONTENT ======
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Name + Price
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
                      const SizedBox(height: 6),

                      // Tags
                      if (tags.isNotEmpty)
                        Wrap(
                          spacing: 6,
                          runSpacing: -8,
                          children: [
                            for (final tag in tags)
                              Chip(
                                label: Text(tag),
                                side: BorderSide.none,
                                backgroundColor: Theme.of(context)
                                    .colorScheme
                                    .primaryContainer
                                    .withOpacity(.4),
                              ),
                          ],
                        ),

                      const SizedBox(height: 12),

                      // Description
                      if (desc.isNotEmpty)
                        Text(
                          desc,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),

                      const SizedBox(height: 16),

                      // Availability summary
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

                      const SizedBox(height: 12),

                      // Availability by location
                      const Text(
                        'Availability by location',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      _StockByLocation(productId: widget.productId),

                      const SizedBox(height: 16),

                      // ====== RESERVATIONS ======
                      const Text('Reserve stock',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),

                      // We query stock again here to drive the location dropdown & available at location
                      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        stream: FirebaseFirestore.instance
                            .collection('stock')
                            .where('productId', isEqualTo: widget.productId)
                            .orderBy('locationId')
                            .snapshots(),
                        builder: (context, stockSnap) {
                          final docs = stockSnap.data?.docs ?? [];

                          // Build list of locations with their available
                          final locations = <String>[];
                          final availMap = <String, int>{};

                          for (final doc in docs) {
                            final d = doc.data();
                            final loc = (d['locationId'] as String?) ?? 'default';
                            final avail = (d['available'] as num?)?.toInt() ??
                                ((d['onHand'] as num?)?.toInt() ?? 0);
                            if (!locations.contains(loc)) locations.add(loc);
                            availMap[loc] = avail;
                          }

                          // Ensure we always have at least 'default'
                          if (locations.isEmpty) locations.add('default');

                          // Keep selection stable
                          final currentLoc = (locations.contains(_selectedLocationId))
                              ? _selectedLocationId!
                              : locations.first;
                          if (_selectedLocationId != currentLoc) {
                            _selectedLocationId = currentLoc;
                          }

                          final locAvail = availMap[currentLoc] ?? 0;

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  DropdownButton<String>(
                                    value: currentLoc,
                                    items: locations
                                        .map((loc) => DropdownMenuItem<String>(
                                              value: loc,
                                              child: Text(loc),
                                            ))
                                        .toList(),
                                    onChanged: (v) => setState(() {
                                      _selectedLocationId = v;
                                      _reserveMsg = '';
                                    }),
                                  ),
                                  const SizedBox(width: 12),
                                  Chip(
                                    label: Text('Available here: $locAvail'),
                                    side: BorderSide.none,
                                    backgroundColor: Theme.of(context)
                                        .colorScheme
                                        .primaryContainer
                                        .withOpacity(.4),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 8),

                              Row(
                                children: [
                                  const Text('Qty'),
                                  const SizedBox(width: 12),
                                  SizedBox(
                                    width: 120,
                                    child: TextField(
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        border: OutlineInputBorder(),
                                      ),
                                      onChanged: (v) =>
                                          _reserveQty = int.tryParse(v) ?? 0,
                                    ),
                                  ),
                                  const SizedBox(width: 12),

                                  // Reserve
                                  FilledButton.icon(
                                    onPressed: (_reserveQty <= 0 || _reserveQty > locAvail)
                                        ? null
                                        : () async {
                                            try {
                                              await postReservationTxn(
                                                productId: widget.productId,
                                                qty: _reserveQty,
                                                locationId: currentLoc,
                                              );
                                              setState(() => _reserveMsg =
                                                  '✅ Reserved +$_reserveQty at $currentLoc');
                                            } catch (e) {
                                              setState(() =>
                                                  _reserveMsg = 'Error: $e');
                                            }
                                          },
                                    icon: const Icon(Icons.lock),
                                    label: const Text('Reserve'),
                                  ),
                                  const SizedBox(width: 8),

                                  // Release
                                  OutlinedButton.icon(
                                    onPressed: (_reserveQty <= 0)
                                        ? null
                                        : () async {
                                            try {
                                              await postReservationTxn(
                                                productId: widget.productId,
                                                qty: -_reserveQty,
                                                locationId: currentLoc,
                                              );
                                              setState(() => _reserveMsg =
                                                  '✅ Released -$_reserveQty at $currentLoc');
                                            } catch (e) {
                                              setState(() =>
                                                  _reserveMsg = 'Error: $e');
                                            }
                                          },
                                    icon: const Icon(Icons.lock_open),
                                    label: const Text('Release'),
                                  ),
                                  const SizedBox(width: 12),

                                  // Quick quantity nudges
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
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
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

  Widget _placeholderThumb(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceVariant,
      child: const Center(child: Icon(Icons.image_not_supported)),
    );
  }

  Widget _loadingThumb(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceVariant,
      child: const Center(
        child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
      ),
    );
  }
}

class _StockByLocation extends StatelessWidget {
  final String productId;
  const _StockByLocation({required this.productId});

  @override
  Widget build(BuildContext context) {
    final stockStream = FirebaseFirestore.instance
        .collection('stock')
        .where('productId', isEqualTo: productId)
        .orderBy('locationId')
        .snapshots();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stockStream,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(minHeight: 2),
          );
        }
        if (snap.hasError) {
          return Text('Error loading stock: ${snap.error}');
        }

        final docs = snap.data?.docs ?? [];
        if (docs.isEmpty) {
          return const Text('No per-location data yet.');
        }

        return Column(
          children: docs.map((doc) {
            final d = doc.data();
            final loc = (d['locationId'] as String?) ?? 'default';
            final onHand = (d['onHand'] as num?)?.toInt() ?? 0;
            final reserved = (d['reserved'] as num?)?.toInt() ?? 0;
            final avail = (d['available'] as num?)?.toInt() ?? (onHand - reserved);

            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.place),
              title: Text(loc),
              subtitle: Text('On hand: $onHand  •  Reserved: $reserved'),
              trailing: Chip(
                label: Text('Available: $avail'),
                side: BorderSide.none,
                backgroundColor:
                    Theme.of(context).colorScheme.primaryContainer.withOpacity(.4),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}
