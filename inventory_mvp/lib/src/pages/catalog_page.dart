import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'product_details_page.dart';

class CatalogPage extends StatelessWidget {
  const CatalogPage({super.key});

  String _formatPrice(Map<String, dynamic> d) {
    // Prefer integer cents; fallback to double price
    if (d['priceCents'] is num) {
      final cents = (d['priceCents'] as num).toInt();
      final value = cents / 100.0;
      return NumberFormat.simpleCurrency().format(value);
    }
    final price = (d['price'] as num?)?.toDouble() ?? 0.0;
    return NumberFormat.simpleCurrency().format(price);
  }

  @override
  Widget build(BuildContext context) {
    final stream = FirebaseFirestore.instance
        .collection('products')
        .where('isActive', isEqualTo: true)
        .orderBy('name')
        .snapshots();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(child: Text('Error loading products'));
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final docs = snap.data!.docs;
        if (docs.isEmpty) {
          return const Center(child: Text('No products yet'));
        }

        return ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          itemCount: docs.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final data = docs[i].data();
            final name = (data['name'] as String?) ?? 'Unnamed';
            final desc = (data['description'] as String?) ?? '';
            final available = (data['available'] as num?)?.toInt() ?? 0;
            final priceText = _formatPrice(data);

            // Get first image url if present
            String? imageUrl;
            final images = data['images'];
            if (images is List && images.isNotEmpty) {
              final first = images.first;
              if (first is Map && first['url'] is String) {
                imageUrl = first['url'] as String;
              }
            }

            return Card(
              elevation: 0,
              color: Theme.of(context).colorScheme.surface,
              child: InkWell(
                onTap: () {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ProductDetailsPage(productId: docs[i].id),
    ),
  );
}, // hook up product details later
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Thumbnail
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 72,
                          height: 72,
                          child: imageUrl != null && imageUrl.isNotEmpty
                              ? Image.network(
                                  imageUrl,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => _placeholderThumb(context),
                                  loadingBuilder: (context, child, progress) {
                                    if (progress == null) return child;
                                    return _loadingThumb(context);
                                  },
                                )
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
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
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

  Widget _loadingThumb(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceVariant,
      child: const Center(
        child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
      ),
    );
  }
}
