// lib/src/controllers/cart_controller.dart
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class CartLine {
  final String productId;
  final String name;
  final int priceCents;
  final int qty;
  final int lineTotalCents;
  final String? imageUrl;

  CartLine({
    required this.productId,
    required this.name,
    required this.priceCents,
    required this.qty,
    required this.lineTotalCents,
    this.imageUrl,
  });
}

class CartSummary {
  final List<CartLine> lines;
  final int totalCents;
  CartSummary({required this.lines, required this.totalCents});
}

class CartController {
  // ---- Collections
  CollectionReference<Map<String, dynamic>> _cartItemsCol(String uid) =>
      FirebaseFirestore.instance.collection('carts').doc(uid).collection('items');

  // ---- Cart mutations

  /// Fija la cantidad exacta (0 elimina).
  /// Escribe solo {qty, addedAt} con merge:false para cumplir hasOnly(["qty","addedAt"])
  Future<void> setCartQty({
    required String productId,
    required int qty, // 0 removes
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      throw FirebaseException(plugin: 'auth', code: 'not-authenticated', message: 'Sign in required');
    }
    final ref = _cartItemsCol(uid).doc(productId);
    if (qty <= 0) {
      await ref.delete();
    } else {
      await ref.set(
        {'qty': qty, 'addedAt': FieldValue.serverTimestamp()},
        SetOptions(merge: false), // elimina campos legados
      );
    }
  }

  /// Incrementa/decrementa usando transacción para evitar condiciones de carrera.
  /// También sobrescribe el doc completo (merge:false) para limpiar campos extra.
  Future<void> incrementCartQty({required String productId, int delta = 1}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      throw FirebaseException(plugin: 'auth', code: 'not-authenticated', message: 'Sign in required');
    }

    final ref = _cartItemsCol(uid).doc(productId);
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final curr = (snap.data()?['qty'] as int?) ?? 0;
      final next = curr + delta;

