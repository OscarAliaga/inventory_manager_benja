// lib/src/services/inventory_service.dart
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart' show Firebase, FirebaseException;
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:mime/mime.dart';
import 'package:http/http.dart' as http; // <-- para descargar imágenes por URL (bulk)
/// Nota: el parseo CSV/TXT lo haremos en un util separado (file_parser.dart).
/// Aquí solo recibimos filas ya parseadas (List<Map<String,String>>).

/// Pick the correct Firebase Storage bucket:
/// - If [bucketGsUrl] is provided, normalize and use it
/// - Otherwise use the bucket from firebase_options.dart via Firebase.app().options
FirebaseStorage _pickStore(String? bucketGsUrl) {
  if (bucketGsUrl != null && bucketGsUrl.isNotEmpty) {
    final gs = bucketGsUrl.startsWith('gs://') ? bucketGsUrl : 'gs://$bucketGsUrl';
    return FirebaseStorage.instanceFor(bucket: gs);
  }
  final b = (Firebase.app().options.storageBucket ?? '').trim();
  final gs = b.startsWith('gs://') ? b : 'gs://$b';
  return FirebaseStorage.instanceFor(bucket: gs);
}

/// INVENTORY: physical stock in/out (+ adds, - removes)
Future<void> postInventoryTxn({
  required String productId,
  required int qty,
  String locationId = 'default', // kept for backwards-compat; single-warehouse is fine
}) async {
  final uid = FirebaseAuth.instance.currentUser?.uid ?? 'system';
  await FirebaseFirestore.instance.collection('inventory_transactions').add({
    'productId': productId,
    'qty': qty,
    'locationId': locationId,
    'type': qty >= 0 ? 'in' : 'out',
    'timestamp': FieldValue.serverTimestamp(), // rules: timestamp == request.time
    'userId': uid,                              // rules: userId == request.auth.uid
  });
}

Future<void> updateProduct(String productId, Map<String, dynamic> updates) async {
  final ref = FirebaseFirestore.instance.collection('products').doc(productId);
  await ref.update({
    ...updates,
    'updatedAt': FieldValue.serverTimestamp(),
  });
}

Future<void> deleteProduct(String productId) async {
  final batch = FirebaseFirestore.instance.batch();
  final productsRef = FirebaseFirestore.instance.collection('products').doc(productId);
  final privateRef = FirebaseFirestore.instance.collection('products_private').doc(productId);

  batch.delete(productsRef);
  batch.delete(privateRef);

  await batch.commit();
}

/// STORAGE: upload one product image, return {url, storagePath, path}
/// - Uploads to product-images/{productId}/...
/// - If your bucket is different from firebase_options.dart, pass [bucketGsUrl]
Future<Map<String, String>> uploadProductImage({
  required String productId,
  required Uint8List bytes,
  required String filename,
  String? bucketGsUrl, // e.g. 'gs://inventory-mvp-benja.firebasestorage.app'
}) async {
  final cleanName = filename.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  final stamped = '${DateTime.now().millisecondsSinceEpoch}_$cleanName';
  final path = 'product-images/$productId/$stamped';
  final mimeType = lookupMimeType(filename, headerBytes: bytes) ?? 'application/octet-stream';

  final store = _pickStore(bucketGsUrl);
  final ref = store.ref(path);

  try {
    await ref.putData(
      bytes,
      SettableMetadata(
        contentType: mimeType,
        cacheControl: 'public, max-age=3600',
      ),
    );
  } on FirebaseException catch (e) {
    debugPrint('🔥 Storage putData failed code=${e.code}, message=${e.message}');
    rethrow;
  }

  final url = await ref.getDownloadURL();
  // return both 'storagePath' (canonical) and 'path' (back-compat)
  return {'url': url, 'storagePath': path, 'path': path};
}

