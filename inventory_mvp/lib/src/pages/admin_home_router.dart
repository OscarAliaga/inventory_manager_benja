import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/requests_service.dart';
import 'admin_requests_page.dart';
import 'admin_page.dart';
import '../controllers/cart_controller.dart';


/// Router muy simple: si hay pedidos nuevos, sugiere ir a la bandeja.
class AdminHomeRouter extends StatelessWidget {
  const AdminHomeRouter({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = CartController(); // <-- crea tu controlador aquí

    return StreamBuilder(
      stream: RequestsService.instance.submittedRequestsStream(limit: 1),
      builder: (context, snap) {
        final hasNew = (snap.data?.docs.isNotEmpty ?? false);
        return hasNew
            ? AdminRequestsPage(controller: controller)
            : const AdminPage();
      },
    );
  }
}
