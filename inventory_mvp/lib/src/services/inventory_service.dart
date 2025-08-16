// lib/src/services/inventory_service.dart
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:mime/mime.dart';

/// INVENTORY: physical stock in/out (+ adds, - removes)
Future<void> postInventoryTxn({
  required String productId,
  required int qty,
  String locationId = 'default',
}) async {
  final uid = FirebaseAuth.instance.currentUser?.uid ?? 'system';
  await FirebaseFirestore.instance.collection('inventory_transactions').add({
    'productId': productId,
    'qty': qty,
    'locationId': locationId,
    'type': qty >= 0 ? 'in' : 'out',
    'timestamp': FieldValue.serverTimestamp(),
    'userId': uid,
  });
}

/// STORAGE: upload one product image, return {url, path}
Future<Map<String, String>> uploadProductImage({
  required String productId,
  required Uint8List bytes,
  required String filename,
}) async {
  final cleanName = filename.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  final stamped = '${DateTime.now().millisecondsSinceEpoch}_$cleanName';
  final path = 'products/$productId/$stamped';
  final mimeType = lookupMimeType(filename) ?? 'application/octet-stream';

  final ref = FirebaseStorage.instance.ref(path);
  await ref.putData(
    bytes,
    SettableMetadata(
      contentType: mimeType,
      cacheControl: 'public, max-age=3600',
    ),
  );
  final url = await ref.getDownloadURL();
  return {'url': url, 'path': path};
}

/// FIRESTORE: create product (public) + private twin; optional image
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
  }, SetOptions(merge: true));

  await batch.commit();

  if (imageBytes != null && imageFilename != null) {
    final uploaded = await uploadProductImage(
      productId: productId,
      bytes: imageBytes,
      filename: imageFilename,
    );
    await docRef.update({
      'images': [
        {'url': uploaded['url'], 'path': uploaded['path'], 'alt': 'Main image'}
      ],
      'updatedAt': now,
    });
  }

  return productId;
}

/// RESERVATIONS: hold (+) or release (-) available stock
Future<void> postReservationTxn({
  required String productId,
  required int qty,
  String locationId = 'default',
}) async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) throw Exception('You must be signed in to reserve.');
  if (qty == 0) return;

  await FirebaseFirestore.instance.collection('reservation_transactions').add({
    'productId': productId,
    'qty': qty,
    'locationId': locationId,
    'type': qty >= 0 ? 'reserve' : 'release',
    'timestamp': FieldValue.serverTimestamp(),
    'userId': uid,
  });
}
