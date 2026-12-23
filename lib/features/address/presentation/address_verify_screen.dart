import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/auth_header.dart';
import '../../../core/widgets/error_banner.dart';
import '../../../core/widgets/primary_button.dart';
import '../data/address_repository.dart';
import 'widgets/proof_picker.dart';

class AddressVerifyScreen extends ConsumerStatefulWidget {
  const AddressVerifyScreen({super.key});

  @override
  ConsumerState<AddressVerifyScreen> createState() => _AddressVerifyScreenState();
}

class _AddressVerifyScreenState extends ConsumerState<AddressVerifyScreen> {
  String _docType = 'utility_bill';
  String? _fileName;
  Uint8List? _fileBytes;
  bool _loading = false;
  String? _error;
  final _descCtrl = TextEditingController();

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  /// Lets the user pick the source: camera capture or a file from the device
  /// (with a crop/rotate step for images, shared with the rest of the app).
  Future<void> _choose(String docType) async {
    try {
      final doc = await pickProofDocument(context);
      if (doc == null) return;
      _setFile(docType, doc.name, doc.bytes);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e, fallback: 'We couldn\'t open that file. Please try another one.'));
    }
  }

  void _setFile(String docType, String name, Uint8List bytes) {
    setState(() {
      _docType = docType;
      _fileName = name;
      _fileBytes = bytes;
      _error = null;
    });
  }

  // Next: the referral step (its own screen since the 2026-12-18 sign-up changes).
  void _continueAfterAddress() => context.go(Routes.referral);

  Future<void> _submit() async {
    if (_fileBytes == null) {
      setState(() => _error = 'Choose a proof to upload, or skip for now');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(addressRepositoryProvider).uploadProof(
            bytes: _fileBytes!,
            filename: _fileName!,
            docType: _docType,
            description: _docType == 'other' ? _descCtrl.text : null,
          );
      _continueAfterAddress();
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          const AuthHeader(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AuthHeading(
                    title: 'Verify your Address',
                    highlight: 'your Address',
                    subtitle: 'This keeps our community authentic and safe',
                  ),
                  const SizedBox(height: 28),
                  // Text sizes and weights follow the Figma (Sign Up 6, BUG-076).
                  const Center(
                    child: Text('Upload your address proof',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.ink)),
                  ),
                  const SizedBox(height: 20),
                  _ProofCard(
                    icon: Icons.badge_outlined,
                    title: 'Upload Utility bills',
                    subtitle: 'Electricity Bill, Water Bill, Landline Bill, Internet Bill, etc.',
                    selected: _fileBytes != null && _docType == 'utility_bill',
                    onTap: () => _choose('utility_bill'),
                  ),
                  const SizedBox(height: 16),
                  _ProofCard(
                    icon: Icons.badge_outlined,
                    title: 'Upload any other address proof',
                    subtitle: 'Any other legitimate proof to help us verify your address.',
                    selected: _fileBytes != null && _docType == 'other',
                    onTap: () => _choose('other'),
                  ),
                  if (_fileName != null) ...[
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.primarySurface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle, color: AppColors.primary, size: 20),
                          const SizedBox(width: 10),
                          Expanded(child: Text(_fileName!, overflow: TextOverflow.ellipsis)),
                        ],
                      ),
                    ),
                  ],
                  // For "Other" proofs, let the member name the document so the admin knows
                  // what they're reviewing.
                  if (_docType == 'other' && _fileName != null) ...[
                    const SizedBox(height: 16),
                    TextField(
                      controller: _descCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'What is this document?',
                        hintText: 'e.g. Gas connection bill, Society NOC',
                      ),
                    ),
                  ],

                  if (_error != null) ...[const SizedBox(height: 16), ErrorBanner(message: _error!)],
                  const SizedBox(height: 28),
                  PrimaryButton(label: 'Submit now', loading: _loading, onPressed: _submit),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: _loading ? null : _continueAfterAddress,
                      child: const Text('Skip for now',
                          style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const ProofPrivacyNote(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProofCard extends StatelessWidget {
  const _ProofCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              height: 56,
              width: 56,
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: AppColors.textSecondary, size: 28),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
