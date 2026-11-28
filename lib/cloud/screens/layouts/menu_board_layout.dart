import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/zone_content_provider.dart';
import '../../services/zone_content_service.dart';
import '../../widgets/zone_media_viewer.dart';

const int _flexLeft = 3;
const int _flexRight = 7;

class MenuBoardLayout extends ConsumerStatefulWidget {
  final Widget baseMediaSurface;
  final String? webviewUrl;

  const MenuBoardLayout({
    super.key,
    required this.baseMediaSurface,
    this.webviewUrl,
  });

  @override
  ConsumerState<MenuBoardLayout> createState() => _MenuBoardLayoutState();
}

class _MenuBoardLayoutState extends ConsumerState<MenuBoardLayout> {
  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isPortrait = constraints.maxHeight > constraints.maxWidth;
        if (isPortrait) {
          return Column(
            children: [
              // TOP ZONE (~30%): Independent API Media
              Expanded(
                flex: _flexLeft,
                child: Container(
                  color: Colors.black,
                  child: ZoneMediaViewer(provider: leftZoneProvider),
                ),
              ),
              // Divider
              Container(
                height: 2,
                color: Colors.white.withOpacity(0.1),
              ),
              // BOTTOM ZONE (~70%): Existing base media surface
              Expanded(
                flex: _flexRight,
                child: widget.baseMediaSurface,
              ),
            ],
          );
        }

        return Row(
          children: [
            // LEFT ZONE (~30%): Independent API Media
            Expanded(
              flex: _flexLeft,
              child: Container(
                color: Colors.black,
                child: ZoneMediaViewer(provider: leftZoneProvider),
              ),
            ),
            // Divider
            Container(
              width: 2,
              color: Colors.white.withOpacity(0.1),
            ),
            // RIGHT ZONE (~70%): Existing base media surface
            Expanded(
              flex: _flexRight,
              child: widget.baseMediaSurface,
            ),
          ],
        );
      },
    );
  }
}
