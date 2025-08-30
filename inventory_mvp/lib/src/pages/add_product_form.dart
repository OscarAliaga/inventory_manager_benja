import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import '../services/inventory_service.dart';

class AddProductForm extends StatefulWidget {
  const AddProductForm({super.key});
  @override
  State<AddProductForm> createState() => _AddProductFormState();
}

class _AddProductFormState extends State<AddProductForm> {
  final _formKey = GlobalKey<FormState>();

  // public
  final _name = TextEditingController();
  final _desc = TextEditingController();
  final _price = TextEditingController(); // "9.99"
  final _sku = TextEditingController();
  final _category = TextEditingController();
  final _tags = TextEditingController(); // "new,promo"
  bool _isActive = true;

  // private
  final _cost = TextEditingController();
  final _supplier = TextEditingController();
  final _reorder = TextEditingController();
  final _lead = TextEditingController();

  // images (multi but we’ll only use first for now in service)
  List<PlatformFile> _pickedImages = [];

  String _msg = '';
  bool _busy = false;

  int _toCents(String input) {
    final n = double.tryParse(input.replaceAll(',', '.')) ?? 0;
    return (n * 100).round();
  }

  Future<void> _pickImages() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false, // service currently supports 1
      withData: true, // required for web
    );
    if (res != null && res.files.isNotEmpty) {
      setState(() {
        _pickedImages = res.files.where((f) => f.bytes != null).toList();
      });
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _busy = true;
      _msg = '';
    });

    try {
      final priceCents = _toCents(_price.text);
      final tags = _tags.text
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();

      Uint8List? imgBytes;
      String? imgName;
      if (_pickedImages.isNotEmpty) {
        imgBytes = _pickedImages.first.bytes;
        imgName = _pickedImages.first.name;
      }

      final productId = await createProductWithOptionalImage(
        name: _name.text.trim(),
        description: _desc.text.trim(),
        priceCents: priceCents,
        sku: _sku.text.trim().isNotEmpty ? _sku.text.trim() : null,
        categoryId: _category.text.trim().isNotEmpty ? _category.text.trim() : null,
        tags: tags,
        isActive: _isActive,
        cost: _cost.text.trim().isNotEmpty
            ? double.tryParse(_cost.text.trim().replaceAll(',', '.'))
            : null,
        supplierId: _supplier.text.trim().isNotEmpty ? _supplier.text.trim() : null,
        reorderPoint: _reorder.text.trim().isNotEmpty ? int.tryParse(_reorder.text.trim()) : null,
        leadTimeDays: _lead.text.trim().isNotEmpty ? int.tryParse(_lead.text.trim()) : null,
        imageBytes: imgBytes,
        imageFilename: imgName,
      );

      setState(() {
        _msg = '✅ Product created: $productId';
        _pickedImages = [];
      });

      // reset form
      _formKey.currentState!.reset();
      _name.clear();
      _desc.clear();
      _price.clear();
      _sku.clear();
      _category.clear();
      _tags.clear();
      _cost.clear();
      _supplier.clear();
      _reorder.clear();
      _lead.clear();
      _isActive = true;
    } catch (e) {
      setState(() => _msg = '🔥 Error: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    _price.dispose();
    _sku.dispose();
    _category.dispose();
    _tags.dispose();
    _cost.dispose();
    _supplier.dispose();
    _reorder.dispose();
    _lead.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Create product',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _desc,
              decoration: const InputDecoration(labelText: 'Description'),
              maxLines: 2,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _price,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration:
                  const InputDecoration(labelText: 'Price (e.g., 9.99)'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: TextFormField(
                      controller: _sku,
                      decoration: const InputDecoration(
                          labelText: 'SKU (optional, becomes ID)'))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextFormField(
                      controller: _category,
                      decoration: const InputDecoration(
                          labelText: 'Category (optional)'))),
            ]),
            const SizedBox(height: 8),
            TextFormField(
                controller: _tags,
                decoration: const InputDecoration(
                    labelText: 'Tags (comma-separated)')),
            const SizedBox(height: 8),

            // Images picker & preview
            Row(
              children: [
                const Text('Active'),
                Switch(
                    value: _isActive,
                    onChanged: (v) => setState(() => _isActive = v)),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: _pickImages,
                  icon: const Icon(Icons.image),
                  label: Text(_pickedImages.isEmpty
                      ? 'Pick image'
                      : '${_pickedImages.length} selected'),
                ),
              ],
            ),
            if (_pickedImages.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _pickedImages.map((f) {
                    final bytes = f.bytes;
                    if (bytes == null) return const SizedBox.shrink();
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(bytes,
                          width: 96, height: 96, fit: BoxFit.cover),
                    );
                  }).toList(),
                ),
              ),

            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 12),
            const Text('Private (admins only)',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: TextFormField(
                controller: _cost,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration:
                    const InputDecoration(labelText: 'Cost (e.g., 4.20)'),
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: TextFormField(
                      controller: _supplier,
                      decoration:
                          const InputDecoration(labelText: 'Supplier ID'))),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: TextFormField(
                      controller: _reorder,
                      decoration: const InputDecoration(
                          labelText: 'Reorder point (int)'),
                      keyboardType: TextInputType.number)),
              const SizedBox(width: 8),
              Expanded(
                  child: TextFormField(
                      controller: _lead,
                      decoration:
                          const InputDecoration(labelText: 'Lead time (days)'),
                      keyboardType: TextInputType.number)),
            ]),
            const SizedBox(height: 12),

            FilledButton.icon(
              onPressed: _busy ? null : _submit,
              icon: const Icon(Icons.add),
              label: Text(_busy ? 'Working…' : 'Create product'),
            ),
            if (_msg.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 8.0), child: Text(_msg)),
          ]),
        ),
      ),
    );
  }
}
