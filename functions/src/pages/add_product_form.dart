import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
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
  final _tags = TextEditingController(); // CSV: "new,promo"
  bool _isActive = true;

  // private
  final _cost = TextEditingController();
  final _supplier = TextEditingController();
  final _reorder = TextEditingController();
  final _lead = TextEditingController();

  // image
  Uint8List? _imgBytes;
  String? _imgName;

  String _msg = '';
  bool _busy = false;

  Future<void> _pickImage() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (res != null && res.files.single.bytes != null) {
      setState(() {
        _imgBytes = res.files.single.bytes!;
        _imgName = res.files.single.name;
      });
    }
  }

  int _toCents(String input) {
    final n = double.tryParse(input.replaceAll(',', '.')) ?? 0;
    return (n * 100).round();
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

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() { _busy = true; _msg = ''; });
    try {
      final priceCents = _toCents(_price.text);
      final tags = _tags.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

      final productId = await createProductWithOptionalImage(
        name: _name.text.trim(),
        description: _desc.text.trim(),
        priceCents: priceCents,
        categoryId: _category.text.trim().isEmpty ? null : _category.text.trim(),
        tags: tags,
        isActive: _isActive,
        sku: _sku.text.trim().isEmpty ? null : _sku.text.trim(),
        cost: _cost.text.trim().isEmpty ? null : double.tryParse(_cost.text.trim().replaceAll(',', '.')),
        supplierId: _supplier.text.trim().isEmpty ? null : _supplier.text.trim(),
        reorderPoint: _reorder.text.trim().isEmpty ? null : int.tryParse(_reorder.text.trim()),
        leadTimeDays: _lead.text.trim().isEmpty ? null : int.tryParse(_lead.text.trim()),
        imageBytes: _imgBytes,
        imageFilename: _imgName,
      );

      setState(() {
        _msg = '✅ Product created: $productId';
        _imgBytes = null;
        _imgName = null;
      });
      _formKey.currentState!.reset();
      _name.clear(); _desc.clear(); _price.clear(); _sku.clear(); _category.clear();
      _tags.clear(); _cost.clear(); _supplier.clear(); _reorder.clear(); _lead.clear();
      _isActive = true;
    } catch (e) {
      setState(() => _msg = 'Error: $e');
    } finally {
      setState(() => _busy = false);
    }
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Create product', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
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
                decoration: const InputDecoration(labelText: 'Price (e.g., 9.99)'),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextFormField(controller: _sku, decoration: const InputDecoration(labelText: 'SKU (optional, becomes ID)'))),
                const SizedBox(width: 8),
                Expanded(child: TextFormField(controller: _category, decoration: const InputDecoration(labelText: 'Category (optional)'))),
              ]),
              const SizedBox(height: 8),
              TextFormField(controller: _tags, decoration: const InputDecoration(labelText: 'Tags (comma-separated)')),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('Active'),
                  Switch(value: _isActive, onChanged: (v) => setState(() => _isActive = v)),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: _pickImage,
                    icon: const Icon(Icons.image),
                    label: Text(_imgName == null ? 'Pick image' : _imgName!),
                  ),
                ],
              ),
              if (_imgBytes != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8.0),
                  child: SizedBox(height: 120, child: Image.memory(_imgBytes!)),
                ),
              const SizedBox(height: 12),
              const Divider(),
              const SizedBox(height: 12),
              const Text('Private (admins only)', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextFormField(controller: _cost, decoration: const InputDecoration(labelText: 'Cost (e.g., 4.20)'), keyboardType: const TextInputType.numberWithOptions(decimal: true))),
                const SizedBox(width: 8),
                Expanded(child: TextFormField(controller: _supplier, decoration: const InputDecoration(labelText: 'Supplier ID'))),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextFormField(controller: _reorder, decoration: const InputDecoration(labelText: 'Reorder point (int)'), keyboardType: TextInputType.number)),
                const SizedBox(width: 8),
                Expanded(child: TextFormField(controller: _lead, decoration: const InputDecoration(labelText: 'Lead time (days)'), keyboardType: TextInputType.number)),
              ]),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _submit,
                icon: const Icon(Icons.add),
                label: Text(_busy ? 'Working…' : 'Create product'),
              ),
              if (_msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8.0), child: Text(_msg)),
            ],
          ),
        ),
      ),
    );
  }
}
