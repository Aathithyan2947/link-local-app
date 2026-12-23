import 'dart:math' show min;

/// The email check for sign-up, Email login and Forgot password, with the message shown under
/// the field. Email login and password reset are email only (BUG-106): the backend rejects a
/// mobile number there with the same message (`accountEmail` in auth.schema.ts).
abstract final class EmailRules {
  static const invalid = 'Enter a valid email address';

  // Never stricter than the server's check (zod's email allows an apostrophe, as in o'brien@),
  // or an account email set in My Email couldn't log in.
  static final _valid = RegExp(r"^[\w.'+-]+@[\w-]+\.[\w.-]+$");

  static bool isValid(String v) => _valid.hasMatch(v.trim());

  /// The email providers a typo is checked against, most used first.
  static const _common = [
    'gmail.com',
    'yahoo.com',
    'yahoo.co.in',
    'yahoo.in',
    'outlook.com',
    'hotmail.com',
    'icloud.com',
    'rediffmail.com',
  ];

  /// Real providers whose names are close to a common one: never "corrected".
  static const _alsoReal = {
    'mail.com', 'email.com', 'ymail.com', 'gmx.com', 'gmx.net', 'aol.com', 'msn.com', 'live.com', //
    'live.in', 'hotmail.in', 'hotmail.co.in', 'hotmail.co.uk', 'outlook.in', 'outlook.co.in', 'yahoo.co.uk',
    'googlemail.com', 'fastmail.com', 'zohomail.com', 'zohomail.in', 'me.com', 'mac.com', 'proton.me',
  };

  /// [v] with its provider's spelling fixed, when it looks like a slip in a common one
  /// ("sneha@gma.com" → "sneha@gmail.com"). Only ever a suggestion: the address may be right.
  static String? suggestion(String v) {
    final email = v.trim();
    final at = email.indexOf('@');
    if (at < 1 || at != email.lastIndexOf('@')) return null;
    final domain = email.substring(at + 1).toLowerCase();
    if (_common.contains(domain) || _alsoReal.contains(domain)) return null;
    // Gmail has one ending, so gmail.in and gmail.co.in are slips too.
    if (domain.split('.').first == 'gmail') return '${email.substring(0, at)}@gmail.com';
    String? best;
    var fewest = 3; // at most two slips
    for (final known in _common) {
      final slips = _slips(domain, known);
      if (slips < fewest) {
        best = known;
        fewest = slips;
      }
    }
    return best == null ? null : '${email.substring(0, at)}@$best';
  }

  /// How many letters must be added, dropped, changed or swapped with the next to get from [a]
  /// to [b].
  static int _slips(String a, String b) {
    final d = [for (var i = 0; i <= a.length; i++) List.filled(b.length + 1, 0)..[0] = i];
    for (var j = 1; j <= b.length; j++) {
      d[0][j] = j;
    }
    for (var i = 1; i <= a.length; i++) {
      for (var j = 1; j <= b.length; j++) {
        final same = a[i - 1] == b[j - 1];
        var n = min(d[i - 1][j - 1] + (same ? 0 : 1), min(d[i - 1][j], d[i][j - 1]) + 1);
        if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) n = min(n, d[i - 2][j - 2] + 1);
        d[i][j] = n;
      }
    }
    return d[a.length][b.length];
  }
}
