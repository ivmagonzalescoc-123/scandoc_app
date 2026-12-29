import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/documents_store.dart';
import '../state/membership_store.dart';
import '../state/news_store.dart';
import '../widgets/common.dart';
import '../widgets/document_selection.dart';
import '../widgets/glass.dart';
import '../widgets/nav_bar.dart';
import '../widgets/news.dart';
import 'admin/admin_tab.dart';
import 'documents_tab.dart';
import 'profile_tab.dart';
import 'settings_tab.dart';
import 'terms_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  final _selection = DocumentSelection();
  late final NewsStore _news = context.read<NewsStore>();
  bool _announcing = false;

  /// The Scan button in the tab bar starts what the Documents tab does.
  final _documents = GlobalKey<DocumentsTabState>();
  bool _scanning = false;

  void _scan() {
    // The new document opens above the list it is in.
    setState(() => _tab = 0);
    _documents.currentState?.scan();
  }

  /// Shows a new version or a new memo, unless someone is already busy
  /// elsewhere in the app. Then it waits for the next time.
  Future<void> _announce() async {
    if (_announcing || !mounted || context.read<MembershipStore>().mustAcceptTerms) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _announcing = true;
    try {
      final release = _news.takeUpdate();
      if (release != null) await showUpdate(context, release, _news.installed);
      if (!mounted) return;
      final memo = _news.takeMemo();
      if (memo != null) await showMemo(context, memo);
    } finally {
      _announcing = false;
    }
  }

  @override
  void dispose() {
    _news.removeListener(_announce);
    _selection.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _news.addListener(_announce);
    // The last known news, before the server answers.
    WidgetsBinding.instance.addPostFrameCallback((_) => _announce());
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
    if (context.select<MembershipStore, bool>((m) => m.mustAcceptTerms)) return const AgreeScreen();
    final isStaff = context.select<MembershipStore, bool>((m) => m.isStaff);
    // The Admin tab disappears if the role is taken away while it is open.
    final tab = isStaff || _tab < 3 ? _tab : 0;
    return AppScaffold(
      extendBody: true,
      body: IndexedStack(
        index: tab,
        children: [
          DocumentsTab(
            key: _documents,
            selection: _selection,
            onBusy: (busy) {
              if (mounted) setState(() => _scanning = busy);
            },
          ),
          const ProfileTab(),
          const SettingsTab(),
          // Built only while open, so nothing is loaded until it is needed.
          if (isStaff) tab == 3 ? const AdminTab() : const SizedBox(),
        ],
      ),
      bottomNavigationBar: SelectionTools(
        selection: _selection,
        child: NavBar(
          index: tab,
          onSelected: (i) => setState(() => _tab = i),
          action: (icon: Icons.document_scanner, label: 'Scan', onTap: _scanning ? null : _scan),
          items: [
            (icon: Icons.description_outlined, selectedIcon: Icons.description, label: 'Documents'),
            (icon: Icons.account_circle_outlined, selectedIcon: Icons.account_circle, label: 'Profile'),
            (icon: Icons.settings_outlined, selectedIcon: Icons.settings, label: 'Settings'),
            if (isStaff)
              (icon: Icons.admin_panel_settings_outlined, selectedIcon: Icons.admin_panel_settings, label: 'Admin'),
          ],
        ),
      ),
    );
  }
}
