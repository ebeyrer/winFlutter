import 'package:flutter/material.dart';

/// A full-screen wash behind a transparent scaffold.
class DuskDriftBackground extends StatefulWidget {
  const DuskDriftBackground({super.key, required this.child});

  final Widget child;

  @override
  State<DuskDriftBackground> createState() => _DuskDriftBackgroundState();
}

class _DuskDriftBackgroundState extends State<DuskDriftBackground>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 26),
  );
  late final _evening = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInOut,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      // Setting the value also stops any active repeat.
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _evening.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final sky = dark
        ? const Color.fromRGBO(60, 90, 200, .18)
        : const Color.fromRGBO(150, 190, 240, .28);
    final horizon = dark
        ? const Color.fromRGBO(60, 50, 130, .28)
        : const Color.fromRGBO(255, 170, 140, .22);

    Widget layer(
      Animation<double> opacity,
      List<Color> colors,
      List<double> stops,
    ) {
      return FadeTransition(
        opacity: opacity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
              stops: stops,
            ),
          ),
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: ColoredBox(
            color: theme.scaffoldBackgroundColor,
            child: Stack(
              fit: StackFit.expand,
              children: [
                layer(
                  ReverseAnimation(_evening),
                  [sky, sky.withAlpha(0)],
                  const [0, .55],
                ),
                layer(
                  _evening,
                  [
                    horizon.withAlpha(0),
                    horizon,
                    dark
                        ? const Color.fromRGBO(120, 70, 130, .30)
                        : const Color.fromRGBO(150, 130, 220, .26),
                  ],
                  [0, dark ? .60 : .55, 1],
                ),
              ],
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}
