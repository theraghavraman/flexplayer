import 'package:flutter/material.dart';

import 'app_theme.dart';

/// The one prominent action on a screen: a pill with the brand gradient.
class GradientButton extends StatelessWidget {
  const GradientButton({super.key, required this.label, required this.onPressed, this.icon, this.expand = false});

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  /// Fill the available width (panels) instead of hugging the label.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 22, color: enabled ? FlexTheme.canvas : FlexTheme.secondary),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
              color: enabled ? FlexTheme.canvas : FlexTheme.secondary,
            ),
          ),
        ),
      ],
    );
    return Semantics(
      button: true,
      enabled: enabled,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: enabled ? FlexTheme.accentGradient : null,
          color: enabled ? null : FlexTheme.highest,
          borderRadius: BorderRadius.circular(100),
          boxShadow: enabled
              ? const [BoxShadow(color: Color(0x40FF7A3D), blurRadius: 18, offset: Offset(0, 6))]
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: EdgeInsets.fromLTRB(icon == null ? 22 : 16, 10, 22, 10),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An icon on a softly tinted rounded square, used to lead rows and tiles.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {super.key, this.color = FlexTheme.accent, this.size = 40});

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(size * 0.32),
          border: Border.all(color: color.withValues(alpha: 0.18)),
        ),
        child: Icon(icon, color: color, size: size * 0.52),
      );
}

/// A small uppercase label above a group of settings or options.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.padding = const EdgeInsets.fromLTRB(20, 24, 20, 10)});

  final String text;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Text(
          text.toUpperCase(),
          style: const TextStyle(
            color: FlexTheme.secondary,
            fontWeight: FontWeight.w700,
            fontSize: 12,
            letterSpacing: 1.1,
          ),
        ),
      );
}

/// Rows grouped on one rounded card, with hairlines between them.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.children, this.margin = const EdgeInsets.symmetric(horizontal: 16)});

  final List<Widget> children;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const Divider(height: 1, thickness: 1, indent: 68, color: FlexTheme.outline));
      rows.add(children[i]);
    }
    return Padding(
      padding: margin,
      child: Material(
        color: FlexTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FlexTheme.radiusL - 2),
          side: const BorderSide(color: FlexTheme.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, children: rows),
      ),
    );
  }
}

/// A friendly full-page state: an icon in a soft glow, a title, a line of
/// explanation and the actions that get the person going again.
class StatePanel extends StatelessWidget {
  const StatePanel({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.actions = const [],
    this.iconColor = FlexTheme.accent,
  });

  final IconData icon;
  final String title;
  final String body;
  final List<Widget> actions;
  final Color iconColor;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 104,
                  height: 104,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: [
                      iconColor.withValues(alpha: 0.28),
                      iconColor.withValues(alpha: 0.0),
                    ]),
                  ),
                  child: Center(
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: FlexTheme.elevated,
                        shape: BoxShape.circle,
                        border: Border.all(color: iconColor.withValues(alpha: 0.35)),
                      ),
                      child: Icon(icon, size: 32, color: iconColor),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: FlexTheme.text,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14.5, height: 1.45, color: FlexTheme.muted),
                ),
                if (actions.isNotEmpty) const SizedBox(height: 24),
                for (final a in actions)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: SizedBox(width: double.infinity, child: a),
                  ),
              ],
            ),
          ),
        ),
      );
}

/// A soft pulsing block that stands in for content while it loads.
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({super.key, this.width, this.height, this.radius = 12});

  final double? width;
  final double? height;
  final double radius;

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: Color.lerp(FlexTheme.surface, FlexTheme.elevated, _pulse.value),
            borderRadius: BorderRadius.circular(widget.radius),
          ),
        ),
      );
}
