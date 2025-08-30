// lib/src/pages/admin_shell_page.dart
import 'package:flutter/material.dart';

// Importa tus páginas reales
import 'admin_page.dart';
import 'catalog_page.dart'; // <- este exporta CatalogPage

class AdminShellPage extends StatelessWidget {
  const AdminShellPage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Panel'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Catálogo'),
              Tab(text: 'Admin'),
            ],
          ),
        ),
        body: TabBarView(
          children: const [
            // Usa el nombre correcto del widget del catálogo
            CatalogPage(),
            AdminPage(),
          ],
        ),
      ),
    );
  }
}
