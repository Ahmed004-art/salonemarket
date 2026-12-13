import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/user_avatar.dart';
import '../controllers/auth_notifier.dart';
import '../widgets/account_type_switch.dart';
import '../widgets/auth_button.dart';
import '../widgets/auth_shell.dart';
import '../widgets/auth_text_field.dart';

/// Shown once, after a first Google sign-in: Google gives us the name,
/// email and photo; we still need to know whether this is a customer or a
/// shop, a phone number, and the shop's details.
class CompleteSignupScreen extends StatefulWidget {
  const CompleteSignupScreen({super.key});

  @override
  State<CompleteSignupScreen> createState() => _CompleteSignupScreenState();
}

class _CompleteSignupScreenState extends State<CompleteSignupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _shopName = TextEditingController();
  final _shopWhat = TextEditingController();
  final _shopLocation = TextEditingController();
  late bool _asShop;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthNotifier>();
    _asShop = auth.googleWantsShop;
    _name.text = auth.profile?.fullName ?? '';
    _phone.text = auth.profile?.phone ?? '';
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _shopName, _shopWhat, _shopLocation]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = context.read<AuthNotifier>();
    auth.clearError();
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final phone = _phone.text.trim();
    final ok = await auth.completeSignup(
      asShop: _asShop,
      fullName: _name.text.trim(),
      phone: phone.isEmpty ? null : phone,
      shopName: _asShop ? _shopName.text.trim() : null,
      shopDescription: _asShop ? _shopWhat.text.trim() : null,
      shopLocation: _asShop ? _shopLocation.text.trim() : null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) context.go(AppRouter.homeFor(auth));
  }

  Future<void> _notYou() async {
    final router = GoRouter.of(context);
    await context.read<AuthNotifier>().signOut();
    router.go(Routes.login);
  }

  Icon _icon(IconData i) => Icon(i, size: 20, color: SaloneMarketTheme.muted);

  Widget _gap(Widget child) => Padding(padding: const EdgeInsets.only(bottom: AppSpacing.lg), child: child);

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthNotifier>();
    final email = auth.currentUserEmail;
    final error = auth.errorMessage;

    return PopScope(
      // Nowhere to go back to: the account must be finished (or signed out).
      canPop: false,
      child: AuthShell(
        title: 'Finish setting up',
        subtitle: 'A few details and you are ready. You only do this once.',
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The Google account they signed in with.
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: AppSpacing.lg),
                decoration: BoxDecoration(
                  color: SaloneColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: SaloneColors.border),
                ),
                child: Row(children: [
                  UserAvatar(name: auth.profile?.fullName, imageUrl: auth.profile?.avatarUrl, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Signed in with Google', style: GoogleFonts.dmSans(fontSize: 12, color: SaloneColors.textSecondary)),
                      Text(email ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(fontSize: 14, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                  TextButton(onPressed: _saving ? null : _notYou, child: const Text('Not you?')),
                ]),
              ),

              Text('How will you use SaloneMarket?',
                  style: GoogleFonts.manrope(fontSize: 15, fontWeight: FontWeight.w800)),
              const SizedBox(height: AppSpacing.sm),
              AccountTypeSwitch(
                asShop: _asShop,
                onChanged: _saving ? null : (v) => setState(() => _asShop = v),
              ),
              const SizedBox(height: AppSpacing.lg),

              if (error != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: AppSpacing.lg),
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: SaloneMarketTheme.error.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(AppRadius.medium),
                  ),
                  child: Text(error, style: GoogleFonts.dmSans(fontSize: 13, color: SaloneMarketTheme.error)),
                ),

              if (_asShop) ...[
                _gap(AuthTextField(
                  label: 'Shop name',
                  hintText: 'e.g., Kamara Electronics',
                  controller: _shopName,
                  validator: (v) {
                    final n = (v ?? '').trim();
                    if (n.isEmpty) return 'Enter your shop name';
                    if (n.length < 2) return 'Shop name is too short';
                    if (n.length > 80) return 'Keep the shop name under 80 characters';
                    return null;
                  },
                  prefixIcon: _icon(Icons.storefront_outlined),
                )),
                _gap(AuthTextField(
                  label: 'What do you sell? (optional)',
                  hintText: 'e.g., Phones, chargers and accessories',
                  controller: _shopWhat,
                  validator: (v) => (v ?? '').trim().length > 300 ? 'Keep it under 300 characters' : null,
                  prefixIcon: _icon(Icons.sell_outlined),
                )),
                _gap(AuthTextField(
                  label: 'Shop location (optional)',
                  hintText: 'e.g., Lumley, Freetown',
                  controller: _shopLocation,
                  validator: (v) => (v ?? '').trim().length > 120 ? 'Keep it under 120 characters' : null,
                  prefixIcon: _icon(Icons.location_on_outlined),
                )),
              ],
              _gap(AuthTextField(
                label: _asShop ? 'Your full name' : 'Full name',
                hintText: 'e.g., Alie Kamara',
                controller: _name,
                validator: Validators.validateFullName,
                keyboardType: TextInputType.name,
                prefixIcon: _icon(Icons.person_outline),
              )),
              _gap(AuthTextField(
                label: _asShop ? 'Phone number' : 'Phone number (optional)',
                hintText: 'e.g., 076 123456 or +232 76 123456',
                controller: _phone,
                validator: (v) => Validators.validatePhone(v, required: _asShop),
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                prefixIcon: _icon(Icons.phone_outlined),
              )),
              if (_asShop)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                  child: Text(
                    'SaloneMarket reviews every new shop, usually within 24 hours. You can set up your shop while you wait.',
                    style: GoogleFonts.dmSans(fontSize: 12.5, color: SaloneColors.textSecondary, height: 1.4),
                  ),
                ),
              AuthButton(
                text: _asShop ? 'Create my shop' : 'Start shopping',
                onPressed: _saving ? null : _submit,
                isLoading: _saving,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