/// FIRESTORE: create product (public) + private twin; optional image
/// Stores images under 'images': [{url, storagePath, alt?}]
Future<String> createProductWithOptionalImage({
  // public
  required String name,
  required String description,
  required int priceCents,
  String? categoryId,
  List<String>? tags,
  bool isActive = true,
  String? sku, // if provided, used as doc ID

  // private
  double? cost,
  String? supplierId,
  int? reorderPoint,
  int? leadTimeDays,

  // image
  Uint8List? imageBytes,
  String? imageFilename,

  // storage bucket override
  String? bucketGsUrl,
}) async {
  final db = FirebaseFirestore.instance;
  final now = FieldValue.serverTimestamp();

  final docRef = (sku != null && sku.trim().isNotEmpty)
      ? db.collection('products').doc(sku.trim())
      : db.collection('products').doc();
  final productId = docRef.id;
  final privRef = db.collection('products_private').doc(productId);

  final batch = db.batch();

  batch.set(docRef, {
    'name': name,
    'description': description,
    'priceCents': priceCents,
    'price': priceCents / 100,
    if (categoryId != null && categoryId.isNotEmpty) 'categoryId': categoryId,
    'tags': (tags ?? []).where((t) => t.trim().isNotEmpty).toList(),
    'isActive': isActive,
    'available': 0,
    'images': [],
    'createdAt': now,
    'updatedAt': now,
  });

  batch.set(privRef, {
    if (cost != null) 'cost': cost,
    if (supplierId != null && supplierId.isNotEmpty) 'supplierId': supplierId,
    if (reorderPoint != null) 'reorderPoint': reorderPoint,
    if (leadTimeDays != null) 'leadTimeDays': leadTimeDays,
    'updatedAt': now,
  }, SetOptions(merge: true));

  await batch.commit();

  // If an image was provided, upload it to Storage and attach it
  if (imageBytes != null && imageFilename != null) {
    final uploaded = await uploadProductImage(
      productId: productId,
      bytes: imageBytes,
      filename: imageFilename,
      bucketGsUrl: bucketGsUrl,
    );
    await docRef.update({
      'images': [
        {
          'url': uploaded['url']!,
          'storagePath': uploaded['storagePath']!, // canonical
          'path': uploaded['path']!,               // back-compat
          'alt': 'Main image',
        }
      ],
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  return productId;
}

/// RESERVATIONS AUDIT: hold (+) or release (-) available stock (optional ledger)
Future<void> postReservationTxn({
  required String productId,
  required int qty,
  String locationId = 'default', // kept optional; ignored in single-warehouse flows
}) async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) throw Exception('You must be signed in to reserve.');
  if (qty == 0) return;

  await FirebaseFirestore.instance.collection('reservation_transactions').add({
    'productId': productId,
    'qty': qty,
    'locationId': locationId,
    'type': qty >= 0 ? 'reserve' : 'release',
    'timestamp': FieldValue.serverTimestamp(), // rules: timestamp == request.time
    'userId': uid,                              // rules: userId == request.auth.uid
  });
}

/// Create a customer-owned reservation in /reservations.
/// Matches rules that require:
/// - userId == auth.uid
/// - status == 'pending'
/// - positive qty
/// - createdAt == request.time
Future<String> createReservation({
  required String productId,
  required int qty,
  String? note,
}) async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) {
    throw FirebaseException(
      plugin: 'firebase_auth',
      code: 'not-authenticated',
      message: 'You must be signed in to reserve.',
    );
  }
  if (qty <= 0) {
    throw FirebaseException(
      plugin: 'app',
      code: 'invalid-argument',
      message: 'Quantity must be > 0.',
    );
  }

  final docRef = await FirebaseFirestore.instance.collection('reservations').add({
    'userId': uid,
    'productId': productId,
    'qty': qty,
    'status': 'pending',
    'note': note ?? '',
    'createdAt': FieldValue.serverTimestamp(), // rules: createdAt == request.time
  });

  return docRef.id;
}

