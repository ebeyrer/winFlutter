import 'package:flutter/material.dart';

import '../../../data/social/social_models.dart';

/// Returns one or two initials for [p]: "Sam Lee" -> "SL", "@jo" -> "J".
String initialsFor(Profile p) {
  final name = (p.displayName ?? '').trim();
  final source = name.isNotEmpty ? name : p.username;
  final parts =
      source.split(RegExp(r'[\s_.-]+')).where((w) => w.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final first = parts.first.characters.first.toUpperCase();
  if (parts.length == 1 || name.isEmpty) return first;
  return first + parts[1].characters.first.toUpperCase();
}

/// A round avatar with the initials of a profile.
///
/// The color comes from the user id, so one friend always has one color.
class CrewAvatar extends StatelessWidget {
  const CrewAvatar({super.key, required this.profile, this.radius = 18});

  final Profile profile;
  final double radius;

  static const List<Color> _palette = [
    Color(0xFF5B7CFA),
    Color(0xFF2EAD8F),
    Color(0xFFE0893A),
    Color(0xFFB45BD6),
    Color(0xFFDB4F6A),
    Color(0xFF3A9BD9),
    Color(0xFF7A8F3A),
  ];

  @override
  Widget build(BuildContext context) {
    // A stable hash of the code units, so one friend keeps one color.
    var h = 0;
    for (final c in profile.userId.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    final color = _palette[h % _palette.length];
    return Semantics(
      label: profile.label,
      child: CircleAvatar(
        radius: radius,
        backgroundColor: color,
        child: Text(
          initialsFor(profile),
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: radius * 0.8,
          ),
        ),
      ),
    );
  }
}

/// Up to [max] overlapping avatars, then a "+n" bubble.
class CrewAvatarStack extends StatelessWidget {
  const CrewAvatarStack({
    super.key,
    required this.profiles,
    this.max = 5,
    this.radius = 16,
  });

  final List<Profile> profiles;
  final int max;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shown = profiles.take(max).toList();
    final extra = profiles.length - shown.length;
    final step = radius * 1.4;
    final count = shown.length + (extra > 0 ? 1 : 0);
    if (count == 0) return const SizedBox.shrink();
    final ring = scheme.surface;

    Widget ringed(Widget child) => Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(color: ring, shape: BoxShape.circle),
          child: child,
        );

    return SizedBox(
      width: step * (count - 1) + (radius + 2) * 2,
      height: (radius + 2) * 2,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: step * i,
              child: ringed(CrewAvatar(profile: shown[i], radius: radius)),
            ),
          if (extra > 0)
            Positioned(
              left: step * shown.length,
              child: ringed(
                CircleAvatar(
                  radius: radius,
                  backgroundColor: scheme.surfaceContainerHighest,
                  child: Text(
                    '+$extra',
                    style: TextStyle(
                      fontSize: radius * 0.75,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
