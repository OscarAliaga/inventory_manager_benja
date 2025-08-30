// lib/src/widgets/admin_delete_button.dart
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import '../services/inventory_service.dart';

class AdminDeleteButton extends StatefulWidget {
  final String productId;
  final String? bucketGsUrl; // e.g. 'gs://inventory-mvp-benja.firebasestorage.app'
  const AdminDeleteButton({
    super.key,
    required this.productId,
    this.bucketGsUrl,
  });

  @override
  State<AdminDeleteButton> createState() => _AdminDeleteButtonState();
}

class _AdminDeleteButtonState extends State<AdminDeleteButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const SizedBox.shrink();

    final userDoc = FirebaseFirestore.instance.collection('users').doc(user.uid);

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: userDoc.snapshots(),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const SizedBox.shrink(); // don't flash the button while loading role
        }
        final role = snap.data?.data()?['role'];
        final isAdmin = role == 'admin';
        if (!isAdmin) return const SizedBox.shrink();

        return IconButton(
          tooltip: _busy ? 'Deleting…' : 'Delete product',
          onPressed: _busy
              ? null
              : () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (_) => AlertDialog(
                      title: const Text('Delete product?'),
                      content: const Text(
                        'This will remove the product, its private details, and all images.\n\n'
                        'This action cannot be undone.'
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: Theme.of(context).colorScheme.error,
                          ),
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Delete'),
                        ),
                      ],
                    ),
                  );

                  if (confirm != true) return;

                  setState(() => _busy = true);
                  try {
                    await adminDeleteProductCascade(
                      widget.productId,
                      bucketGsUrl: widget.bucketGsUrl,
                    );
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Product deleted.')),
                    );
                  } on FirebaseException catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Delete failed (${e.code}): ${e.message}')),
                    );
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Delete failed: $e')),
                    );
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          icon: _busy
              ? const SizedBox(
                  width: 18, height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_forever),
        );
      },
    );
  }
}