/// Cancel your own reservation while it's still 'pending'.
/// Firestore rules allow owners to change only { status: 'cancelled' } from 'pending'.
Future<void> cancelMyPendingReservation(String reservationId) async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) {
    throw FirebaseException(
      plugin: 'firebase_auth',
      code: 'not-authenticated',
      message: 'You must be signed in to cancel reservations.',
    );
  }

  final ref = FirebaseFirestore.instance.collection('reservations').doc(reservationId);
  final snap = await ref.get();

  if (!snap.exists) {
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'not-found',
      message: 'Reservation not found.',
    );
  }

  final data = snap.data()!;
  if (data['userId'] != uid) {
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'permission-denied',
      message: 'You can only cancel your own reservation.',
    );
  }
  if (data['status'] != 'pending') {
    throw FirebaseException(
      plugin: 'app',
      code: 'failed-precondition',
      message: 'Only pending reservations can be cancelled.',
    );
  }

  await ref.update({'status': 'cancelled'});
}

/// Live list of the current user's reservations (most recent first).
Stream<QuerySnapshot<Map<String, dynamic>>> myReservationsStream() {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) {
    // Return an empty stream when not signed in
    return const Stream<QuerySnapshot<Map<String, dynamic>>>.empty();
  }
  return FirebaseFirestore.instance
      .collection('reservations')
      .where('userId', isEqualTo: uid)
      .orderBy('createdAt', descending: true)
      .snapshots();
}

/// ADMIN: Delete product + private doc + legacy stock docs + referenced images.
/// - No folder listing (avoids CORS noise on web).
/// - If your bucket differs from firebase_options.dart, pass [bucketGsUrl].
Future<void> adminDeleteProductCascade(
  String productId, {
  String? bucketGsUrl,
}) async {
  final fs = FirebaseFirestore.instance;
  final store = _pickStore(bucketGsUrl);

  // --- Read product to get referenced images ---
  final prodSnap = await fs.collection('products').doc(productId).get();
  final prodData = prodSnap.data() ?? {};
  final images = (prodData['images'] as List?) ?? const [];

  // --- 1) Delete Firestore docs first (clear error if not admin) ---
  final batch = fs.batch();
  batch.delete(fs.collection('products').doc(productId));
  batch.delete(fs.collection('products_private').doc(productId));
  try {
    final stockQs =
        await fs.collection('stock').where('productId', isEqualTo: productId).get();
    for (final d in stockQs.docs.take(450)) {
      batch.delete(d.reference);
    }
  } catch (_) {
    // ignore if stock collection doesn't exist
  }

  try {
    await batch.commit();
    debugPrint('✅ Firestore deleted: products/$productId + products_private/$productId + stock refs');
  } on FirebaseException catch (e) {
    debugPrint('🔥 Firestore batch failed code=${e.code}, message=${e.message}');
    rethrow; // Stop here if rules block delete (e.g., not admin)
  }

  // --- 2) Best-effort delete of Storage files (don’t fail whole op) ---
  for (final it in images) {
    try {
      if (it is Map && it['storagePath'] is String) {
        await store.ref(it['storagePath'] as String).delete();
        debugPrint('🗑️  Storage deleted ${it['storagePath']}');
      } else if (it is String && it.startsWith('product-images/')) {
        await store.ref(it).delete();
        debugPrint('🗑️  Storage deleted $it');
      }
    } on FirebaseException catch (e) {
      debugPrint('⚠️  Storage delete failed code=${e.code}, path=${it is Map ? it['storagePath'] : it}, msg=${e.message}');
    } catch (_) {
      // ignore
    }
  }
}

/* ================================
   CARGA MASIVA (ADMIN-ONLY)
   ================================ */

class BulkUploadResult {
  final int successCount;
  final List<BulkUploadError> errorDetails;
  BulkUploadResult({required this.successCount, required this.errorDetails});
}

class BulkUploadError {
  final int rowIndex; // 1-based (considerando header en 1)
  final String message;
  BulkUploadError({required this.rowIndex, required this.message});
}

