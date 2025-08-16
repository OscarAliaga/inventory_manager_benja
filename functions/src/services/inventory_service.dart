import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:mime/mime.dart';

/// Upload one product image to Storage and return {url, path}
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

/// Create product (public doc) + private twin (products_private)
/// Optionally uploads 1 image and attaches it to the product doc.
/// Returns the new productId.
Future<String> createProductWithOptionalImage({
  // public
  required String name,
  required String description,
  required int priceCents, // store money as integer
  String? categoryId,
  List<String>? tags,
  bool isActive = true,
  String? sku, // if provided, used as document ID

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

  // Public product doc (only customer-safe fields)
  batch.set(docRef, {
    'name': name,
    'description': description,
    // keep both for now (easy display + safe math)
    'price': priceCents / 100,
    'priceCents': priceCents,
    if (categoryId != null && categoryId.isNotEmpty) 'categoryId': categoryId,
    'tags': (tags ?? []).where((t) => t.trim().isNotEmpty).toList(),
    'isActive': isActive,
    'available': 0, // Cloud Functions will maintain this after transactions
    'images': [],
    'createdAt': now,
    'updatedAt': now,
  });

  // Private doc (admins only)
  batch.set(privRef, {
    if (cost != null) 'cost': cost,
    if (supplierId != null && supplierId.isNotEmpty) 'supplierId': supplierId,
    if (reorderPoint != null) 'reorderPoint': reorderPoint,
    if (leadTimeDays != null) 'leadTimeDays': leadTimeDays,
  }, SetOptions(merge: true));

  await batch.commit();

  // Optional image upload then patch product.images
  if (imageBytes != null && imageFilename != null) {
    final uploaded = await uploadProductImage(
      productId: productId,
      bytes: imageBytes,
      filename: imageFilename,
    );
    await docRef.update({
      'images': [
        {
          'url': uploaded['url'],
          'path': uploaded['path'],
          'alt': 'Main image',
        }
      ],
      'updatedAt': now,
    });
  }

  return productId;
}

Future<void> postInventoryTxn({
  required String productId,
  required int qty, // + in / - out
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