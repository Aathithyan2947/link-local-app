import 'package:flutter/material.dart';

import '../network/api_exception.dart';
import '../network/network_failure.dart';
import '../theme/app_colors.dart';

/// A screen, or part of one, that couldn't load: what went wrong in plain words, and
/// "Try again". Something that is gone or not theirs to see (404, 403) has no "Try again":
/// asking once more wouldn't change it.
class LoadError extends StatelessWidget {
  /// [what] names it in the message, e.g. "this event", "your orders".
  const LoadError({super.key, required Object this.error, required String this.what, this.onRetry, this.showBack = false})
      : message = null;

  /// When the screen already has the words.
  const LoadError.message(String this.message, {super.key, this.onRetry})
      : error = null,
        what = null,
        showBack = false;

  final Object? error;
  final String? what;
  final String? message;
  final VoidCallback? onRetry;

  /// For a page whose own header, with its way back, didn't load either.
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    final status = error == null ? null : ApiException.from(error).statusCode;
    final hopeless = status == 404 || status == 403;
    final (:text, :code) =
        splitFailureCode(message ?? errorText(error!, fallback: "We couldn't load $what. Please try again."));
    final view = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(hopeless ? Icons.search_off_rounded : Icons.cloud_off_rounded, size: 48, color: AppColors.textMuted),
            const SizedBox(height: 14),
            Text(text,
                textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary, fontSize: 14.5)),
            if (code != null) ...[
              const SizedBox(height: 4),
              Text('Code $code', style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
            ],
            if (onRetry != null && !hopeless) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: onRetry,
                style: OutlinedButton.styleFrom(minimumSize: const Size(140, 44)),
                child: const Text('Try again'),
              ),
            ],
          ],
        ),
      ),
    );
    if (!showBack) return view;
    return SafeArea(
      child: Stack(
        children: [
          view,
          Align(
            alignment: Alignment.topLeft,
            child: IconButton(
              tooltip: 'Back',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.chevron_left, size: 28, color: AppColors.ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// What shows in place of a part of a screen that crashed, instead of Flutter's grey box. The
/// details still go to the log.
class CrashedPart extends StatelessWidget {
  const CrashedPart({super.key});

  @override
  Widget build(BuildContext context) => const Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: AppColors.background,
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Something went wrong here. Please go back and try again.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary, fontSize: 14, decoration: TextDecoration.none),
              ),
            ),
          ),
        ),
      );
}
