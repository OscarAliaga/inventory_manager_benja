import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../services/inventory_service.dart';
import 'add_product_form.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});
  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  String? selectedProductId;
  int qty = 1;
  String message = '';

  @override
  Widget build(BuildContext context) {
    final productsStream = FirebaseFirestore.instance
        .collection('products')
        .orderBy('name')
        .snapshots();

    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: SingleChildScrollView( // <-- prevents RenderFlex overflow
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // ===== INVENTORY ADJUSTMENT =====
                const Text(
                  'Post inventory transaction',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),

                StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: productsStream,
                  builder: (context, snap) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: CircularProgressIndicator(),
                      );
                    }
                    if (snap.hasError) {
                      return Text('Error loading products: ${snap.error}');
                    }
                    final items = snap.data?.docs ?? [];

                    if (items.isEmpty) {
                      return const Text(
                        'No products yet. Use "Create product" below to add your first one.',
                        style: TextStyle(fontStyle: FontStyle.italic),
                      );
                    }

                    // Ensure current selection is valid
                    final ids = items.map((d) => d.id).toList();
                    final currentId =
                        (selectedProductId != null && ids.contains(selectedProductId))
                            ? selectedProductId!
                            : ids.first;

                    if (selectedProductId != currentId) {
                      // keep state in sync if list changed
                      selectedProductId = currentId;
                    }

                    final selectedDoc =
                        items.firstWhere((e) => e.id == currentId).data();
                    final available = (selectedDoc['available'] as num?)?.toInt() ?? 0;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          DropdownButton<String>(
                            value: currentId,
                            items: items.map((doc) {
                              final d = doc.data();
                              return DropdownMenuItem<String>(
                                value: doc.id,
                                child: Text(d['name'] ?? doc.id),
                              );
                            }).toList(),
                            onChanged: (v) => setState(() {
                              selectedProductId = v;
                              message = '';
                            }),
                          ),
                          const SizedBox(width: 16),
                          Chip(label: Text('Available: $available')),
                        ]),

                        const SizedBox(height: 12),

                        Row(children: [
                          const Text('Quantity'),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 120,
                            child: TextField(
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (v) => qty = int.tryParse(v) ?? 0,
                            ),
                          ),
                          const SizedBox(width: 12),

                          // Add stock
                          FilledButton.icon(
                            onPressed: (qty <= 0)
                                ? null
                                : () async {
                                    final id = selectedProductId;
                                    if (id == null) return;
                                    try {
                                      await postInventoryTxn(productId: id, qty: qty);
                                      setState(() => message = '✅ Added +$qty to $id');
                                    } catch (e) {
                                      setState(() => message = 'Error: $e');
                                    }
                                  },
                            icon: const Icon(Icons.add),
                            label: const Text('Add'),
                          ),
                          const SizedBox(width: 8),

                          // Remove stock
                          OutlinedButton.icon(
                            onPressed: (qty <= 0)
                                ? null
                                : () async {
                                    final id = selectedProductId;
                                    if (id == null) return;
                                    try {
                                      await postInventoryTxn(productId: id, qty: -qty);
                                      setState(() => message = '✅ Removed -$qty from $id');
                                    } catch (e) {
                                      setState(() => message = 'Error: $e');
                                    }
                                  },
                            icon: const Icon(Icons.remove),
                            label: const Text('Remove'),
                          ),

                          const SizedBox(width: 12),

                          // Quick nudge buttons
                          Wrap(spacing: 6, children: [
                            TextButton(
                              onPressed: () => setState(() => qty = 1),
                              child: const Text('+/-1'),
                            ),
                            TextButton(
                              onPressed: () => setState(() => qty = 5),
                              child: const Text('+/-5'),
                            ),
                            TextButton(
                              onPressed: () => setState(() => qty = 10),
                              child: const Text('+/-10'),
                            ),
                          ]),
                        ]),

                        const SizedBox(height: 8),
                        if (message.isNotEmpty) Text(message),
                      ],
                    );
                  },
                ),

                const SizedBox(height: 24),
                const Divider(),

                // ===== CREATE PRODUCT (ADMIN UI) =====
                const SizedBox(height: 12),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  initiallyExpanded: false,
                  title: const Text(
                    'Create product',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  children: const [
                    SizedBox(height: 8),
                    AddProductForm(),
                  ],
                ),

                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 12),

                // ===== RECENT TRANSACTIONS =====
                const Text('Recent transactions (last 20)'),
                const SizedBox(height: 8),

                // Give the list a fixed height inside the scroll view
                SizedBox(
                  height: 480,
                  child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('inventory_transactions')
                        .orderBy('timestamp', descending: true)
                        .limit(20)
                        .snapshots(),
                    builder: (context, snap) {
                      if (snap.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snap.hasError) {
                        return Center(
                          child: Text('Error loading transactions: ${snap.error}'),
                        );
                      }
                      final docs = snap.data?.docs ?? [];
                      if (docs.isEmpty) {
                        return const Center(child: Text('No transactions yet'));
                      }
                      return ListView.separated(
                        itemCount: docs.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final d = docs[i].data();
                          final when = (d['timestamp'] as Timestamp?)
                              ?.toDate()
                              .toLocal()
                              .toString();
                          return ListTile(
                            title: Text(
                              'Product: ${d['productId']}  |  Qty: ${d['qty']}',
                            ),
                            subtitle: Text(
                              'Type: ${d['type']}  •  ${d['locationId'] ?? 'default'}',
                            ),
                            trailing: Text(when ?? ''),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
