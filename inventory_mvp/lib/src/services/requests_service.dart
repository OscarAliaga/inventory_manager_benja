// lib/src/services/requests_service.dart
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;

/// Envía el carrito del usuario autenticado como un "request" en /requests,
/// cumpliendo ESTRICTAMENTE tus reglas de seguridad:
/// keys permitidas: ["userId","status","items","totalCents","note","createdAt","updatedAt"]
/// items[i]: { productId(string), name(string), priceCents(int>=0), qty(int>0),
///             lineTotalCents(int>=0), [imageUrl(string opcional)] }
///
/// Estrategia:
/// - Lee /carts/{uid}/items
/// - Para cada item, usa name/priceCents del carrito si existen; si faltan, los busca en /products/{productId}
/// - Prefetch de products por lotes (whereIn / chunks de 10)
/// - Calcula lineTotalCents y totalCents como enteros
/// - Crea /requests con serverTimestamp()
class RequestsService {
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  RequestsService({
    FirebaseFirestore? db,
    FirebaseAuth? auth,
  })  : _db = db ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  Future<String> submitCartAsRequest({String note = ''}) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) {
      throw Exception('Debes iniciar sesión para enviar el pedido.');
    }
    final email = _auth.currentUser?.email ?? '';

    // Refresca el idToken para evitar reglas fallando por claims/estado viejo
    try {
      await _auth.currentUser?.getIdToken(true);
    } catch (_) {}

    debugPrint('[REQ] submitCartAsRequest → uid=$uid, note="${note.trim()}"');

    // 1) Leer items del carrito
    final itemsSnap =
        await _db.collection('carts').doc(uid).collection('items').get();

    debugPrint('[REQ] cart items = ${itemsSnap.docs.length}');
    if (itemsSnap.docs.isEmpty) {
      throw Exception('Tu carrito está vacío.');
    }
    if (itemsSnap.docs.length > 200) {
      throw Exception('Máximo 200 ítems por pedido.');
    }

    // --- Prefetch de products en lotes ---
    final productIds = <String>[];
    for (final d in itemsSnap.docs) {
      productIds.add(d.id); // cada docId es productId
    }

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
    debugPrint('[REQ] prefetched products = ${prodMap.length}');

    // 2) Normalizar ítems al shape exigido por las reglas
    final items = <Map<String, dynamic>>[];
    int totalCents = 0;

    for (final doc in itemsSnap.docs) {
      final data = doc.data();

      final productId = (data['productId'] ?? doc.id).toString().trim();
      if (productId.isEmpty) {
        throw Exception('Ítem inválido: productId vacío.');
      }

      final qtyRaw = data['qty'];
      final qty = (qtyRaw is int) ? qtyRaw : (qtyRaw is num ? qtyRaw.toInt() : 0);
      if (qty <= 0) {
        throw Exception('Ítem inválido: qty debe ser > 0.');
      }

      String name = (data['name'] ?? '').toString().trim();
      int? priceCents;

      final priceRaw = data['priceCents'];
      if (priceRaw is int) {
        priceCents = priceRaw;
      } else if (priceRaw is num) {
        priceCents = priceRaw.toInt();
      }

      // Si faltan, traer de /products (prefetched o lectura puntual)
      if (name.isEmpty || priceCents == null) {
        final p = prodMap[productId];
        if (p == null) {
          final prodSnap = await _db.collection('products').doc(productId).get();
          if (!prodSnap.exists) {
            throw Exception('Producto $productId no existe.');
          }
          prodMap[productId] = prodSnap.data() ?? <String, dynamic>{};
        }
        final pp = prodMap[productId] ?? {};
        if (name.isEmpty) {
          name = (pp['name'] ?? '').toString().trim();
        }
        if (priceCents == null) {
          final pc = pp['priceCents'];
          if (pc is int) {
            priceCents = pc;
          } else if (pp['price'] is num) {
            final priceDec = (pp['price'] as num).toDouble();
            priceCents = (priceDec * 100).round();
          }
        }
      }

      if (name.isEmpty) {
        throw Exception('Ítem inválido ($productId): name vacío.');
      }
      if (priceCents == null || priceCents < 0) {
        throw Exception('Ítem inválido ($productId): priceCents no válido.');
      }

      final lineTotalCents = priceCents * qty;
      totalCents += lineTotalCents;

      final item = <String, dynamic>{
        'productId': productId,
        'name': name,
        'priceCents': priceCents,
        'qty': qty,
        'lineTotalCents': lineTotalCents,
      };

      // imageUrl opcional: carrito -> products.images[0].url -> products.imageUrl
      if (data['imageUrl'] is String &&
          (data['imageUrl'] as String).trim().isNotEmpty) {
        item['imageUrl'] = (data['imageUrl'] as String).trim();
      } else {
        final pp = prodMap[productId] ?? {};
        final images = (pp['images'] as List?) ?? const [];
        if (images.isNotEmpty &&
            images.first is Map &&
            (images.first as Map)['url'] is String) {
          final url = (images.first as Map)['url'] as String;
          if (url.trim().isNotEmpty) {
            item['imageUrl'] = url.trim();
          }
        } else if (pp['imageUrl'] is String &&
            (pp['imageUrl'] as String).trim().isNotEmpty) {
          item['imageUrl'] = (pp['imageUrl'] as String).trim();
        }
      }

      items.add(item);
      debugPrint(
          '[REQ] item → pid=$productId, name="$name", qty=$qty, priceCents=$priceCents, line=$lineTotalCents');
    }

    debugPrint('[REQ] totalCents = $totalCents, itemsCount = ${items.length}');

    // 3) Construir payload EXACTO (sin campos extra)
    final now = FieldValue.serverTimestamp();
    final payload = <String, dynamic>{
      'userId': uid,
      'status': 'submitted',
      'items': items,
      'totalCents': totalCents,
      if (note.trim().isNotEmpty) 'note': note.trim(),
      'createdAt': now,
      'updatedAt': now,
    };

    debugPrint('[REQ] payload keys = ${payload.keys.toList()}');

    // 4) Crear el request (capturamos errores para log útil y rethrow)
    String requestId;
    try {
      final docRef = await _db.collection('requests').add(payload);
      requestId = docRef.id;
      debugPrint('[REQ] created request id=$requestId');
    } on FirebaseException catch (e) {
      debugPrint('🔥 Firestore add(requests) failed: code=${e.code} message=${e.message}');
      rethrow;
    } catch (e) {
      debugPrint('🔥 Firestore add(requests) failed (generic): $e');
      rethrow;
    }

    // 5) Enviar email de confirmación (opcional, si hay email y extensión instalada)
    try {
      if (email.isNotEmpty) {
        await _sendConfirmationEmail(
          toEmail: email,
          requestId: requestId,
          items: items,
          totalCents: totalCents,
          note: note.trim(),
        );
      } else {
        debugPrint('[REQ] skip email: user has no email on auth profile.');
      }
    } catch (e) {
      // No romper el flujo si /mail no está permitido/instalado.
      debugPrint('⚠️ email send skipped/failed: $e');
    }

    return requestId;
  }

  /// Escribe un request mínimo válido (para diagnosticar reglas "permission-denied").
  Future<String> diagnosticMinimalRequestWrite() async {
    final uid = _auth.currentUser?.uid;
    if (uid == null) {
      throw Exception('No hay sesión activa.');
    }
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

    try {
      final docRef = await _db.collection('requests').add(payload);
      debugPrint('✅ diagnosticMinimalRequestWrite OK → id=${docRef.id}');
      return docRef.id;
    } on FirebaseException catch (e) {
      debugPrint('❌ diagnosticMinimalRequestWrite FAIL: code=${e.code} message=${e.message}');
      rethrow;
    } catch (e) {
      debugPrint('❌ diagnosticMinimalRequestWrite FAIL (generic): $e');
      rethrow;
    }
  }

  // -------------------- Email helpers --------------------

  Future<void> _sendConfirmationEmail({
    required String toEmail,
    required String requestId,
    required List<Map<String, dynamic>> items,
    required int totalCents,
    String? note,
  }) async {
    final text = _buildTextEmail(requestId: requestId, items: items, totalCents: totalCents, note: note);
    final html = _buildHtmlEmail(requestId: requestId, items: items, totalCents: totalCents, note: note);

    await _db.collection('mail').add({
      'to': toEmail,
      'message': {
        'subject': 'Confirmación de pedido #$requestId',
        'text': text,
        'html': html,
      },
      'createdAt': FieldValue.serverTimestamp(),
    });
    debugPrint('[REQ] mail queued to $toEmail for request $requestId');
  }

  String _buildTextEmail({
    required String requestId,
    required List<Map<String, dynamic>> items,
    required int totalCents,
    String? note,
  }) {
    final sb = StringBuffer();
    sb.writeln('¡Gracias por tu pedido!');
    sb.writeln('N° de pedido: $requestId');
    sb.writeln('');
    sb.writeln('Resumen:');
    for (final it in items) {
      final n = (it['name'] ?? '').toString();
      final q = (it['qty'] as int?) ?? 0;
      final lt = (it['lineTotalCents'] as int?) ?? 0;
      final amount = (lt / 100).toStringAsFixed(2);
      sb.writeln('• $n × $q — \$$amount');
    }
    sb.writeln('');
    sb.writeln('Total: \$${(totalCents / 100).toStringAsFixed(2)}');
    if (note != null && note.isNotEmpty) {
      sb.writeln('Nota: $note');
    }
    return sb.toString();
  }

  String _buildHtmlEmail({
    required String requestId,
    required List<Map<String, dynamic>> items,
    required int totalCents,
    String? note,
  }) {
    final itemsHtml = items.map((it) {
      final n = _escapeHtml((it['name'] ?? '').toString());
      final q = (it['qty'] as int?) ?? 0;
      final lt = (it['lineTotalCents'] as int?) ?? 0;
      final amount = (lt / 100).toStringAsFixed(2);
      return '<li>$n × $q — <strong>\$$amount</strong></li>';
    }).join();

    final noteHtml = (note != null && note.isNotEmpty)
        ? '<p><strong>Nota:</strong> ${_escapeHtml(note)}</p>'
        : '';

    return '''
      <h2>¡Gracias por tu pedido!</h2>
      <p><strong>N° de pedido:</strong> $requestId</p>
      <h3>Resumen</h3>
      <ul>$itemsHtml</ul>
      <p><strong>Total:</strong> \$${(totalCents / 100).toStringAsFixed(2)}</p>
      $noteHtml
    ''';
  }

  String _escapeHtml(String s) {
    return s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  }
}
