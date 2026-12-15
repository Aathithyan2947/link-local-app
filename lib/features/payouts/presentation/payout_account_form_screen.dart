import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/error_banner.dart';
import '../data/payouts_repository.dart';

final _pan = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$');
final _ifsc = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$');
final _accountNumber = RegExp(r'^\d{9,18}$');

/// The same checks the server makes, so mistakes show under the field before sending.
String? panError(String? v, {required bool personal}) {
  final pan = (v ?? '').trim().toUpperCase();
  if (!_pan.hasMatch(pan)) return 'Enter a valid PAN, like ABCPE1234F';
  if (personal && pan[3] != 'P') return "A personal PAN has P as its 4th letter. Choose 'Business' for a business PAN.";
  return null;
}

String? ifscError(String? v) =>
    _ifsc.hasMatch((v ?? '').trim().toUpperCase()) ? null : 'Enter a valid IFSC code, like HDFC0001234';

String? accountNumberError(String? v) => _accountNumber.hasMatch((v ?? '').trim()) ? null : 'Enter 9 to 18 digits';

class _UpperCase extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}

/// Adds the bank account payouts go to, or changes it ([changeBankOnly]). Razorpay checks the
/// PAN and the bank account; the server keeps only their last digits. Pops `true` when saved.
class PayoutAccountFormScreen extends ConsumerStatefulWidget {
  const PayoutAccountFormScreen({super.key, this.changeBankOnly = false, this.currentHolder});
  final bool changeBankOnly;
  final String? currentHolder;

  @override
  ConsumerState<PayoutAccountFormScreen> createState() => _PayoutAccountFormScreenState();
}

class _PayoutAccountFormScreenState extends ConsumerState<PayoutAccountFormScreen> {
  final _form = GlobalKey<FormState>();
  final _legalName = TextEditingController();
  final _pan = TextEditingController();
  final _account = TextEditingController();
  final _accountAgain = TextEditingController();
  final _ifsc = TextEditingController();
  late final _holder = TextEditingController(text: widget.currentHolder ?? '');
  bool _personal = true;
  bool _agreed = false;
  bool _saving = false;
  String? _error;
  Map<String, String> _fieldErrors = const {};

  @override
  void dispose() {
    for (final c in [_legalName, _pan, _account, _accountAgain, _ifsc, _holder]) {
      c.dispose();
    }
    super.dispose();
  }

  /// A field's own check, else what the server said about it.
  String? Function(String?) _check(String field, String? Function(String?) local) =>
      (v) => local(v) ?? _fieldErrors[field];

  Future<void> _save() async {
    setState(() {
      _error = null;
      _fieldErrors = const {};
    });
    if (!_form.currentState!.validate()) return;
    if (!widget.changeBankOnly && !_agreed) {
      setState(() => _error = 'Tick the box to agree before continuing.');
      return;
    }
    setState(() => _saving = true);
    final repo = ref.read(payoutsRepositoryProvider);
    final holder = _holder.text.trim();
    try {
      if (widget.changeBankOnly) {
        await repo.changeBank(
          accountNumber: _account.text.trim(),
          ifsc: _ifsc.text.trim().toUpperCase(),
          beneficiaryName: holder.isEmpty ? null : holder,
        );
      } else {
        await repo.setupAccount(
          legalName: _legalName.text.trim(),
          businessType: _personal ? 'individual' : 'proprietorship',
          pan: _pan.text.trim().toUpperCase(),
          accountNumber: _account.text.trim(),
          ifsc: _ifsc.text.trim().toUpperCase(),
          beneficiaryName: holder.isEmpty ? null : holder,
        );
      }
      ref.invalidate(payoutOverviewProvider);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      final err = ApiException.from(e);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _fieldErrors = err.fieldErrors;
        _error = err.fieldErrors.isEmpty ? err.message : null;
      });
      if (err.fieldErrors.isNotEmpty) _form.currentState!.validate();
    }
  }

  @override
  Widget build(BuildContext context) {
    final setup = !widget.changeBankOnly;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(setup ? 'Add bank account' : 'Change bank account')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ElevatedButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : Text(setup ? 'Add bank account' : 'Save'),
          ),
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              setup
                  ? 'When people pay you for orders, bookings, paid events or groups, your share goes '
                      'straight to this account. Razorpay, our payment partner, checks your PAN and bank '
                      'account first, usually within a few minutes.'
                  : 'New payouts go to this account once Razorpay has checked it.',
              style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 20),
            if (setup) ...[
              const Text('Account type', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Personal')),
                  ButtonSegment(value: false, label: Text('Business')),
                ],
                selected: {_personal},
                onSelectionChanged: (s) => setState(() => _personal = s.first),
                showSelectedIcon: false,
              ),
              const SizedBox(height: 16),
              AppTextField(
                key: const Key('payout-legal-name'),
                controller: _legalName,
                label: _personal ? 'Full name as on your PAN' : 'Business name as on its PAN',
                textInputAction: TextInputAction.next,
                validator: _check('legalName', (v) => (v ?? '').trim().length < 4 ? 'Enter the name as on the PAN' : null),
              ),
              const SizedBox(height: 16),
              AppTextField(
                key: const Key('payout-pan'),
                controller: _pan,
                label: 'PAN',
                hint: 'ABCPE1234F',
                inputFormatters: [_UpperCase(), LengthLimitingTextInputFormatter(10)],
                textInputAction: TextInputAction.next,
                validator: _check('pan', (v) => panError(v, personal: _personal)),
              ),
              const SizedBox(height: 16),
            ],
            AppTextField(
              key: const Key('payout-account'),
              controller: _account,
              label: 'Bank account number',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(18)],
              textInputAction: TextInputAction.next,
              validator: _check('accountNumber', accountNumberError),
            ),
            const SizedBox(height: 16),
            AppTextField(
              key: const Key('payout-account-again'),
              controller: _accountAgain,
              label: 'Re-enter account number',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(18)],
              textInputAction: TextInputAction.next,
              validator: (v) => (v ?? '').trim() == _account.text.trim() ? null : "The account numbers don't match",
            ),
            const SizedBox(height: 16),
            AppTextField(
              key: const Key('payout-ifsc'),
              controller: _ifsc,
              label: 'IFSC code',
              hint: 'HDFC0001234',
              inputFormatters: [_UpperCase(), LengthLimitingTextInputFormatter(11)],
              textInputAction: TextInputAction.next,
              validator: _check('ifsc', ifscError),
            ),
            const SizedBox(height: 16),
            AppTextField(
              key: const Key('payout-holder'),
              controller: _holder,
              label: 'Account holder name (optional)',
              hint: setup ? 'Same as the name above' : null,
              validator: _check('beneficiaryName', (v) {
                final t = (v ?? '').trim();
                return t.isNotEmpty && t.length < 3 ? 'Enter the name on the bank account' : null;
              }),
            ),
            if (setup) ...[
              const SizedBox(height: 16),
              CheckboxListTile(
                key: const Key('payout-agree'),
                value: _agreed,
                onChanged: (v) => setState(() => _agreed = v ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text(
                  'I agree that LinkLocal shares these details with Razorpay to verify them and pay me, '
                  "and to Razorpay's terms for receiving payouts.",
                  style: TextStyle(fontSize: 13),
                ),
              ),
            ],
            if (_error != null) ...[const SizedBox(height: 12), ErrorBanner(message: _error!)],
          ],
        ),
      ),
    );
  }
}
