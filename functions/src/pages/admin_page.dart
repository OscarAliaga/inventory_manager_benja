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
    

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Post inventory transaction', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: productsStream,
            builder: (context, snap) {
              if (!snap.hasData) return const CircularProgressIndicator();
              final items = snap.data!.docs;
              if (items.isEmpty) return const Text('No products. Add some in Firestore.');

              return DropdownButton<String>(
                value: selectedProductId ?? items.first.id,
                items: items.map((doc) {
                  final d = doc.data();
                  return DropdownMenuItem<String>(
                    value: doc.id,
                    child: Text(d['name'] ?? doc.id),
                  );
                }).toList(),
                onChanged: (v) => setState(() => selectedProductId = v),
              );
            },
          ),
          const SizedBox(height: 12),
          Row(children: [
            const Text('Quantity'),
            const SizedBox(width: 12),
            SizedBox(
              width: 120,
              child: TextField(
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(border: OutlineInputBorder()),
                onChanged: (v) => qty = int.tryParse(v) ?? 0,
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: () async {
                final id = selectedProductId;
                if (id == null) return;
                try {
                  await postInventoryTxn(productId: id, qty: qty);
                  setState(() => message = 'Transaction posted (qty: $qty)');
                } catch (e) {
                  setState(() => message = 'Error: $e');
                }
              },
              child: const Text('Post (+/-)'),
            )
          ]),
          const SizedBox(height: 8),
          Text(message),
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 12),
          const Text('Recent transactions (last 20)'),
          const SizedBox(height: 8),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('inventory_transactions')
                  .orderBy('timestamp', descending: true)
                  .limit(20)
                  .snapshots(),
              builder: (context, snap) {
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final docs = snap.data!.docs;
                return ListView.separated(
                  itemCount: docs.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final d = docs[i].data();
                    return ListTile(
                      title: Text('Product: ${d['productId']}  |  Qty: ${d['qty']}'),
                      subtitle: Text('Type: ${d['type']}  •  ${d['locationId'] ?? 'default'}'),
                      trailing: Text((d['timestamp'] as Timestamp?)?.toDate().toLocal().toString() ?? ''),
                    );
                  },
                );
              },
            ),
          )
        ],
      ),
    );
  }
}