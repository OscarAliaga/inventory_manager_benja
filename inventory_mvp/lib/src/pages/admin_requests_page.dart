import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../controllers/cart_controller.dart';

class AdminRequestsPage extends StatefulWidget {
  final CartController controller;
  const AdminRequestsPage({super.key, required this.controller});

  @override
  State<AdminRequestsPage> createState() => _AdminRequestsPageState();
}

class _AdminRequestsPageState extends State<AdminRequestsPage> {
  static const statuses = [
    'submitted',
    'confirmed',
    'preparing',
    'ready',
    'delivered',
    'cancelled',
  ];

  final _searchCtrl = TextEditingController();
  String _q = '';

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() {
      final v = _searchCtrl.text.trim();
      if (v != _q) setState(() => _q = v);
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _fmtCents(int cents) => NumberFormat.simpleCurrency().format(cents / 100.0);

  String _fmtTs(dynamic ts) {
    if (ts is Timestamp) {
      final dt = ts.toDate();
      return DateFormat('yyyy-MM-dd HH:mm').format(dt);
    }
    return '-';
  }

  Color _statusColor(String s, BuildContext context) {
    switch (s) {
      case 'submitted':
        return Colors.deepPurpleAccent;
      case 'confirmed':
        return Colors.blue;
      case 'preparing':
        return Colors.orange;
      case 'ready':
        return Colors.teal;
      case 'delivered':
        return Colors.green;
      case 'cancelled':
        return Theme.of(context).colorScheme.error;
      default:
        return Theme.of(context).colorScheme.primary;
    }
  }

  String? _nextStatus(String s) {
    switch (s) {
      case 'submitted':
        return 'confirmed';
      case 'confirmed':
        return 'preparing';
      case 'preparing':
        return 'ready';
      case 'ready':
        return 'delivered';
      default:
        return null; // delivered / cancelled → no siguiente
    }
  }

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
        body: Column(
          children: [
            // ======= Buscador global (por requestId o userId) =======
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Buscar por requestId o userId…',
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: _q.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Limpiar',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchCtrl.clear();
                            FocusScope.of(context).unfocus();
                          },
                        ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            // ======= Contenido por tabs =======
            Expanded(
              child: TabBarView(
                children: statuses.map((s) {
                  return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: widget.controller.adminRequestsStream(status: s),
                    builder: (context, snap) {
                      if (snap.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snap.hasError) {
                        return Center(child: Text('Error: ${snap.error}'));
                      }
                      final rawDocs = snap.data?.docs ?? [];
                      if (rawDocs.isEmpty) {
                        return Center(child: Text('No $s requests.'));
                      }

                      // Orden estable por createdAt desc (si existe)
                      final sorted = [...rawDocs]..sort((a, b) {
                        final ta = a.data()['createdAt'];
                        final tb = b.data()['createdAt'];
                        final da = ta is Timestamp ? ta.toDate() : DateTime.fromMillisecondsSinceEpoch(0);
                        final db = tb is Timestamp ? tb.toDate() : DateTime.fromMillisecondsSinceEpoch(0);
                        return db.compareTo(da);
                      });

                      // Filtro local por requestId o userId
                      final qLower = _q.toLowerCase();
                      final docs = qLower.isEmpty
                          ? sorted
                          : sorted.where((d) {
                              final id = d.id.toLowerCase();
                              final uid = (d.data()['userId'] as String? ?? '').toLowerCase();
                              return id.contains(qLower) || uid.contains(qLower);
                            }).toList();

                      if (docs.isEmpty) {
                        return Center(child: Text('Sin resultados para \"$_q\" en $s.'));
                      }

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
                          final updatedAt = data['updatedAt'];

                          final createdAtText = _fmtTs(createdAt);
                          final updatedAtText = _fmtTs(updatedAt);

                          final next = _nextStatus(status);

                          return ListTile(
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Request #$id — ${_shortUser(userId)}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Chip(
                                  label: Text(status),
                                  labelStyle: const TextStyle(color: Colors.white),
                                  backgroundColor: _statusColor(status, context),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Items: ${items.length}   ·   Total: ${_fmtCents(totalCents)}'),
                                Text('Creado: $createdAtText   ·   Actualizado: $updatedAtText'),
                              ],
                            ),
                            // ======= Acciones: Siguiente estado + menú =======
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (next != null && next != status)
                                  IconButton(
                                    tooltip: 'Mover a $next',
                                    icon: const Icon(Icons.fast_forward),
                                    onPressed: () async {
                                      // Confirmación ligera si el paso es a delivered
                                      if (next == 'delivered') {
                                        final ok = await showDialog<bool>(
                                          context: context,
                                          builder: (ctx) => AlertDialog(
                                            title: const Text('Confirmar entrega'),
                                            content: Text('¿Marcar el pedido #$id como entregado?'),
                                            actions: [
                                              TextButton(
                                                onPressed: () => Navigator.pop(ctx, false),
                                                child: const Text('No'),
                                              ),
                                              FilledButton(
                                                onPressed: () => Navigator.pop(ctx, true),
                                                child: const Text('Sí, marcar'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (ok != true) return;
                                      }
                                      try {
                                        await widget.controller.adminUpdateRequestStatus(requestId: id, status: next);
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(SnackBar(content: Text('Updated to $next')));
                                        }
                                      } on FirebaseException catch (e) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(content: Text('Firestore: ${e.code} • ${e.message}')),
                                          );
                                        }
                                      } catch (e) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(SnackBar(content: Text('Error: $e')));
                                        }
                                      }
                                    },
                                  ),
                                PopupMenuButton<String>(
                                  tooltip: 'Cambiar estado…',
                                  onSelected: (next) async {
                                    // Confirmación extra si cancela
                                    if (next == 'cancelled') {
                                      final ok = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text('Confirmar cancelación'),
                                          content: Text('¿Cancelar el pedido #$id?'),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(ctx, false),
                                              child: const Text('No'),
                                            ),
                                            FilledButton(
                                              onPressed: () => Navigator.pop(ctx, true),
                                              child: const Text('Sí, cancelar'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (ok != true) return;
                                    }

                                    try {
                                      await widget.controller.adminUpdateRequestStatus(requestId: id, status: next);
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(SnackBar(content: Text('Updated to $next')));
                                      }
                                    } on FirebaseException catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text('Firestore: ${e.code} • ${e.message}')),
                                        );
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(SnackBar(content: Text('Error: $e')));
                                      }
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    for (final t in statuses)
                                      PopupMenuItem(
                                        value: t,
                                        enabled: t != status, // evita elegir el mismo estado actual
                                        child: Text(t),
                                      ),
                                  ],
                                  child: const Icon(Icons.more_horiz),
                                ),
                              ],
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
                                              final name = (it is Map && it['name'] is String)
                                                  ? it['name'] as String
                                                  : 'Item';
                                              final qty = (it is Map && it['qty'] is int)
                                                  ? it['qty'] as int
                                                  : (it is Map && it['qty'] is num ? (it['qty'] as num).toInt() : 0);
                                              final lineTotalCents = (it is Map && it['lineTotalCents'] is int)
                                                  ? it['lineTotalCents'] as int
                                                  : 0;
                                              final imgUrl = (it is Map && it['imageUrl'] is String)
                                                  ? (it['imageUrl'] as String)
                                                  : null;

                                              return ListTile(
                                                dense: true,
                                                contentPadding: EdgeInsets.zero,
                                                leading: (imgUrl != null && imgUrl.trim().isNotEmpty)
                                                    ? ClipRRect(
                                                        borderRadius: BorderRadius.circular(6),
                                                        child: Image.network(
                                                          imgUrl,
                                                          width: 44,
                                                          height: 44,
                                                          fit: BoxFit.cover,
                                                        ),
                                                      )
                                                    : const Icon(Icons.inventory_2_outlined, size: 28),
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
          ],
        ),
      ),
    );
  }

  static String _shortUser(String uid) => uid.length <= 6 ? uid : '${uid.substring(0, 6)}…';
}
