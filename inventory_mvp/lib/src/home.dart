import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'pages/catalog_page.dart';
import 'pages/admin_page.dart';

class Home extends StatelessWidget {
  const Home({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(
        body: Center(child: Text('Not signed in')),
      );
    }

    final userDoc =
        FirebaseFirestore.instance.collection('users').doc(user.uid).snapshots();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: userDoc,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (snap.hasError) {
          return Scaffold(
            appBar: AppBar(title: const Text('Inventory MVP')),
            body: Center(child: Text('Error loading user: ${snap.error}')),
          );
        }

        final role = snap.data?.data()?['role'] as String?;
        final isStaff = role == 'admin' || role == 'staff';

        final tabs = <Tab>[
          const Tab(text: 'Catalog'),
          if (isStaff) const Tab(text: 'Admin'),
        ];

        final views = <Widget>[
          const CatalogPage(),
          if (isStaff) const AdminPage(),
        ];

        return DefaultTabController(
          length: tabs.length,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Inventory MVP'),
              bottom: TabBar(tabs: tabs),
              actions: [
                IconButton(
                  tooltip: 'Sign out',
                  icon: const Icon(Icons.logout),
                  onPressed: () async {
                    await FirebaseAuth.instance.signOut();
                  },
                ),
              ],
            ),
            body: TabBarView(children: views),
          ),
        );
      },
    );
  }
}
