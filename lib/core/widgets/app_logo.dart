import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// "Link Local" wordmark with the app logo (Figma "Frame 46", assets/branding/).
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 28, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset('assets/branding/linklocal_logo.png', width: size * 1.4, height: size * 1.4),
        const SizedBox(width: 8),
        RichText(
          text: TextSpan(
            style: TextStyle(
              fontSize: size,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
            children: [
              TextSpan(text: 'Link', style: TextStyle(color: c)),
              const TextSpan(text: 'Local', style: TextStyle(color: AppColors.ink)),
            ],
          ),
        ),
      ],
    );
  }
}
