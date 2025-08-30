// lib/src/widgets/cart_summary_sheet.dart
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import '../controllers/cart_controller.dart';

// Servicio que cumple reglas estrictas de /requests
import '../services/requests_service.dart';
// Para crear reservas si el usuario marca la opción
import '../services/inventory_service.dart';

// PARA DIAGNÓSTICO (solo usamos en _testMinimalRequestWrite)
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseException;

class CartSummarySheet extends StatefulWidget {
  final List<CartLine> lines;
  final int totalCents;
  final String Function(int) formatCents;

  /// Obsoleto: mantenido por compatibilidad; ya no se usa internamente.
  final Future<void> Function(String note, bool createReservations) onSubmit;

  const CartSummarySheet({
    super.key,
    required this.lines,
    required this.totalCents,
    required this.formatCents,
    required this.onSubmit, // kept for backward-compat
  });

  @override
  State<CartSummarySheet> createState() => _CartSummarySheetState();
}

class _CartSummarySheetState extends State<CartSummarySheet> {
  final _noteCtrl = TextEditingController();
  bool _createReservations = true;
  bool _submitting = false;

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  // --- LOGUEO DETALLADO PREVIO AL ENVÍO ---
  void _logCartLines() {
    debugPrint('🧾 Cart submit: items=${widget.lines.length} totalCents=${widget.totalCents}');
    for (final l in widget.lines) {
      final hasImg = (l.imageUrl != null && l.imageUrl!.trim().isNotEmpty);
      final qty = l.qty is int ? l.qty : (l.qty as num).toInt();
      debugPrint(
          '• productId=${l.productId} name="${l.name}" priceCents=${l.priceCents} qty=$qty '
          'lineTotal=${l.lineTotalCents} image=${hasImg ? 'yes' : 'no'}');
    }
  }

  // --- PRUEBA MÍNIMA PARA AISLAR REGLAS ---
  Future<void> _testMinimalRequestWrite() async {
    // Capturar messenger de forma segura (funciona incluso si este sheet se cierra)
    final nav = Navigator.of(context);
    final messenger =
        ScaffoldMessenger.maybeOf(context) ?? ScaffoldMessenger.maybeOf(nav.context);

    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) {
        messenger?.showSnackBar(const SnackBar(content: Text('No hay sesión activa')));
        return;
      }

      final db = FirebaseFirestore.instance;
      final payload = {
        'userId': uid,
        'status': 'submitted',
        'items': [
          {
            'productId': 'TEST-1',
            'name': 'Producto Test',
            'priceCents': 1000,      // int
            'qty': 2,                // int
            'lineTotalCents': 2000,  // int
          }
        ],
        'totalCents': 2000, // int
        'note': 'diagnóstico',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };

      await db.collection('requests').add(payload);
      debugPrint('✅ Minimal write OK (rules válidas)');
      messenger?.showSnackBar(const SnackBar(content: Text('Diagnóstico: write mínimo OK')));
    } on FirebaseException catch (e) {
      debugPrint('❌ Minimal write FAIL: code=${e.code} message=${e.message}');
      messenger?.showSnackBar(
        SnackBar(content: Text('Diagnóstico falló: ${e.code} • ${e.message}')),
      );
    } catch (e) {
      debugPrint('❌ Minimal write FAIL (generic): $e');
      messenger?.showSnackBar(SnackBar(content: Text('Diagnóstico falló: $e')));
    }
  }

  Future<void> _submit() async {
    // Capturar messenger y navigator ANTES de cualquier await
    final nav = Navigator.of(context);
    final messenger =
        ScaffoldMessenger.maybeOf(context) ?? ScaffoldMessenger.maybeOf(nav.context);

    if (widget.lines.isEmpty || widget.totalCents <= 0) {
      messenger?.showSnackBar(const SnackBar(content: Text('Tu carrito está vacío')));
      return;
    }

    setState(() => _submitting = true);
    _logCartLines(); // log previo

    try {
      // 1) Crear el request cumpliendo reglas (int, timestamps, shape exacto)
      final reqId =
          await RequestsService().submitCartAsRequest(note: _noteCtrl.text.trim());

      // 2) (Opcional) Crear reservas por ítem (no bloquea el flujo si alguna falla)
      if (_createReservations) {
        for (final l in widget.lines) {
          final qty = l.qty is int ? l.qty : (l.qty as num).toInt();
          if (qty > 0) {
            try {
              await createReservation(
                productId: l.productId,
                qty: qty,
                note: 'Auto-reserve for request $reqId',
              );
            } catch (e) {
              debugPrint('⚠️ Reserva fallida para ${l.productId}: $e');
            }
          }
        }
      }

      // Mostrar SnackBar con un messenger válido y luego cerrar el sheet
      messenger?.showSnackBar(SnackBar(content: Text('✅ Request sent: $reqId')));
      nav.pop();
    } on FirebaseException catch (e) {
      // Error “real” de Firestore (ej: permission-denied, invalid-argument…)
      debugPrint('🔥 Firestore add(requests) failed: code=${e.code} message=${e.message}');
      messenger?.showSnackBar(
        SnackBar(content: Text('Error Firestore: ${e.code} • ${e.message}')),
      );
    } catch (e) {
      // Otros errores de lógica/parseo/etc.
      debugPrint('🔥 Submit failed (generic): $e');
      messenger?.showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(left: 12, right: 12, bottom: bottom + 12, top: 12),
      child: SingleChildScrollView(
        // Deja que todo el sheet sea scrollable si el contenido es alto
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 4,
              width: 36,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: Colors.grey[400],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const Text(
              'Your Request',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),

            // Lista de ítems (no-scrollable aquí; el contenedor externo hace scroll)
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: widget.lines.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final l = widget.lines[i];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundImage: (l.imageUrl != null && l.imageUrl!.isNotEmpty)
                        ? NetworkImage(l.imageUrl!)
                        : null,
                    child: (l.imageUrl == null || l.imageUrl!.isEmpty)
                        ? const Icon(Icons.inventory_2_outlined)
                        : null,
                  ),
                  title: Text('${l.name} × ${l.qty}'),
                  subtitle: Text(widget.formatCents(l.priceCents)),
                  trailing: Text(
                    widget.formatCents(l.lineTotalCents),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                );
              },
            ),

            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: Text('Total', style: Theme.of(context).textTheme.titleMedium)),
                Text(
                  widget.formatCents(widget.totalCents),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _noteCtrl,
              decoration: const InputDecoration(
                labelText: 'Note to the seller (optional)',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
            CheckboxListTile(
              value: _createReservations,
              onChanged: (v) => setState(() => _createReservations = v ?? true),
              title: const Text('Auto-reserve items after submitting'),
              contentPadding: EdgeInsets.zero,
            ),
            const SizedBox(height: 8),

            // Botón principal
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send),
                label: Text(_submitting ? 'Submitting…' : 'Send Request'),
                onPressed: _submitting ? null : _submit,
              ),
            ),

            // Botón de diagnóstico (solo en debug)
            if (kDebugMode) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.bug_report_outlined),
                  label: const Text('Diagnosticar (debug)'),
                  onPressed: _testMinimalRequestWrite,
                ),
              ),
            ],

            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
