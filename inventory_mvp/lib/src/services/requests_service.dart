// lib/src/services/requests_service.dart
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;

class RequestsService {
  // ===== Singleton =====
  RequestsService._({
    FirebaseFirestore? db,
    FirebaseAuth? auth,
  })  : _db = db ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  static final instance = RequestsService._();

  /// Permite seguir usando `RequestsService()` sin romper código existente.
  factory RequestsService() => instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  // ========= HISTORIAL de pedidos del usuario =========
  Stream<QuerySnapshot<Map<String, dynamic>>> myRequestsStream({
    String? uid,
    List<String>? statusIn,
    int limit = 100,
  }) {
    final _uid = uid ?? _auth.currentUser?.uid;
    if (_uid == null) {
      return const Stream<QuerySnapshot<Map<String, dynamic>>>.empty();
    }

    Query<Map<String, dynamic>> q =
        _db.collection('requests').where('userId', isEqualTo: _uid);

    if (statusIn != null && statusIn.isNotEmpty) {
      q = q.where('status', whereIn: statusIn);
    }

    return q.orderBy('createdAt', descending: true).limit(limit).snapshots();
  }

  // ========= BANDEJA de pedidos nuevos =========
  Stream<QuerySnapshot<Map<String, dynamic>>> submittedRequestsStream({int limit = 100}) {
    return _db
        .collection('requests')
        .where('status', isEqualTo: 'submitted')
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots();
  }

  Stream<int> submittedCountStream() {
    return submittedRequestsStream(limit: 200).map((qs) => qs.size);
  }

