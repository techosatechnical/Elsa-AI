import 'package:flutter/material.dart';

/// Circular white icon button matching Old-Elsa's `.example-2 .icon-content a`
/// with hover highlight and optional pulsing ping indicator.
class DockButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final bool isActive;
  final Color activePingColor;
  final bool showPingDot;
  final String? badgeText;

  const DockButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.onDoubleTap,
    this.isActive = false,
    this.activePingColor = const Color(0xFF15803D), // Tailwind bg-green-700
    this.showPingDot = false,
    this.badgeText,
  });

  @override
  State<DockButton> createState() => _DockButtonState();
}

class _DockButtonState extends State<DockButton>
    with SingleTickerProviderStateMixin {
  bool _isHovered = false;
  late final AnimationController _pingController;

  @override
  void initState() {
    super.initState();
    _pingController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _pingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 300),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          onDoubleTap: widget.onDoubleTap,
          child: SizedBox(
            width: 86,
            height: 86,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                // Full-circle pulsing ping when active (like Old-Elsa #listening)
                if (widget.isActive && !widget.showPingDot)
                  AnimatedBuilder(
                    animation: _pingController,
                    builder: (context, _) {
                      final v = _pingController.value;
                      return Transform.scale(
                        scale: 1.0 + v * 0.32,
                        child: Container(
                          width: 82,
                          height: 82,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: widget.activePingColor
                                .withValues(alpha: (1.0 - v) * 0.55),
                          ),
                        ),
                      );
                    },
                  ),

                // Main circular white button
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 82,
                  height: 82,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _isHovered
                        ? const Color(0xFF111827)
                        : Colors.white,
                    border: Border.all(
                      color: widget.isActive
                          ? widget.activePingColor
                          : Colors.white.withValues(alpha: 0.9),
                      width: widget.isActive ? 3.0 : 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: widget.isActive
                            ? widget.activePingColor.withValues(alpha: 0.45)
                            : Colors.black.withValues(alpha: _isHovered ? 0.35 : 0.2),
                        blurRadius: _isHovered ? 24 : 12,
                        spreadRadius: widget.isActive ? 2 : 0,
                      ),
                    ],
                  ),
                  child: Center(
                    child: Icon(
                      widget.icon,
                      size: 42,
                      color: _isHovered ? Colors.white : Colors.black,
                    ),
                  ),
                ),

                // Corner pulsing ping dot (like Old-Elsa #surveillance-ping)
                if (widget.isActive && widget.showPingDot)
                  Positioned(
                    top: 6,
                    left: 8,
                    child: AnimatedBuilder(
                      animation: _pingController,
                      builder: (context, _) {
                        final v = _pingController.value;
                        return Stack(
                          alignment: Alignment.center,
                          children: [
                            Transform.scale(
                              scale: 1.0 + v * 1.1,
                              child: Container(
                                width: 14,
                                height: 14,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: widget.activePingColor
                                      .withValues(alpha: (1.0 - v) * 0.7),
                                ),
                              ),
                            ),
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: widget.activePingColor,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),

                // Optional small badge (e.g. EN/ML)
                if (widget.badgeText != null)
                  Positioned(
                    bottom: 2,
                    right: 2,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF111827),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white, width: 1),
                      ),
                      child: Text(
                        widget.badgeText!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
