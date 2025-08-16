import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'pages/catalog_page.dart';
import 'pages/admin_page.dart';

class Home extends StatelessWidget {
  const Home({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final userDoc = FirebaseFirestore.instance.collection('users').doc(uid).snapshots();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: userDoc,
      builder: (context, snap) {
        final role = snap.data?.data()?['role'] as String?; // 'admin' | 'staff' | null
        final isStaff = role == 'admin' || role == 'staff';

        return DefaultTabController(
          length: isStaff ? 2 : 1,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Inventory MVP'),
              bottom: TabBar(tabs: [
                const Tab(text: 'Catalog'),
                if (isStaff) const Tab(text: 'Admin'),
              ]),
              actions: [
                IconButton(
                  onPressed: () async { await FirebaseAuth.instance.signOut(); },
                  icon: const Icon(Icons.logout),
                  tooltip: 'Sign out',
                )
              ],
            ),
            body: TabBarView(children: [
              const CatalogPage(),
              if (isStaff) const AdminPage() else const SizedBox.shrink(),
            ]),
          ),
        );
      },
    );
  }
}