  Future<void> updateStatus({
    required String requestId,
    required String nextStatus,
  }) async {
    await _db.collection('requests').doc(requestId).update({
      'status': nextStatus,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // ========= ENVIAR carrito como pedido =========
  Future<String> submitCartAsRequest({
    String note = '',
    bool clearCart = false,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw Exception('Debes iniciar sesión para enviar el pedido.');
    final email = _auth.currentUser?.email ?? '';

    try {
      await _auth.currentUser?.getIdToken(true);
    } catch (_) {}

    debugPrint('[REQ] submitCartAsRequest → uid=$uid, note="${note.trim()}", clearCart=$clearCart');

    // 1) Leer items del carrito
    final itemsSnap = await _db.collection('carts').doc(uid).collection('items').get();
    if (itemsSnap.docs.isEmpty) throw Exception('Tu carrito está vacío.');
    if (itemsSnap.docs.length > 200) throw Exception('Máximo 200 ítems por pedido.');

    // 2) Prefetch de products
    final productIds = itemsSnap.docs.map((d) => d.id).toList();
    List<List<String>> _chunk(List<String> ids, int size) {
      final out = <List<String>>[];
      for (var i = 0; i < ids.length; i += size) {
        out.add(ids.sublist(i, i + size > ids.length ? ids.length : i + size));
      }
      return out;
    }

    final chunks = _chunk(productIds, 10);
    final Map<String, Map<String, dynamic>> prodMap = {};
    for (final c in chunks) {
      final q = await _db
          .collection('products')
          .where(FieldPath.documentId, whereIn: c)
          .get();
      for (final doc in q.docs) {
        prodMap[doc.id] = doc.data();
      }
    }

    // 3) Normalizar ítems
    final items = <Map<String, dynamic>>[];
    int totalCents = 0;

    for (final doc in itemsSnap.docs) {
      final data = doc.data();
      final productId = (data['productId'] ?? doc.id).toString().trim();
      if (productId.isEmpty) throw Exception('Ítem inválido: productId vacío.');

      final qty = (data['qty'] is int)
          ? data['qty'] as int
          : (data['qty'] is num ? (data['qty'] as num).toInt() : 0);
      if (qty <= 0) throw Exception('Ítem inválido: qty debe ser > 0.');

      String name = (data['name'] ?? '').toString().trim();
      int? priceCents = (data['priceCents'] is num)
          ? (data['priceCents'] as num).toInt()
          : null;

      // Fallback a /products si faltan campos
      if (name.isEmpty || priceCents == null) {
        final p = prodMap[productId] ??
            (await _db.collection('products').doc(productId).get()).data() ??
            {};
        if (name.isEmpty) name = (p['name'] ?? '').toString().trim();
        if (priceCents == null && p['priceCents'] is int) {
          priceCents = p['priceCents'];
        } else if (priceCents == null && p['price'] is num) {
          priceCents = ((p['price'] as num).toDouble() * 100).round();
        }
      }

      if (name.isEmpty) throw Exception('Ítem inválido ($productId): name vacío.');
      if (priceCents == null || priceCents < 0) {
        throw Exception('Ítem inválido ($productId): priceCents no válido.');
      }

      final lineTotalCents = priceCents * qty;
      totalCents += lineTotalCents;

      final item = {
        'productId': productId,
        'name': name,
        'priceCents': priceCents,
        'qty': qty,
        'lineTotalCents': lineTotalCents,
      };

      // imageUrl opcional
      if (data['imageUrl'] is String && (data['imageUrl'] as String).trim().isNotEmpty) {
        item['imageUrl'] = (data['imageUrl'] as String).trim();
      } else {
        final pp = prodMap[productId] ?? {};
        final images = (pp['images'] as List?) ?? const [];
        if (images.isNotEmpty &&
            images.first is Map &&
            (images.first as Map)['url'] is String) {
          item['imageUrl'] = (images.first as Map)['url'];
        } else if (pp['imageUrl'] is String && (pp['imageUrl'] as String).trim().isNotEmpty) {
          item['imageUrl'] = (pp['imageUrl'] as String).trim();
        }
      }

      items.add(item);
    }

    // 4) Construir payload exacto
    final now = FieldValue.serverTimestamp();
    final payload = {
      'userId': uid,
      'status': 'submitted',
      'items': items,
      'totalCents': totalCents,
      if (note.trim().isNotEmpty) 'note': note.trim(),
      'createdAt': now,
      'updatedAt': now,
    };

    // 5) Guardar en Firestore
    String requestId;
    try {
      final docRef = await _db.collection('requests').add(payload);
      requestId = docRef.id;
    } catch (e) {
      debugPrint('🔥 Firestore add(requests) failed: $e');
      rethrow;
    }

    // 6) Email confirmación opcional
    try {
      if (email.isNotEmpty) {
        await _sendConfirmationEmail(
          toEmail: email,
          requestId: requestId,
          items: items,
          totalCents: totalCents,
          note: note.trim(),
        );
      }
    } catch (e) {
      debugPrint('⚠️ email send skipped/failed: $e');
    }

    // 7) Clear cart opcional
    if (clearCart) {
      try {
        await _clearMyCart(uid);
      } catch (e) {
        debugPrint('⚠️ clear cart failed: $e');
      }
    }

    return requestId;
  }

  // ========= Helpers =========
  Future<String> diagnosticMinimalRequestWrite() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw Exception('No hay sesión activa.');
    try {
      await _auth.currentUser?.getIdToken(true);
    } catch (_) {}

    final payload = {
      'userId': uid,
      'status': 'submitted',
      'items': [
        {
          'productId': 'TEST-1',
          'name': 'Producto Test',
          'priceCents': 1000,
          'qty': 1,
          'lineTotalCents': 1000,
        }
      ],
      'totalCents': 1000,
      'note': 'diagnóstico',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    final docRef = await _db.collection('requests').add(payload);
    return docRef.id;
  }

  Future<void> _sendConfirmationEmail({
    required String toEmail,
    required String requestId,
    required List<Map<String, dynamic>> items,
    required int totalCents,
    String? note,
  }) async {
    final text = _buildTextEmail(requestId, items, totalCents, note);
    final html = _buildHtmlEmail(requestId, items, totalCents, note);

    await _db.collection('mail').add({
      'to': toEmail,
      'message': {
        'subject': 'Confirmación de pedido #$requestId',
        'text': text,
        'html': html,
      },
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  String _buildTextEmail(
      String requestId, List<Map<String, dynamic>> items, int totalCents, String? note) {
    final sb = StringBuffer();
    sb.writeln('¡Gracias por tu pedido!');
    sb.writeln('N° de pedido: $requestId\n');
    for (final it in items) {
      sb.writeln('• ${it['name']} × ${it['qty']} — \$${((it['lineTotalCents'] as int) / 100).toStringAsFixed(2)}');
    }
    sb.writeln('\nTotal: \$${(totalCents / 100).toStringAsFixed(2)}');
    if (note != null && note.isNotEmpty) sb.writeln('Nota: $note');
    return sb.toString();
  }

  String _buildHtmlEmail(
      String requestId, List<Map<String, dynamic>> items, int totalCents, String? note) {
    final itemsHtml = items.map((it) {
      return '<li>${it['name']} × ${it['qty']} — <strong>\$${((it['lineTotalCents'] as int) / 100).toStringAsFixed(2)}</strong></li>';
    }).join();
    final noteHtml =
        (note != null && note.isNotEmpty) ? '<p><strong>Nota:</strong> $note</p>' : '';
    return '''
      <h2>¡Gracias por tu pedido!</h2>
      <p><strong>N° de pedido:</strong> $requestId</p>
      <ul>$itemsHtml</ul>
      <p><strong>Total:</strong> \$${(totalCents / 100).toStringAsFixed(2)}</p>
      $noteHtml
    ''';
  }

  Future<void> _clearMyCart(String uid) async {
    final itemsRef = _db.collection('carts').doc(uid).collection('items');
    final snap = await itemsRef.get();
    if (snap.docs.isEmpty) return;
    const batchSize = 450;
    for (var i = 0; i < snap.docs.length; i += batchSize) {
      final slice = snap.docs.sublist(i, i + batchSize > snap.docs.length ? snap.docs.length : i + batchSize);
      final batch = _db.batch();
      for (final d in slice) {
        batch.delete(d.reference);
      }
      await batch.commit();
    }
  }
}
