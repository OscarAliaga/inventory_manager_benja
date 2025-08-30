// lib/src/pages/admin_page.dart
import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../services/inventory_service.dart';
import 'add_product_form.dart';
import '../widgets/admin_delete_button.dart';

// NUEVO: parser CSV/TXT
import '../utils/file_parser.dart';

// ===== NUEVO: badge + stream de requests =====
import '../widgets/requests_badge.dart';
import '../services/requests_service.dart';
import 'package:inventory_mvp/src/pages/admin_requests_page.dart';
import 'package:inventory_mvp/src/controllers/cart_controller.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});
  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  String? selectedProductId;
  int qty = 1;
  String message = '';

  // ===== NUEVO: estado para carga masiva =====
  bool _bulkLoading = false;
  String _bulkLog = '';

  // ===== NUEVO: sub para snackbar reactivo =====
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _reqSub;

  // ===== NUEVO: flags de secciones colapsables =====
  bool _expPostTxn = false;
  bool _expManage = false;
  bool _expRecent = false;

  @override
  void initState() {
    super.initState();
    // Suscribir a nuevos pedidos SOLO si es admin, para evitar consultas a /requests en clientes.
    _isAdmin().then((isAdmin) {
      if (!mounted || !isAdmin) return;
      _reqSub = RequestsService.instance
          .submittedRequestsStream(limit: 20)
          .listen((snap) {
        final added = snap.docChanges.where((c) => c.type == DocumentChangeType.added).toList();
        if (added.isNotEmpty && mounted) {
          final n = added.length;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(n == 1 ? '¡Nuevo pedido recibido!' : '¡$n nuevos pedidos!'),
              action: SnackBarAction(
                label: 'Ver',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => AdminRequestsPage(controller: CartController()),
                    ),
                  );
                },
              ),
              duration: const Duration(seconds: 6),
            ),
          );
        }
      }, onError: (err, st) {
        // Evitar ensuciar UI si el índice está construyéndose o falta.
        debugPrint('submittedRequestsStream error (ignorado): $err');
      });
    });
  }

  @override
  void dispose() {
    _reqSub?.cancel();
    super.dispose();
  }

  String _fmtPrice(Map<String, dynamic> d) {
    if (d['priceCents'] is num) {
      final cents = (d['priceCents'] as num).toInt();
      return NumberFormat.simpleCurrency().format(cents / 100.0);
    }
    final price = (d['price'] as num?)?.toDouble() ?? 0.0;
    return NumberFormat.simpleCurrency().format(price);
  }

  Future<bool> _isAdmin() async {
    try {
      final token = await FirebaseAuth.instance.currentUser?.getIdTokenResult(true);
      return token?.claims?['role'] == 'admin';
    } catch (_) {
      return false;
    }
  }

  // ===== NUEVO: flujo de carga masiva =====
  Future<void> _runBulkUpload() async {
    if (!await _isAdmin()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Solo el administrador puede usar esta función.')),
      );
      return;
    }

    setState(() {
      _bulkLoading = true;
      _bulkLog = 'Selecciona el archivo CSV/TXT…';
    });

    // 1) Seleccionar archivo CSV/TXT
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'txt'],
      withData: true,
    );

    if (picked == null || picked.files.isEmpty || picked.files.first.bytes == null) {
      setState(() {
        _bulkLoading = false;
        _bulkLog = 'No se seleccionó archivo.';
      });
      return;
    }
    final csvBytes = picked.files.first.bytes!;

    // 2) (Opcional) Seleccionar imágenes locales asociadas
    setState(() {
      _bulkLog = 'Selecciona imágenes (opcional)…';
    });
    final imgs = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: true,
      withData: true,
    );
    final imageFiles = imgs?.files ?? [];

    // 3) Parsear CSV/TXT
    setState(() {
      _bulkLog = 'Parseando archivo…';
    });
    List<Map<String, String>> rows = [];
    try {
      rows = parseDelimited(csvBytes); // soporta coma o tabulador
    } catch (e) {
      setState(() {
        _bulkLoading = false;
        _bulkLog = 'Error al parsear: $e';
      });
      return;
    }
    if (rows.isEmpty) {
      setState(() {
        _bulkLoading = false;
        _bulkLog = 'El archivo no contiene filas de datos.';
      });
      return;
    }

    // 4) Ejecutar carga masiva
    setState(() {
      _bulkLog = 'Subiendo inventario…';
    });
    final result = await bulkUploadInventory(
      rows: rows,
      imageFiles: imageFiles,
      allowHttpImageDownload: true, // permite URLs http(s) en image_ref
      defaultCategory: 'General',
      // bucketGsUrl: 'gs://TU_BUCKET', // opcional si quieres forzar bucket
    );

    // 5) Mostrar resumen
    setState(() {
      _bulkLoading = false;
      _bulkLog = [
        '✅ Éxitos: ${result.successCount}',
        if (result.errorDetails.isNotEmpty) '❌ Errores: ${result.errorDetails.length}',
        ...result.errorDetails.take(50).map((e) => '- Fila ${e.rowIndex}: ${e.message}'),
        if (result.errorDetails.length > 50) '… (${result.errorDetails.length - 50} errores más)'
      ].join('\n');
    });

    // Feedback visual
    if (mounted) {
      final ok = result.successCount;
      final err = result.errorDetails.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Carga masiva finalizada • Éxitos: $ok  • Errores: $err')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final productsStream =
        FirebaseFirestore.instance.collection('products').orderBy('name').snapshots();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Panel Admin'),
        actions: [
          // Mostrar el badge SOLO a admins
          FutureBuilder<bool>(
            future: _isAdmin(),
            builder: (context, snap) {
              final isAdmin = snap.data == true;
              if (!isAdmin) return const SizedBox.shrink();
              return RequestsBadgeButton(
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => AdminRequestsPage(controller: CartController()),
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // ===== CARGA MASIVA (ADMIN) + LOG OUT =====
                  FutureBuilder<bool>(
                    future: _isAdmin(),
                    builder: (context, snap) {
                      final isAdmin = snap.data == true;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text(
                                'Herramientas de administrador',
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(width: 12),
                              if (isAdmin)
                                FilledButton.icon(
                                  onPressed: _bulkLoading ? null : _runBulkUpload,
                                  icon: const Icon(Icons.file_upload),
                                  label: const Text('Carga masiva de inventario (CSV/TXT)'),
                                ),
                              const Spacer(),
                              // === Botón Log out ===
                              IconButton(
                                tooltip: 'Log out',
                                icon: const Icon(Icons.logout),
                                onPressed: () async {
                                  try {
                                    await FirebaseAuth.instance.signOut();
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Sesión cerrada')),
                                    );
                                  } catch (e) {
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Error al cerrar sesión: $e')),
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (!isAdmin) const Text('Esta sección es exclusiva para administradores.'),
                          if (_bulkLoading) const LinearProgressIndicator(),
                          if (_bulkLog.isNotEmpty)
                            Container(
                              margin: const EdgeInsets.only(top: 8, bottom: 16),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.black12,
                              ),
                              child: Text(_bulkLog),
                            ),
                          const Divider(),
                        ],
                      );
                    },
                  ),

                  // ===== INVENTORY ADJUSTMENT (colapsable) =====
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: _expPostTxn,
                    onExpansionChanged: (v) => setState(() => _expPostTxn = v),
                    title: const Text(
                      'Post inventory transaction',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    childrenPadding: const EdgeInsets.only(top: 12, bottom: 4),
                    children: [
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
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text('Error loading products: ${snap.error}'),
                            );
                          }
                          final items = snap.data?.docs ?? [];

                          if (items.isEmpty) {
                            return const Padding(
                              padding: EdgeInsets.only(bottom: 12),
                              child: Text(
                                'No products yet. Use "Create product" below to add your first one.',
                                style: TextStyle(fontStyle: FontStyle.italic),
                              ),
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
                    ],
                  ),

                  const SizedBox(height: 24),
                  const Divider(),

                  // ===== CREATE PRODUCT (ADMIN UI) =====
                  const SizedBox(height: 12),
                  const ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: false,
                    title: Text(
                      'Create product',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    children: [
                      SizedBox(height: 8),
                      AddProductForm(),
                    ],
                  ),

                  const SizedBox(height: 24),
                  const Divider(),

                  // ===== PRODUCTS (MANAGE) colapsable =====
                  const SizedBox(height: 12),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: _expManage,
                    onExpansionChanged: (v) => setState(() => _expManage = v),
                    title: const Text(
                      'Products (Manage/Edit)',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    children: [
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 520, // fixed height so the outer page remains scrollable
                        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                          stream: FirebaseFirestore.instance
                              .collection('products')
                              .orderBy('name')
                              .limit(200)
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
                              return const Center(child: Text('No products yet'));
                            }

                            return ListView.separated(
                              itemCount: docs.length,
                              separatorBuilder: (_, __) => const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final doc = docs[i];
                                final data = doc.data();
                                final name = (data['name'] as String?) ?? 'Unnamed';
                                final priceText = _fmtPrice(data);
                                final avail = (data['available'] as num?)?.toInt() ?? 0;
                                final isActive = data['isActive'] == true;

                                return ListTile(
                                  title: Text(name),
                                  subtitle: Text(
                                    '$priceText • Available: $avail${isActive ? '' : ' • inactive'}',
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      // EDIT button — opens sheet
                                      IconButton(
                                        tooltip: 'Edit',
                                        icon: const Icon(Icons.edit),
                                        onPressed: () => _openEditSheet(context, doc.id, data),
                                      ),
                                      const SizedBox(width: 4),
                                      // Admin-only delete button
                                      AdminDeleteButton(
                                        productId: doc.id,
                                      ),
                                    ],
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 24),
                  const Divider(),

                  // ===== RECENT TRANSACTIONS colapsable =====
                  const SizedBox(height: 12),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    initiallyExpanded: _expRecent,
                    onExpansionChanged: (v) => setState(() => _expRecent = v),
                    title: const Text('Recent transactions (last 20)'),
                    children: [
                      const SizedBox(height: 8),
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
                                final when = (d['timestamp'] as Timestamp?)?.toDate().toLocal().toString();
                                return ListTile(
                                  title: Text('Product: ${d['productId']}  |  Qty: ${d['qty']}'),
                                  subtitle: Text('Type: ${d['type']}  •  ${d['locationId'] ?? 'default'}'),
                                  trailing: Text(when ?? ''),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===== Edit sheet =====
  Future<void> _openEditSheet(
    BuildContext context,
    String productId,
    Map<String, dynamic> product,
  ) async {
    final nameC = TextEditingController(text: (product['name'] ?? '').toString());
    final descC = TextEditingController(text: (product['description'] ?? '').toString());
    final priceCents = (product['priceCents'] is num) ? (product['priceCents'] as num).toInt() : null;
    final priceC = TextEditingController(
      text: priceCents != null
          ? (priceCents / 100.0).toStringAsFixed(2)
          : (((product['price'] ?? 0) as num).toDouble()).toStringAsFixed(2),
    );
    final skuC = TextEditingController(text: (product['sku'] ?? productId).toString());
    final categoryC =
        TextEditingController(text: (product['category'] ?? product['categoryId'] ?? '').toString());
    final tagsC = TextEditingController(
      text: product['tags'] is List ? (product['tags'] as List).join(',') : '',
    );
    bool isActive = (product['isActive'] ?? true) == true;

    Uint8List? pickedBytes;
    String? pickedFilename;

    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx, setM) {
          Future<void> _pickImg() async {
            final res = await FilePicker.platform.pickFiles(
              type: FileType.image,
              allowMultiple: false,
              withData: true, // required on web
            );
            if (res != null && res.files.isNotEmpty && res.files.first.bytes != null) {
              setM(() {
                pickedBytes = res.files.first.bytes!;
                pickedFilename = res.files.first.name;
              });
            }
          }

          Future<void> _save() async {
            try {
              final name = nameC.text.trim();
              final desc = descC.text.trim();
              final priceStr = priceC.text.trim().replaceAll(',', '.');
              final priceNum = double.tryParse(priceStr) ?? 0.0;
              final priceCentsNew = (priceNum * 100).round();
              final category = categoryC.text.trim();
              final tags =
                  tagsC.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

              final docRef = FirebaseFirestore.instance.collection('products').doc(productId);

              // Optional: upload a new image and append to images[]
              Map<String, String>? uploaded;
              if (pickedBytes != null && pickedFilename != null) {
                uploaded = await uploadProductImage(
                  productId: productId,
                  bytes: pickedBytes!,
                  filename: pickedFilename!,
                );
              }

              // Build update map
              final update = <String, dynamic>{
                'name': name,
                'description': desc,
                'priceCents': priceCentsNew,
                'price': priceNum,
                'isActive': isActive,
                'sku': skuC.text.trim().isNotEmpty ? skuC.text.trim() : productId,
                'updatedAt': FieldValue.serverTimestamp(),
                'tags': tags,
                if (category.isNotEmpty) 'category': category else 'category': FieldValue.delete(),
              };

              if (uploaded != null) {
                final current = (product['images'] as List?) ?? [];
                final next = [
                  ...current,
                  {
                    'url': uploaded['url'],
                    'storagePath': uploaded['storagePath'],
                    'alt': 'Image ${DateTime.now().millisecondsSinceEpoch}',
                  }
                ];
                update['images'] = next;
              }

              await docRef.set(update, SetOptions(merge: true));

              if (context.mounted) {
                Navigator.pop(context); // close sheet
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Product updated')),
                );
              }
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Save failed: $e')),
              );
            }
          }

          return Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 16,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Edit product ($productId)', style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  TextField(controller: nameC, decoration: const InputDecoration(labelText: 'Name')),
                  const SizedBox(height: 8),
                  TextField(
                      controller: descC,
                      decoration: const InputDecoration(labelText: 'Description'),
                      maxLines: 3),
                  const SizedBox(height: 8),
                  TextField(
                    controller: priceC,
                    decoration: const InputDecoration(labelText: 'Price (e.g., 9.99)'),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                          child: TextField(
                              controller: skuC, decoration: const InputDecoration(labelText: 'SKU'))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: TextField(
                              controller: categoryC,
                              decoration: const InputDecoration(labelText: 'Category'))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                      controller: tagsC,
                      decoration: const InputDecoration(labelText: 'Tags (comma-separated)')),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text('Active'),
                      Switch(value: isActive, onChanged: (v) => setM(() => isActive = v)),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        onPressed: _pickImg,
                        icon: const Icon(Icons.image),
                        label: Text(pickedFilename == null ? 'Add image' : pickedFilename!),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                      const SizedBox(width: 12),
                      FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('Save')),
                    ],
                  ),
                ],
              ),
            ),
          );
        });
      },
    );
  }
}
