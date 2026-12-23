import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../widgets/common.dart';
import 'admin/admin_tab.dart';
import 'documents_tab.dart';
import 'profile_tab.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    if (!context.read<DocumentsStore>().storage.recovered) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showMessage(
        context,
        'Your documents were restored',
        'The document list on this device was damaged, so ScanDoc restored what it could. '
            'Your most recent change may be missing.',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isStaff = context.select<MembershipStore, bool>((m) => m.isStaff);
    // The Admin tab disappears if the role is taken away while it is open.
    final tab = isStaff || _tab < 2 ? _tab : 0;
    return Scaffold(
      body: IndexedStack(
        index: tab,
        children: [
          const DocumentsTab(),
          const ProfileTab(),
          // Built only while open, so nothing is loaded until it is needed.
          if (isStaff) tab == 2 ? const AdminTab() : const SizedBox(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.description_outlined),
            selectedIcon: Icon(Icons.description),
            label: 'Documents',
          ),
          const NavigationDestination(
            icon: Icon(Icons.account_circle_outlined),
            selectedIcon: Icon(Icons.account_circle),
            label: 'Profile',
          ),
          if (isStaff)
            const NavigationDestination(
              icon: Icon(Icons.admin_panel_settings_outlined),
              selectedIcon: Icon(Icons.admin_panel_settings),
              label: 'Admin',
            ),
        ],
      ),
    );
  }
}
