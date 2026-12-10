import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/robot.dart';
import '../services/live_location.dart';
import '../state/auth_controller.dart';
import '../state/robot_controller.dart';
import '../widgets/disease_alert.dart';
import 'ask_screen.dart';
import 'field_screen.dart';
import 'lens_screen.dart';
import 'map_screen.dart';
import 'robot_screen.dart';
import 'scan_screen.dart';

/// Main app: five labelled tabs. The labels matter more than icons for a first-time farmer.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static const fieldTab = 0, mapTab = 1, lensTab = 2, askTab = 3, robotTab = 4;

  static void switchTab(BuildContext context, int index) => context.findAncestorStateOfType<_HomeShellState>()?._select(index);

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  void _select(int index) => setState(() => _index = index);

  void _openScan(CropScan scan) => openScanDetails(context, scan);

  void _showOnMap(CropScan scan) {
    context.read<RobotController>().focusOnMap(scan);
    _select(HomeShell.mapTab);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
        IndexedStack(index: _index, children: [
          const FieldScreen(),
          MapScreen(active: _index == HomeShell.mapTab),
          LensScreen(active: _index == HomeShell.lensTab),
          const AskScreen(),
          const RobotScreen(),
        ]),
        Positioned(top: 0, left: 0, right: 0, child: DiseaseAlertBanner(onOpen: _openScan, onMap: _showOnMap)),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.grass_outlined), selectedIcon: Icon(Icons.grass), label: 'Field'),
          NavigationDestination(icon: Icon(Icons.satellite_alt_outlined), selectedIcon: Icon(Icons.satellite_alt), label: 'Map'),
          NavigationDestination(icon: Icon(Icons.center_focus_strong_outlined), selectedIcon: Icon(Icons.center_focus_strong), label: 'Lens'),
          NavigationDestination(icon: Icon(Icons.forum_outlined), selectedIcon: Icon(Icons.forum), label: 'Ask'),
          NavigationDestination(icon: Icon(Icons.smart_toy_outlined), selectedIcon: Icon(Icons.smart_toy), label: 'Robot'),
        ],
      ),
    );
  }
}

/// The farmer's initials; opens account details and log out.
class AccountButton extends StatelessWidget {
  const AccountButton({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final parts = (auth.user?.name ?? 'Farmer').trim().split(RegExp(r'\s+'));
    final initials = (parts.first.isNotEmpty ? parts.first[0] : 'F') + (parts.length > 1 && parts[1].isNotEmpty ? parts[1][0] : '');
    return Semantics(
      label: 'Account',
      button: true,
      child: GestureDetector(
        onTap: () => showModalBottomSheet<void>(
          context: context,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
          builder: (context) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(auth.user?.name ?? 'Farmer', style: AgriText.section),
                const SizedBox(height: 4),
                Text(auth.user?.email ?? '', style: AgriText.body),
                Text('Server: ${auth.serverUrl}', style: AgriText.small),
                const SizedBox(height: 8),
                Consumer<LiveLocation>(
                  builder: (context, live, _) => SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: live.demo,
                    onChanged: live.setDemo,
                    activeThumbColor: AgriColors.forest,
                    title: const Text('Demo location', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    subtitle: const Text('Show yourself at the edge of your field on the map, instead of where the phone is.', style: AgriText.small),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.logout, color: AgriColors.error),
                  title: const Text('Log out', style: TextStyle(color: AgriColors.error, fontWeight: FontWeight.w700, fontSize: 16)),
                  onTap: () {
                    Navigator.pop(context);
                    auth.logout();
                  },
                ),
              ]),
            ),
          ),
        ),
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: AgriColors.mint, shape: BoxShape.circle),
          child: Text(initials.toUpperCase(), style: const TextStyle(color: AgriColors.forest, fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}
