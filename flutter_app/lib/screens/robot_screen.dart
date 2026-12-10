import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../state/ble_controller.dart';
import '../state/robot_controller.dart';
import '../widgets/common.dart';
import 'home_shell.dart';
import 'drive_screen.dart';
import 'scan_screen.dart';
import 'share_network_sheet.dart';

class RobotScreen extends StatelessWidget {
  const RobotScreen({super.key});

  (String, PillTone) _wifiSummary(PiBleStatus? s) {
    if (s == null) return ('Reading status…', PillTone.muted);
    return switch (s.wifiState) {
      'connected' => ('Wi-Fi: ${s.ssid}${s.ip != null ? ', ${s.ip}' : ''}', PillTone.good),
      'connecting' => ('Joining ${s.target ?? 'network'}…', PillTone.warn),
      'failed' => (s.wifiError ?? 'Wi-Fi connection failed', PillTone.bad),
      'unavailable' => ('Wi-Fi control unavailable on the Pi', PillTone.bad),
      _ => ('Not connected to Wi-Fi', PillTone.warn),
    };
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotController>();
    final ble = context.watch<BleController>();
    final p = robot.presence;
    final (wifiText, wifiTone) = _wifiSummary(ble.status);
    final publish = robot.commands['publish']!;

    final caps = [
      (p?.model ?? false, (p?.model ?? false) ? 'Disease model loaded' : 'Disease model missing'),
      (p?.camera != null, p?.camera != null ? 'Camera (${p!.camera})' : 'No camera'),
      (p?.sensors == 'hardware', p?.sensors == null ? 'Sensors unknown' : 'Sensors: ${p!.sensors}'),
      (p?.ble ?? false, (p?.ble ?? false) ? 'Bluetooth on' : 'Bluetooth off'),
    ];

    return SafeArea(
      bottom: false,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: [
        const Text('Robot', style: AgriText.title),
        const SizedBox(height: 4),
        const Text('The AgriBot rover in your field: its status, Wi-Fi and actions.', style: AgriText.body),
        const SizedBox(height: 18),

        // Live status
        Container(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
          decoration: BoxDecoration(color: AgriColors.forest, borderRadius: BorderRadius.circular(28)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Container(
                width: 14,
                height: 14,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(color: robot.online ? AgriColors.mintStrong : AgriColors.textOnDarkMuted, shape: BoxShape.circle),
              ),
              Text(robot.online ? 'Online' : 'Offline', style: AgriText.display.copyWith(color: AgriColors.textOnDark, fontSize: 38)),
            ]),
            const SizedBox(height: 4),
            Text(
              p?.lastSeenAt != null
                  ? 'Last heard from ${timeAgo(p!.lastSeenAt)}'
                  : robot.dashboard != null
                      ? 'Last reading ${timeAgo(robot.dashboard!.lastUpdated)}'
                      : 'Waiting to hear from the robot',
              style: const TextStyle(color: AgriColors.textOnDarkMuted, fontSize: 15),
            ),
            const SizedBox(height: 18),
            Row(children: [
              for (final (label, value) in [('Network', p?.ssid), ('IP address', p?.ip), ('Version', p?.version)])
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: const TextStyle(color: AgriColors.textOnDarkMuted, fontSize: 13)),
                    const SizedBox(height: 2),
                    Text(value ?? 'Not reported', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AgriColors.textOnDark, fontSize: value == null ? 14 : 16, fontWeight: FontWeight.w600)),
                  ]),
                ),
            ]),
            const SizedBox(height: 18),
            for (var i = 0; i < caps.length; i += 2)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  for (final (ok, label) in caps.sublist(i, i + 2))
                    Expanded(
                      child: Row(children: [
                        Icon(ok ? Icons.check_circle : Icons.cancel_outlined, size: 18, color: ok ? AgriColors.mintStrong : AgriColors.textOnDarkMuted),
                        const SizedBox(width: 8),
                        Flexible(child: Text(label, style: TextStyle(color: ok ? AgriColors.textOnDark : AgriColors.textOnDarkMuted, fontSize: 14, fontWeight: FontWeight.w500))),
                      ]),
                    ),
                ]),
              ),
          ]),
        ),

        const SizedBox(height: 16),
        PrimaryButton(light: true, icon: Icons.sports_esports, label: 'Drive AgriBot', onPressed: () => DriveScreen.open(context)),

        // Bluetooth + share network
        const SizedBox(height: 30),
        const SectionHeader('Connect the robot to Wi-Fi'),
        AgriCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Step(index: 1, done: ble.phase == BlePhase.connected, title: 'Connect over Bluetooth', detail: 'Stand near the robot. Bluetooth works even when it has no Wi-Fi.'),
            const SizedBox(height: 14),
            if (ble.phase == BlePhase.connected && ble.device != null)
              Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                decoration: BoxDecoration(color: AgriColors.background, borderRadius: BorderRadius.circular(18)),
                child: Row(children: [
                  const Icon(Icons.bluetooth_connected, color: AgriColors.forest),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(ble.device!.name, style: AgriText.cardTitle),
                      const SizedBox(height: 4),
                      StatusPill(wifiText, tone: wifiTone),
                    ]),
                  ),
                  TextButton(onPressed: ble.disconnect, child: const Text('Disconnect', style: TextStyle(fontWeight: FontWeight.w700, color: AgriColors.primary))),
                ]),
              )
            else ...[
              PrimaryButton(
                light: true,
                icon: Icons.bluetooth_searching,
                label: ble.phase == BlePhase.scanning ? 'Searching…' : 'Find AgriBot',
                loading: ble.phase == BlePhase.scanning,
                onPressed: ble.phase == BlePhase.connecting ? null : ble.scan,
              ),
              for (final r in ble.robots)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Material(
                    color: AgriColors.background,
                    borderRadius: BorderRadius.circular(18),
                    child: ListTile(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      leading: const Icon(Icons.sensors, color: AgriColors.forest),
                      title: Text(r.name, style: AgriText.cardTitle),
                      subtitle: Text('Signal ${r.rssi} dBm', style: AgriText.small),
                      trailing: ble.phase == BlePhase.connecting && ble.device?.id == r.id
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Connect', style: TextStyle(fontWeight: FontWeight.w700, color: AgriColors.primary)),
                      onTap: ble.phase == BlePhase.connecting ? null : () => ble.connect(r),
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 26),
            _Step(index: 2, done: ble.status?.wifiState == 'connected', title: 'Share a network', detail: 'Send your Wi-Fi or phone hotspot to the robot so it can reach the server.'),
            const SizedBox(height: 14),
            PrimaryButton(
              icon: Icons.wifi_tethering,
              label: 'Share network',
              onPressed: ble.phase == BlePhase.connected ? () => showShareNetworkSheet(context) : null,
            ),
            if (ble.error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(ble.error, style: const TextStyle(color: AgriColors.error, fontSize: 14, height: 1.4))),
          ]),
        ),

        // Actions
        const SizedBox(height: 30),
        const SectionHeader('Robot actions'),
        AgriCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            _ActionRow(
              icon: Icons.refresh,
              title: 'Refresh readings',
              detail: switch (publish.phase) {
                CommandPhase.failed => publish.message ?? 'The robot did not respond',
                CommandPhase.done => 'Updated just now',
                CommandPhase.pending => 'Asking the robot…',
                _ => robot.online ? 'Ask the robot to read its sensors now' : 'Available when the robot is online',
              },
              loading: publish.phase == CommandPhase.pending,
              onTap: robot.online && publish.phase != CommandPhase.pending ? () => robot.runCommand('publish') : null,
            ),
            _ActionRow(icon: Icons.satellite_alt_outlined, title: 'Field map', detail: 'The robot, its route and its finds from above', onTap: () => HomeShell.switchTab(context, HomeShell.mapTab)),
            _ActionRow(
              icon: Icons.photo_camera_outlined,
              title: 'Robot camera scans',
              detail: 'Leaf photos taken by the robot',
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: ScanScreen()))),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.index, required this.done, required this.title, required this.detail});
  final int index;
  final bool done;
  final String title, detail;
  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: done ? AgriColors.leafInk : AgriColors.primarySoft, shape: BoxShape.circle),
          child: done
              ? const Icon(Icons.check, size: 16, color: AgriColors.textOnDark)
              : Text('$index', style: const TextStyle(color: AgriColors.forest, fontWeight: FontWeight.w700, fontSize: 15)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AgriText.cardTitle),
            const SizedBox(height: 2),
            Text(detail, style: AgriText.body),
          ]),
        ),
      ]);
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.icon, required this.title, required this.detail, this.onTap, this.loading = false});
  final IconData icon;
  final String title, detail;
  final VoidCallback? onTap;
  final bool loading;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Opacity(
          opacity: onTap == null && !loading ? 0.55 : 1,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
            child: Row(children: [
              SizedBox(
                width: 24,
                height: 24,
                child: loading ? const CircularProgressIndicator(strokeWidth: 2.2) : Icon(icon, color: AgriColors.forest),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: AgriText.cardTitle),
                  Text(detail, style: AgriText.body),
                ]),
              ),
              const Icon(Icons.chevron_right, color: AgriColors.textMuted),
            ]),
          ),
        ),
      );
}
