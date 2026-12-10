import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/robot.dart';
import '../state/robot_controller.dart';

/// The banner that drops in over every tab when the robot finds a disease. Tapping it opens the
/// scan; "Map" shows where it was found. It stays until the farmer acts on it or closes it.
class DiseaseAlertBanner extends StatefulWidget {
  const DiseaseAlertBanner({super.key, required this.onOpen, required this.onMap});
  final void Function(CropScan scan) onOpen, onMap;

  @override
  State<DiseaseAlertBanner> createState() => _DiseaseAlertBannerState();
}

class _DiseaseAlertBannerState extends State<DiseaseAlertBanner> {
  String? _buzzedFor;

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotController>();
    final scan = robot.alert;
    if (scan != null && scan.id != _buzzedFor) {
      _buzzedFor = scan.id;
      HapticFeedback.heavyImpact();
    }
    final top = MediaQuery.paddingOf(context).top;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 260),
      transitionBuilder: (child, animation) => SlideTransition(
        position: Tween(begin: const Offset(0, -1.2), end: Offset.zero).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
        child: child,
      ),
      child: scan == null
          ? const SizedBox.shrink()
          : Padding(
              key: ValueKey(scan.id),
              padding: EdgeInsets.fromLTRB(12, top + 8, 12, 0),
              child: _Banner(
                scan: scan,
                onOpen: () {
                  robot.dismissAlert();
                  widget.onOpen(scan);
                },
                onMap: scan.point == null
                    ? null
                    : () {
                        robot.dismissAlert();
                        widget.onMap(scan);
                      },
                onClose: robot.dismissAlert,
              ),
            ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.scan, required this.onOpen, required this.onMap, required this.onClose});
  final CropScan scan;
  final VoidCallback onOpen, onClose;
  final VoidCallback? onMap;

  @override
  Widget build(BuildContext context) {
    final parts = [
      if (scan.confidence > 0) '${percent(scan.confidence)} sure',
      if (scan.severity != null) '${scan.severity!.round()}% of the leaf',
      timeAgo(scan.createdAt),
    ];
    return Semantics(
      liveRegion: true,
      label: 'Alert: AgriBot found ${scan.label}',
      child: Material(
        color: AgriColors.forestDeep,
        elevation: 8,
        shadowColor: Colors.black54,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: diseaseColor(scan.label), shape: BoxShape.circle),
                child: const Icon(Icons.coronavirus_outlined, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text('AgriBot found ${scan.label}',
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: AgriText.cardTitle.copyWith(color: AgriColors.textOnDark, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text('${parts.join(' · ')}. Tap to see the photo and what to do.', style: AgriText.small.copyWith(color: AgriColors.textOnDarkMuted)),
                ]),
              ),
              if (onMap != null)
                TextButton(
                  onPressed: onMap,
                  style: TextButton.styleFrom(foregroundColor: AgriColors.mintStrong, minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 10)),
                  child: const Text('Map', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              IconButton(
                onPressed: onClose,
                tooltip: 'Close',
                icon: const Icon(Icons.close, color: AgriColors.textOnDarkMuted),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