      if (next <= 0) {
        tx.delete(ref);
      } else {
        tx.set(
          ref,
          {
            'qty': next,
            'addedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: false), // cumple con hasOnly y limpia legacy
        );
      }
    });
  }

  Future<void> clearMyCart() async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) {
    throw FirebaseException(plugin: 'auth', code: 'not-authenticated', message: 'Sign in required');
  }
  final col = _cartItemsCol(uid);
  final snap = await col.get();
  if (snap.docs.isEmpty) return;

  final batch = FirebaseFirestore.instance.batch();
  for (final d in snap.docs) {
    batch.delete(d.reference);
  }
  await batch.commit();
}

  /// (Opcional) Limpia ítems del carrito que tengan claves heredadas.
  /// No rompe nada; puedes llamarlo al iniciar el catálogo.
  Future<void> migrateCartSchemaOnce() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final items = await _cartItemsCol(uid).get();
    if (items.docs.isEmpty) return;

    final batch = FirebaseFirestore.instance.batch();
    for (final d in items.docs) {
      final qty = (d.data()['qty'] as int?) ?? 0;
      if (qty > 0) {
        batch.set(
          d.reference,
          {
            'qty': qty,
            'addedAt': (d.data()['addedAt'] is Timestamp)
                ? d.data()['addedAt']
                : FieldValue.serverTimestamp(),
          },
          SetOptions(merge: false),
        );
      } else {
        batch.delete(d.reference);
      }
    }
    await batch.commit();
  }

  // Stream para pintar cantidades en el catálogo
  Stream<QuerySnapshot<Map<String, dynamic>>> myCartItemsStream() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Stream<QuerySnapshot<Map<String, dynamic>>>.empty();
    return _cartItemsCol(uid).snapshots();
  }

  // ---- Build cart summary (join con products)
  Future<CartSummary> buildCartSummary() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      throw FirebaseException(plugin: 'auth', code: 'not-authenticated', message: 'Sign in required');
    }

    final itemsSnap = await _cartItemsCol(uid).get();
    if (itemsSnap.docs.isEmpty) return CartSummary(lines: const [], totalCents: 0);

    final ids = itemsSnap.docs.map((d) => d.id).toList();
    final chunks = <List<String>>[];
    for (var i = 0; i < ids.length; i += 10) {
      chunks.add(ids.sublist(i, i + 10 > ids.length ? ids.length : i + 10));
    }

    final db = FirebaseFirestore.instance;
    final prodDocs = <DocumentSnapshot<Map<String, dynamic>>>[];
    for (final c in chunks) {
      final q = await db.collection('products').where(FieldPath.documentId, whereIn: c).get();
      prodDocs.addAll(q.docs);
    }
    final Map<String, Map<String, dynamic>?> prodMap = {
      for (final d in prodDocs) d.id: d.data()
    };

    int total = 0;
    final lines = <CartLine>[];

    for (final it in itemsSnap.docs) {
      final pid = it.id;
      final qty = (it.data()['qty'] as int?) ?? 0;
      if (qty <= 0) continue;

      final p = prodMap[pid] ?? <String, dynamic>{};
      final name = (p['name'] as String?) ?? 'Producto';
      final priceCents = (p['priceCents'] as int?) ??
          (((p['price'] as num?)?.toDouble() ?? 0) * 100).round();

      String? imageUrl;
      final images = (p['images'] as List?) ?? const [];
      if (images.isNotEmpty && images.first is Map && (images.first as Map)['url'] is String) {
        imageUrl = (images.first as Map)['url'] as String;
      }

      final line = CartLine(
        productId: pid,
        name: name,
        priceCents: priceCents,
        qty: qty,
        lineTotalCents: priceCents * qty,
        imageUrl: imageUrl,
      );
      total += line.lineTotalCents;
      lines.add(line);
    }

    return CartSummary(lines: lines, totalCents: total);
  }

  // ---- Submit request (snapshot cart) — un batch para crear request y limpiar carrito
  Future<String> submitRequestFromCart({String note = '', bool createReservations = true}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      throw FirebaseException(plugin: 'auth', code: 'not-authenticated', message: 'Sign in required');
    }

    final summary = await buildCartSummary();
    if (summary.lines.isEmpty) {
      throw FirebaseException(plugin: 'app', code: 'empty-cart', message: 'Your cart is empty.');
    }

    final db = FirebaseFirestore.instance;
    final reqRef = db.collection('requests').doc();
    final now = FieldValue.serverTimestamp();

    // Prelectura del carrito
    final cartSnap = await _cartItemsCol(uid).get();

    // 1) Crear request + 2) limpiar carrito (batch atómico)
    final batch = db.batch();
    batch.set(reqRef, {
      'userId': uid,
      'status': 'submitted',
      'items': [
        for (final l in summary.lines)
          {
            'productId': l.productId,
            'name': l.name,
            'priceCents': l.priceCents,
            'qty': l.qty,
            'lineTotalCents': l.lineTotalCents,
            if (l.imageUrl != null) 'imageUrl': l.imageUrl,
          }
      ],
      'totalCents': summary.totalCents,
      if (note.trim().isNotEmpty) 'note': note.trim(),
      'createdAt': now,
      'updatedAt': now,
    });

    for (final d in cartSnap.docs) {
      batch.delete(d.reference);
    }

    await batch.commit();

    // 3) Reservas automáticas (best-effort, fuera del batch)
    if (createReservations) {
      for (final l in summary.lines) {
        try {
          await FirebaseFirestore.instance.collection('reservations').add({
            'userId': uid,
            'productId': l.productId,
            'qty': l.qty,
            'status': 'pending',
            'note': 'Auto-reserved from request ${reqRef.id}',
            'createdAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {
          // Ignorar fallos individuales
        }
      }
    }

    return reqRef.id;
  }

  // ---- Admin helpers
  Stream<QuerySnapshot<Map<String, dynamic>>> adminRequestsStream({String status = 'submitted'}) {
    return FirebaseFirestore.instance
        .collection('requests')
        .where('status', isEqualTo: status)
        .orderBy('createdAt', descending: true)
        .snapshots();
  }

  Future<void> adminUpdateRequestStatus({
    required String requestId,
    required String status, // 'confirmed','preparing','ready','delivered','cancelled'
  }) async {
    await FirebaseFirestore.instance.collection('requests').doc(requestId).update({
      'status': status,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }
}
