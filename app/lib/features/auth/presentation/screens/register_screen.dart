import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/salone_motion.dart';
import '../controllers/auth_notifier.dart';
import '../widgets/auth_button.dart';
import '../widgets/auth_shell.dart';
import '../widgets/auth_text_field.dart';

/// Create an account as a customer ("I want to buy") or as a shop
/// ("I want to sell"). The choice is made here, once: shops get their own
/// account and land in the shop dashboard while SaloneMarket reviews them.
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key, this.initialAsShop = false});

  final bool initialAsShop;

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _fullNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _shopNameController = TextEditingController();
  final _shopWhatController = TextEditingController();
  final _shopLocationController = TextEditingController();

  late bool _asShop = widget.initialAsShop;
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _agreedToTerms = true;

  @override
  void dispose() {
    for (final c in [
      _fullNameController,
      _emailController,
      _phoneController,
      _passwordController,
      _confirmPasswordController,
      _shopNameController,
      _shopWhatController,
      _shopLocationController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _validateShopName(String? v) {
    final name = (v ?? '').trim();
    if (name.isEmpty) return 'Enter your shop name';
    if (name.length < 2) return 'Shop name is too short';
    if (name.length > 80) return 'Keep the shop name under 80 characters';
    return null;
  }

  Future<void> _handleRegister() async {
    final authNotifier = context.read<AuthNotifier>();
    authNotifier.clearError();

    if (!_formKey.currentState!.validate()) return;

    if (!_agreedToTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Please accept the Terms of Service to create an account.'),
          backgroundColor: SaloneMarketTheme.error,
        ),
      );
      return;
    }

    final phone = _phoneController.text.trim();
    final success = await authNotifier.signUp(
      email: _emailController.text,
      password: _passwordController.text,
      fullName: _fullNameController.text.trim(),
      phone: phone.isNotEmpty ? phone : null,
      asShop: _asShop,
      shopName: _asShop ? _shopNameController.text.trim() : null,
      shopDescription: _asShop ? _shopWhatController.text.trim() : null,
      shopLocation: _asShop ? _shopLocationController.text.trim() : null,
    );

    if (success && mounted) {
      if (authNotifier.isAuthenticated) {
        // Shops land in the shop dashboard, customers in the marketplace.
        context.go(AppRouter.homeFor(authNotifier));
      } else {
        // Verification email sent
        context.push(
          Routes.emailVerification,
          extra: _emailController.text.trim(),
        );
      }
    }
  }

  Widget _field(int delay, Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
        child: SaloneFadeIn(delayMs: delay, child: child),
      );

  Icon _icon(IconData i) => Icon(i, size: 20, color: SaloneMarketTheme.muted);

  @override
  Widget build(BuildContext context) {
    final authNotifier = context.watch<AuthNotifier>();
    final isLoading = authNotifier.isLoading;
    final errorMessage = authNotifier.errorMessage;

    return AuthShell(
      title: _asShop ? 'Open your shop' : 'Create your account',
      subtitle: _asShop
          ? 'Sell to customers across Sierra Leone. Payments are held safely until you deliver.'
          : 'Shop from approved local sellers. Your money is protected until delivery.',
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Buyer or seller: decided once, here.
            _AccountTypeSwitch(
              asShop: _asShop,
              onChanged: isLoading
                  ? null
                  : (v) {
                      authNotifier.clearError();
                      setState(() => _asShop = v);
                    },
            ),
            const SizedBox(height: AppSpacing.lg),

            // Error Banner
            AnimatedSwitcher(
              duration: SaloneMotion.fast,
              child: errorMessage != null
                  ? Padding(
                      key: ValueKey(errorMessage),
                      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color:
                              SaloneMarketTheme.error.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(AppRadius.medium),
                          border: Border.all(
                              color: SaloneMarketTheme.error
                                  .withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.error_outline,
                                size: 18, color: SaloneMarketTheme.error),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                errorMessage,
                                style: GoogleFonts.dmSans(
                                    fontSize: 13,
                                    color: SaloneMarketTheme.error,
                                    height: 1.4),
                              ),
                            ),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              icon: const Icon(Icons.close,
                                  size: 16, color: SaloneMarketTheme.error),
                              onPressed: authNotifier.clearError,
                            ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),

            if (_asShop) ...[
              _SectionLabel('Your shop'),
              _field(
                20,
                AuthTextField(
                  label: 'Shop name',
                  hintText: 'e.g., Kamara Electronics',
                  controller: _shopNameController,
                  validator: _validateShopName,
                  keyboardType: TextInputType.name,
                  prefixIcon: _icon(Icons.storefront_outlined),
                ),
              ),
              _field(
                30,
                AuthTextField(
                  label: 'What do you sell? (optional)',
                  hintText: 'e.g., Phones, chargers and accessories',
                  controller: _shopWhatController,
                  validator: (v) => (v ?? '').trim().length > 300
                      ? 'Keep it under 300 characters'
                      : null,
                  prefixIcon: _icon(Icons.sell_outlined),
                ),
              ),
              _field(
                40,
                AuthTextField(
                  label: 'Shop location (optional)',
                  hintText: 'e.g., Lumley, Freetown',
                  controller: _shopLocationController,
                  validator: (v) => (v ?? '').trim().length > 120
                      ? 'Keep it under 120 characters'
                      : null,
                  prefixIcon: _icon(Icons.location_on_outlined),
                ),
              ),
              _SectionLabel('About you'),
            ],

            _field(
              50,
              AuthTextField(
                label: _asShop ? 'Your full name' : 'Full Name',
                hintText: 'e.g., Alie Kamara',
                controller: _fullNameController,
                validator: Validators.validateFullName,
                keyboardType: TextInputType.name,
                prefixIcon: _icon(Icons.person_outline),
              ),
            ),
            _field(
              80,
              AuthTextField(
                label: 'Email address',
                hintText: 'e.g., alie.kamara@example.com',
                controller: _emailController,
                validator: Validators.validateEmail,
                keyboardType: TextInputType.emailAddress,
                prefixIcon: _icon(Icons.mail_outline),
              ),
            ),
            _field(
              120,
              AuthTextField(
                // Shops must be reachable by customers and SaloneMarket.
                label: _asShop ? 'Phone number' : 'Phone number (optional)',
                hintText: 'e.g., 076 123456 or +232 76 123456',
                controller: _phoneController,
                validator: (v) =>
                    Validators.validatePhone(v, required: _asShop),
                keyboardType: TextInputType.phone,
                prefixIcon: _icon(Icons.phone_outlined),
              ),
            ),
            _field(
              160,
              AuthTextField(
                label: 'Password',
                hintText: 'Minimum 8 characters (letters & numbers)',
                controller: _passwordController,
                validator: Validators.validatePassword,
                obscureText: _obscurePassword,
                prefixIcon: _icon(Icons.lock_outline),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                    color: SaloneMarketTheme.muted,
                  ),
                  tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
            ),
            SaloneFadeIn(
              delayMs: 200,
              child: AuthTextField(
                label: 'Confirm Password',
                hintText: 'Re-enter your password',
                controller: _confirmPasswordController,
                validator: (v) => Validators.validateConfirmPassword(
                    v, _passwordController.text),
                obscureText: _obscureConfirmPassword,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _handleRegister(),
                prefixIcon: _icon(Icons.lock_reset_outlined),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureConfirmPassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                    color: SaloneMarketTheme.muted,
                  ),
                  tooltip: _obscureConfirmPassword
                      ? 'Show password'
                      : 'Hide password',
                  onPressed: () => setState(
                      () => _obscureConfirmPassword = !_obscureConfirmPassword),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            if (_asShop)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: SaloneColors.primaryTint,
                  borderRadius: BorderRadius.circular(AppRadius.medium),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.verified_user_outlined,
                        size: 18, color: SaloneColors.primary),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'SaloneMarket reviews every new shop, usually within 24 hours. '
                        'You can add your logo and delivery fees while you wait; products go live once you are approved.',
                        style: GoogleFonts.dmSans(
                            fontSize: 12.5,
                            color: SaloneColors.textPrimary,
                            height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),

            // Terms and Conditions checkbox
            SaloneFadeIn(
              delayMs: 220,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: Checkbox(
                      value: _agreedToTerms,
                      activeColor: SaloneMarketTheme.accent,
                      checkColor: SaloneMarketTheme.onAccent,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4)),
                      onChanged: (val) =>
                          setState(() => _agreedToTerms = val ?? false),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'By creating an account, you agree to SaloneMarket Terms of Service and Privacy Policy.',
                      style: GoogleFonts.dmSans(
                          fontSize: 12,
                          color: SaloneMarketTheme.muted,
                          height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xl),

            // Submit Button
            SaloneFadeIn(
              delayMs: 240,
              child: AuthButton(
                text: _asShop ? 'Create Shop Account' : 'Create Account',
                onPressed: isLoading ? null : _handleRegister,
                isLoading: isLoading,
              ),
            ),
            const SizedBox(height: AppSpacing.xl),

            // Switch to Sign In
            Center(
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Already have an account?',
                    style: GoogleFonts.dmSans(
                        fontSize: 14, color: SaloneMarketTheme.muted),
                  ),
                  TextButton(
                    onPressed: () => context.push(Routes.login),
                    style: TextButton.styleFrom(
                      foregroundColor: SaloneMarketTheme.primary,
                      padding:
                          const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                    ),
                    child: Text(
                      'Sign in',
                      style: GoogleFonts.dmSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: SaloneMarketTheme.primary,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Two side-by-side choices: buy (customer) or sell (shop).
class _AccountTypeSwitch extends StatelessWidget {
  const _AccountTypeSwitch({required this.asShop, required this.onChanged});

  final bool asShop;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(
        {required bool shop,
        required IconData icon,
        required String title,
        required String sub}) {
      final selected = asShop == shop;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap:
                onChanged == null || selected ? null : () => onChanged!(shop),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              decoration: BoxDecoration(
                color: selected ? SaloneColors.primary : SaloneColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color:
                        selected ? SaloneColors.primary : SaloneColors.border,
                    width: 1.4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon,
                      color: selected ? Colors.white : SaloneColors.primary,
                      size: 26),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: GoogleFonts.manrope(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: selected ? Colors.white : SaloneColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      color: selected
                          ? Colors.white.withValues(alpha: 0.85)
                          : SaloneColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        option(
            shop: false,
            icon: Icons.shopping_bag_outlined,
            title: 'I want to buy',
            sub: 'Customer account'),
        const SizedBox(width: 10),
        option(
            shop: true,
            icon: Icons.storefront_outlined,
            title: 'I want to sell',
            sub: 'Shop account'),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Text(
          text.toUpperCase(),
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
            color: SaloneColors.textSecondary,
          ),
        ),
      );
}
