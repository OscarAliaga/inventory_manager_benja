// lib/src/services/product_image_uploader.dart
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:mime/mime.dart';

class ProductImageUploader {
  /// Lets the user pick an image and uploads it to Firebase Storage
  static Future<Map<String, String>?> pickAndUpload({
    required String productId,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );

    if (result == null || result.files.isEmpty) {
      return null; // user cancelled
    }

    final file = result.files.single;
    final bytes = file.bytes;
    final fileName = file.name;

    if (bytes == null) return null;

    final ref = FirebaseStorage.instance.ref('product-images/$productId/$fileName');

    final mime = lookupMimeType(fileName) ?? 'application/octet-stream';
    final metadata = SettableMetadata(contentType: mime);

    final uploadTask = await ref.putData(Uint8List.fromList(bytes), metadata);
    final url = await ref.getDownloadURL();

    return {
      'url': url,
      'storagePath': ref.fullPath,
    };
  }
}