/// rows: List<Map<col, val>> provenientes del parser CSV/TXT (con header)
/// imageFiles: archivos locales opcionales (match por image_ref == filename)
/// keys esperadas por fila (string): sku, name, description, category, price, cost,
///                                  initial_stock, image_ref, supplier, barcode, tags
Future<BulkUploadResult> bulkUploadInventory({
  required List<Map<String, String>> rows,
  required List<dynamic> imageFiles, // PlatformFile[] (file_picker), pero tip genérico para no acoplar
  bool allowHttpImageDownload = true,
  String defaultCategory = 'General',
  String? bucketGsUrl, // si deseas forzar un bucket específico
}) async {
  final firestore = FirebaseFirestore.instance;
  final store = _pickStore(bucketGsUrl);
  final uid = FirebaseAuth.instance.currentUser?.uid;

  // Check admin via custom claim 'role' (recomendado)
  final idToken = await FirebaseAuth.instance.currentUser?.getIdTokenResult();
  final role = idToken?.claims?['role'];
  if (role != 'admin') {
    return BulkUploadResult(
      successCount: 0,
      errorDetails: [BulkUploadError(rowIndex: 0, message: 'Usuario no autorizado (solo admin).')],
    );
  }

  // Index local de imágenes por filename (lowercase)
  final localImages = <String, Uint8List>{};
  for (final f in imageFiles) {
    try {
      final name = (f.name ?? '').toString().toLowerCase().trim();
      final bytes = f.bytes as Uint8List?;
      if (name.isNotEmpty && bytes != null) {
        localImages[name] = bytes;
      }
    } catch (_) {
      // Ignorar entradas sin bytes o sin nombre
    }
  }

  final errors = <BulkUploadError>[];
  int ok = 0;

  // Limites Firestore: hasta 500 operaciones por batch.
  // Por producto: products (1) + products_private (1) + stock (1) + txn (1) ~ 3-4 ops
  // Usamos chunks de ~100 filas.
  const chunkSize = 100;
  for (var offset = 0; offset < rows.length; offset += chunkSize) {
    final slice = rows.sublist(offset, (offset + chunkSize).clamp(0, rows.length));
    final batch = firestore.batch();

    // Guardamos tareas de subida de imagen (post-commit) y actualización de imageUrl
    final postImageTasks = <Future<void>>[];

    for (var i = 0; i < slice.length; i++) {
      final row = slice[i];
      final rowNum = 2 + offset + i; // header=1, primera fila=2

      try {
        // Campos (tolerantes a espacios y faltantes)
        final sku = _nz(row['sku']);
        final name = _nz(row['name']);
        final description = _nz(row['description']);
        final category = _nz(row['category'], defaultCategory);
        final priceStr = _nz(row['price']); // puede venir en decimales
        final price = double.tryParse(priceStr) ?? 0.0;
        final priceCents = (price * 100).round();
        final cost = double.tryParse(_nz(row['cost']));
        final initialStock = int.tryParse(_nz(row['initial_stock'])) ?? 0;
        final supplier = _nz(row['supplier']);
        final barcode = _nz(row['barcode']);
        final tags = _nz(row['tags']);
        final imageRef = _nz(row['image_ref']); // filename local o URL http(s)

        if (sku.isEmpty || name.isEmpty) {
          throw 'Faltan columnas obligatorias: sku y name.';
        }

        // Referencias por SKU como docId (idempotencia)
        final productRef = firestore.collection('products').doc(sku);
        final privateRef = firestore.collection('products_private').doc(sku);
        final stockRef = firestore.collection('stock').doc(sku);

        // Documento público (sin imageUrl aquí; usamos arreglo 'images' como tu patrón)
        batch.set(productRef, {
          'sku': sku,
          'name': name,
          'description': description,
          'category': category,
          'price': price,         // mantén ambos si en tu app necesitas 'price'
          'priceCents': priceCents,
          'tags': tags
              .split(';')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList(),
          'isActive': true,
          'available': 0,
          'images': [], // se llenará tras subir
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        // Documento privado
        batch.set(privateRef, {
          if (cost != null) 'cost': cost,
          if (supplier.isNotEmpty) 'supplierId': supplier,
          if (barcode.isNotEmpty) 'barcode': barcode,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        // Stock
        batch.set(stockRef, {
          'sku': sku,
          'productId': sku,
          'qty': initialStock,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));

        // Transacción de stock inicial (solo si != 0)
        if (initialStock != 0) {
          final txnRef = firestore.collection('inventory_transactions').doc();
          batch.set(txnRef, {
            'productId': sku,
            'qty': initialStock,
            'locationId': 'default',
            'type': initialStock >= 0 ? 'in' : 'out',
            'userId': uid ?? 'system',                    // ✅ debe llamarse userId
            'timestamp': FieldValue.serverTimestamp(),    // ✅ coincide con la regla
            'note': 'Carga masiva - stock inicial',
          });
        }

        // Subir imagen (si existe) y anexarla como entrada en 'images'
        if (imageRef.isNotEmpty) {
          postImageTasks.add(() async {
            try {
              final bytes = await _resolveImageBytes(
                imageRef: imageRef,
                localImages: localImages,
                allowHttp: allowHttpImageDownload,
              );
              if (bytes == null) return;

              final mime = lookupMimeType(imageRef, headerBytes: bytes) ?? 'image/jpeg';
              final ext = _extensionFromMime(mime);
              final storagePath = 'product-images/$sku/main$ext';
              final ref = store.ref(storagePath);

              final task = ref.putData(
                bytes,
                SettableMetadata(contentType: mime),
              );
              final snap = await task;
              final url = await snap.ref.getDownloadURL();

              await productRef.update({
                'images': FieldValue.arrayUnion([
                  {
                    'url': url,
                    'storagePath': storagePath,
                    'path': storagePath, // back-compat
                    'alt': 'Main image',
                  }
                ]),
                'updatedAt': FieldValue.serverTimestamp(),
              });
            } catch (e) {
              errors.add(BulkUploadError(rowIndex: rowNum, message: 'Imagen: $e'));
            }
          }());
        }

        ok++;
      } catch (e) {
        errors.add(BulkUploadError(rowIndex: rowNum, message: e.toString()));
      }
    }

    // Commit del batch (esta tanda)
    await batch.commit();
    // Esperar subidas de imágenes y updates de imageUrl
    await Future.wait(postImageTasks);
  }

  return BulkUploadResult(successCount: ok, errorDetails: errors);
}

String _nz(String? v, [String d = '']) => (v ?? '').trim();

String _extensionFromMime(String mime) {
  final m = mime.toLowerCase();
  if (m.endsWith('png')) return '.png';
  if (m.endsWith('webp')) return '.webp';
  if (m.endsWith('gif')) return '.gif';
  if (m.endsWith('jpeg') || m.endsWith('jpg')) return '.jpg';
  return '.jpg';
}

Future<Uint8List?> _resolveImageBytes({
  required String imageRef,
  required Map<String, Uint8List> localImages,
  required bool allowHttp,
}) async {
  final lc = imageRef.toLowerCase().trim();

  // 1) ¿Archivo local seleccionado?
  if (localImages.containsKey(lc)) return localImages[lc]!;

  // 2) ¿Coincide por nombre ignorando carpeta? (p.ej., "imagenes/cuaderno.jpg" vs "cuaderno.jpg")
  final justName = lc.split('/').isNotEmpty ? lc.split('/').last : lc;
  if (localImages.containsKey(justName)) return localImages[justName]!;

  // 3) ¿URL http(s)?
  if (allowHttp && (lc.startsWith('http://') || lc.startsWith('https://'))) {
    final res = await http.get(Uri.parse(imageRef));
    if (res.statusCode == 200) return Uint8List.fromList(res.bodyBytes);
    throw 'No se pudo descargar la URL (${res.statusCode}).';
  }

  // 4) No encontrada
  throw 'Imagen no encontrada: $imageRef (no coincide con archivos locales ni es URL válida).';
}
