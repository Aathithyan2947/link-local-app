import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_scope.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/network/network_failure.dart';

/// Where the member's share of payments goes: their Razorpay linked account. Only the last
/// digits of the PAN and bank account ever come back.
class PayoutAccount {
  const PayoutAccount({
    required this.status,
    required this.legalName,
    required this.businessType,
    required this.panLast4,
    required this.bankAccountLast4,
    required this.ifsc,
    required this.beneficiaryName,
    this.requirements = const [],
  });

  factory PayoutAccount.fromJson(Map<String, dynamic> j) => PayoutAccount(
        status: j['status'] as String,
        legalName: j['legalName'] as String,
        businessType: j['businessType'] as String,
        panLast4: j['panLast4'] as String,
        bankAccountLast4: j['bankAccountLast4'] as String,
        ifsc: j['ifsc'] as String,
        beneficiaryName: j['beneficiaryName'] as String,
        requirements: [
          for (final r in (j['requirements'] as List?) ?? const [])
            if (r is Map) ((r['description'] as String?)?.isNotEmpty ?? false) ? r['description'] as String : '${r['field']}',
        ],
      );

  /// requested | under_review | needs_clarification | activated | suspended
  final String status;
  final String legalName;
  final String businessType;
  final String panLast4;
  final String bankAccountLast4;
  final String ifsc;
  final String beneficiaryName;

  /// What Razorpay asks to be corrected (needs_clarification).
  final List<String> requirements;

  bool get isActive => status == 'activated';
  bool get needsCorrection => status == 'needs_clarification';

  String get statusLabel => switch (status) {
        'activated' => 'Active',
        'needs_clarification' => 'Needs correction',
        'suspended' => 'Suspended',
        _ => 'Under review',
      };
}

/// One payment someone made to the member, and what happens to their share.
class PayoutItem {
  const PayoutItem({
    required this.id,
    required this.label,
    required this.purpose,
    required this.grossPaise,
    required this.feePaise,
    required this.amountPaise,
    required this.reversedPaise,
    required this.status,
    required this.onHold,
    required this.releaseAt,
    this.paidAt,
  });

  factory PayoutItem.fromJson(Map<String, dynamic> j) => PayoutItem(
        id: (j['id'] as num).toInt(),
        label: j['label'] as String,
        purpose: j['purpose'] as String,
        grossPaise: (j['grossPaise'] as num).toInt(),
        feePaise: (j['feePaise'] as num).toInt(),
        amountPaise: (j['amountPaise'] as num).toInt(),
        reversedPaise: (j['reversedPaise'] as num?)?.toInt() ?? 0,
        status: j['status'] as String,
        onHold: j['onHold'] as bool? ?? false,
        releaseAt: DateTime.parse(j['releaseAt'] as String).toLocal(),
        paidAt: j['paidAt'] == null ? null : DateTime.parse(j['paidAt'] as String).toLocal(),
      );

  final int id;
  final String label;
  final String purpose;
  final int grossPaise;
  final int feePaise;
  final int amountPaise;
  final int reversedPaise;

  /// awaiting_account | sending | created | processed | failed | cancelled | reversed | partially_reversed
  final String status;
  final bool onHold;
  final DateTime releaseAt;
  final DateTime? paidAt;
}

class PayoutOverview {
  const PayoutOverview({
    required this.enabled,
    required this.commissionPercent,
    required this.account,
    required this.awaitingAccountPaise,
    required this.onHoldPaise,
    required this.releasedPaise,
    required this.payouts,
  });

  factory PayoutOverview.fromJson(Map<String, dynamic> j) {
    final totals = (j['totals'] as Map?)?.cast<String, dynamic>() ?? const {};
    int paise(String k) => (totals[k] as num?)?.toInt() ?? 0;
    return PayoutOverview(
      enabled: j['enabled'] as bool? ?? false,
      commissionPercent: (j['commissionPercent'] as num?)?.toDouble() ?? 0,
      account: j['account'] is Map ? PayoutAccount.fromJson((j['account'] as Map).cast<String, dynamic>()) : null,
      awaitingAccountPaise: paise('awaitingAccountPaise'),
      onHoldPaise: paise('onHoldPaise'),
      releasedPaise: paise('releasedPaise'),
      payouts: [for (final p in (j['payouts'] as List?) ?? const []) PayoutItem.fromJson((p as Map).cast<String, dynamic>())],
    );
  }

  /// Payouts are switched on on the server (Razorpay Route enabled).
  final bool enabled;
  final double commissionPercent;
  final PayoutAccount? account;
  final int awaitingAccountPaise;
  final int onHoldPaise;
  final int releasedPaise;
  final List<PayoutItem> payouts;
}

class PayoutsRepository {
  PayoutsRepository(this._dio);
  final Dio _dio;

  Future<PayoutOverview> overview() async {
    final res = await _dio.get('/payouts/me');
    return PayoutOverview.fromJson(res.data['data'] as Map<String, dynamic>);
  }

  /// Adds the bank account payouts go to (Razorpay verifies the PAN and the account).
  Future<PayoutOverview> setupAccount({
    required String legalName,
    required String businessType,
    required String pan,
    required String accountNumber,
    required String ifsc,
    String? beneficiaryName,
  }) async {
    final res = await _dio.post('/payouts/account', data: {
      'legalName': legalName,
      'businessType': businessType,
      'pan': pan,
      'accountNumber': accountNumber,
      'ifsc': ifsc,
      'beneficiaryName': ?beneficiaryName,
      'acceptTerms': true,
    });
    return PayoutOverview.fromJson(res.data['data'] as Map<String, dynamic>);
  }

  Future<PayoutOverview> changeBank({required String accountNumber, required String ifsc, String? beneficiaryName}) async {
    final res = await _dio.put('/payouts/account/bank', data: {
      'accountNumber': accountNumber,
      'ifsc': ifsc,
      'beneficiaryName': ?beneficiaryName,
    }, options: NoReply.checkFirst.options);
    return PayoutOverview.fromJson(res.data['data'] as Map<String, dynamic>);
  }
}

final payoutsRepositoryProvider = Provider<PayoutsRepository>((ref) => PayoutsRepository(ref.watch(dioProvider)));

final payoutOverviewProvider = FutureProvider<PayoutOverview>((ref) {
  ref.bindToAccount();
  return ref.watch(payoutsRepositoryProvider).overview();
});
