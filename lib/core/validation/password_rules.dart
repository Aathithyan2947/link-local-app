/// The password policy, with the message the backend sends (`passwordField` in
/// passwordRules.ts): sign-up, password reset and Change Password all use it.
abstract final class PasswordRules {
  static const hint = 'Use 8+ characters with uppercase and lowercase letters, a number, and a symbol';

  /// What's wrong with [p], or null when it's acceptable. Everything missing is named in one
  /// message ("Password needs 8+ characters, an uppercase letter and a symbol"), so it's never
  /// fixed one rule at a time.
  static String? error(String p) {
    if (p.length > 72) return 'Password can be at most 72 characters';
    final missing = [
      if (p.length < 8) '8+ characters',
      if (!RegExp(r'[A-Z]').hasMatch(p)) 'an uppercase letter',
      if (!RegExp(r'[a-z]').hasMatch(p)) 'a lowercase letter',
      if (!RegExp(r'[0-9]').hasMatch(p)) 'a number',
      if (!RegExp(r'[^A-Za-z0-9]').hasMatch(p)) 'a symbol',
    ];
    if (missing.isEmpty) return null;
    final list = missing.length == 1
        ? missing.single
        : '${missing.sublist(0, missing.length - 1).join(', ')} and ${missing.last}';
    return 'Password needs $list';
  }
}
