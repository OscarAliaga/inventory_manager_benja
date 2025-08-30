import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../controllers/cart_controller.dart';

class AdminRequestsPage extends StatelessWidget {
  final CartController controller;
  const AdminRequestsPage({super.key, required this.controller});

  static const statuses = [
    'submitted',
    'confirmed',
    'preparing',
    'ready',
    'delivered',
    'cancelled',
  ];

  String _fmtCents(int cents) => NumberFormat.simpleCurrency().format(cents / 100.0);

  @override
  Widget build(BuildContext context) {
    final tabs = statuses.map((s) => Tab(text: s)).toList();

    return DefaultTabController(
      length: statuses.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Admin — Requests'),
          bottom: TabBar(
            isScrollable: true,
            tabs: tabs, // <-- not const; built dynamically
          ),
        ),
        body: TabBarView(
          children: statuses.map((s) {
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: controller.adminRequestsStream(status: s),
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return Center(child: Text('Error: ${snap.error}'));
                }
                final docs = snap.data?.docs ?? [];
                if (docs.isEmpty) return Center(child: Text('No $s requests.'));

                return ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: docs.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final d = docs[i];
                    final data = d.data();
                    final id = d.id;
                    final items = (data['items'] as List?) ?? const [];
                    final totalCents = (data['totalCents'] as int?) ?? 0;
                    final userId = (data['userId'] as String?) ?? '';
                    final status = (data['status'] as String?) ?? '';
                    final createdAt = data['createdAt'];
                    String createdAtText = '';
                    if (createdAt is Timestamp) {
                      createdAtText = ' · ${createdAt.toDate()}';
                    }

                    return ListTile(
                      title: Text('Request #$id — ${_shortUser(userId)}'),
                      subtitle: Text(
                        'Status: $status   ·   Items: ${items.length}   ·   Total: ${_fmtCents(totalCents)}$createdAtText',
                      ),
                      trailing: PopupMenuButton<String>(
                        onSelected: (next) async {
                          try {
                            await controller.adminUpdateRequestStatus(requestId: id, status: next);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(SnackBar(content: Text('Updated to $next')));
                            }
                          } on FirebaseException catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(SnackBar(content: Text('Firestore: ${e.code} • ${e.message}')));
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                        itemBuilder: (_) => [
                          for (final t in statuses) PopupMenuItem(value: t, child: Text(t)),
                        ],
                        child: const Icon(Icons.more_horiz),
                      ),
                      onTap: () {
                        showDialog(
                          context: context,
                          builder: (_) => AlertDialog(
                            title: Text('Request #$id'),
                            content: SizedBox(
                              width: 420,
                              child: ListView(
                                shrinkWrap: true,
                                children: [
                                  // items detail
                                  for (final it in items)
                                    Builder(
                                      builder: (_) {
                                        final name = (it is Map && it['name'] is String) ? it['name'] as String : 'Item';
                                        final qty = (it is Map && it['qty'] is int)
                                            ? it['qty'] as int
                                            : (it is Map && it['qty'] is num ? (it['qty'] as num).toInt() : 0);
                                        final lineTotalCents = (it is Map && it['lineTotalCents'] is int)
                                            ? it['lineTotalCents'] as int
                                            : 0;
                                        return ListTile(
                                          dense: true,
                                          contentPadding: EdgeInsets.zero,
                                          title: Text('$name × $qty'),
                                          trailing: Text(
                                            _fmtCents(lineTotalCents),
                                            style: const TextStyle(fontWeight: FontWeight.w600),
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Close'),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                );
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  static String _shortUser(String uid) => uid.length <= 6 ? uid : '${uid.substring(0, 6)}…';
}
