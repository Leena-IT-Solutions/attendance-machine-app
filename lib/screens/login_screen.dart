import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';

enum _AuthFlowStep { mobile, password, otp, profile, resetPassword }

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _mobileFormKey = GlobalKey<FormState>();
  final _passwordFormKey = GlobalKey<FormState>();
  final _otpFormKey = GlobalKey<FormState>();
  final _profileFormKey = GlobalKey<FormState>();
  final _resetPwFormKey = GlobalKey<FormState>();

  final _phoneController = TextEditingController();
  final _loginPasswordController = TextEditingController();
  final _otpController = TextEditingController();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _resetPasswordController = TextEditingController();

  _AuthFlowStep _step = _AuthFlowStep.mobile;
  bool _isResetPasswordMode = false;
  String _normalizedPhone = '';
  String _firstName = '';
  String _verificationToken = '';
  String? _devOtpHint;

  bool _isLoading = false;
  bool _obscureLoginPw = true;
  bool _obscureNewPw = true;
  bool _obscureResetPw = true;

  int _resendSeconds = 0;
  Timer? _resendTimer;

  @override
  void dispose() {
    _resendTimer?.cancel();
    _phoneController.dispose();
    _loginPasswordController.dispose();
    _otpController.dispose();
    _nameController.dispose();
    _emailController.dispose();
    _newPasswordController.dispose();
    _resetPasswordController.dispose();
    super.dispose();
  }

  String _formatIndianPhone(String tenDigits) {
    if (tenDigits.length != 10) return '+91 $tenDigits';
    return '+91 ${tenDigits.substring(0, 5)} ${tenDigits.substring(5)}';
  }

  String _cleanError(Object e) {
    return e.toString().replaceFirst('Exception: ', '');
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.red[700],
        ),
      );
  }

  void _startResendTimer(int seconds) {
    _resendTimer?.cancel();
    setState(() => _resendSeconds = seconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        timer.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds--);
      }
    });
  }

  void _resetToMobileStep() {
    if (_isLoading) return;
    _resendTimer?.cancel();
    setState(() {
      _step = _AuthFlowStep.mobile;
      _isResetPasswordMode = false;
      _loginPasswordController.clear();
      _otpController.clear();
      _resetPasswordController.clear();
      _verificationToken = '';
      _devOtpHint = null;
    });
  }

  Future<void> _handleCheckMobile() async {
    if (!_mobileFormKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    setState(() => _isLoading = true);
    try {
      final result = await ApiService.checkMobile(_phoneController.text.trim());
      if (!mounted) return;

      final exists = result['exists'] == true;
      final phone = result['phone']?.toString() ?? _phoneController.text.trim();

      setState(() {
        _normalizedPhone = phone;
        _isResetPasswordMode = false;
        if (exists) {
          _firstName = result['first_name']?.toString() ?? '';
          _step = _AuthFlowStep.password;
        } else {
          _devOtpHint = result['dev_otp']?.toString();
          _step = _AuthFlowStep.otp;
        }
      });

      if (!exists) {
        final resendIn = (result['resend_in'] as num?)?.toInt() ?? 30;
        _startResendTimer(resendIn);
      }
    } catch (e) {
      _showError(_cleanError(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handlePasswordLogin() async {
    if (!_passwordFormKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    setState(() => _isLoading = true);
    try {
      await context.read<AuthProvider>().login(
        _normalizedPhone,
        _loginPasswordController.text,
      );
    } catch (e) {
      _showError(_cleanError(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleStartForgotPassword() async {
    if (_isLoading || _normalizedPhone.isEmpty) return;
    FocusScope.of(context).unfocus();

    setState(() => _isLoading = true);
    try {
      final result = await ApiService.sendForgotPasswordOtp(
        _normalizedPhone,
        resend: false,
      );
      if (!mounted) return;

      setState(() {
        _isResetPasswordMode = true;
        _otpController.clear();
        _devOtpHint = result['dev_otp']?.toString();
        _step = _AuthFlowStep.otp;
      });
      _startResendTimer((result['resend_in'] as num?)?.toInt() ?? 30);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Password reset OTP sent to your WhatsApp!'),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.green[700],
        ),
      );
    } catch (e) {
      _showError(_cleanError(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleResendOtp() async {
    if (_isLoading || _resendSeconds > 0) return;

    setState(() => _isLoading = true);
    try {
      final result = _isResetPasswordMode
          ? await ApiService.sendForgotPasswordOtp(
              _normalizedPhone,
              resend: true,
            )
          : await ApiService.sendWhatsappOtp(_normalizedPhone);
      if (!mounted) return;
      setState(() {
        if (result['dev_otp'] != null) {
          _devOtpHint = result['dev_otp'].toString();
        }
      });
      _startResendTimer((result['resend_in'] as num?)?.toInt() ?? 30);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('New OTP sent to your WhatsApp!'),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.green[700],
        ),
      );
    } catch (e) {
      _showError(_cleanError(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleVerifyOtp() async {
    if (!_otpFormKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    setState(() => _isLoading = true);
    try {
      final result = await ApiService.verifyWhatsappOtp(
        phone: _normalizedPhone,
        otp: _otpController.text.trim(),
      );
      if (!mounted) return;
      _resendTimer?.cancel();
      setState(() {
        _verificationToken = result['verification_token']?.toString() ?? '';
        _step = _isResetPasswordMode
            ? _AuthFlowStep.resetPassword
            : _AuthFlowStep.profile;
      });
    } catch (e) {
      _showError(_cleanError(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleCompleteProfile() async {
    if (!_profileFormKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    setState(() => _isLoading = true);
    try {
      await context.read<AuthProvider>().completeMobileRegistration(
        phone: _normalizedPhone,
        verificationToken: _verificationToken,
        name: _nameController.text.trim(),
        email: _emailController.text.trim(),
        password: _newPasswordController.text,
      );
    } catch (e) {
      _showError(_cleanError(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleResetPasswordSubmit() async {
    if (!_resetPwFormKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    setState(() => _isLoading = true);
    try {
      await context.read<AuthProvider>().resetPasswordWithOtp(
        phone: _normalizedPhone,
        verificationToken: _verificationToken,
        password: _resetPasswordController.text,
      );
    } catch (e) {
      _showError(_cleanError(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final horizontalPad = screenWidth > 600 ? 32.0 : 20.0;

    return PopScope(
      canPop: _step == _AuthFlowStep.mobile,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step != _AuthFlowStep.mobile) {
          _resetToMobileStep();
        }
      },
      child: Scaffold(
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF1E1B4B),
                Color(0xFF3730A3),
                Color(0xFF4F46E5),
              ],
            ),
          ),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: horizontalPad,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Brand Header
                      Container(
                        width: 76,
                        height: 76,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(22),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.18),
                              blurRadius: 24,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Image.asset(
                          'assets/images/logo.png',
                          fit: BoxFit.contain,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Attendance Machine',
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Smart Biometric Workforce Attendance',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: Colors.white.withValues(alpha: 0.75),
                        ),
                      ),
                      const SizedBox(height: 28),

                      // Main Auth Card
                      Container(
                        padding: const EdgeInsets.all(26),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(28),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.2),
                              blurRadius: 30,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          child: _buildCurrentStepContent(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCurrentStepContent() {
    switch (_step) {
      case _AuthFlowStep.mobile:
        return _buildMobileStep();
      case _AuthFlowStep.password:
        return _buildPasswordStep();
      case _AuthFlowStep.otp:
        return _buildOtpStep();
      case _AuthFlowStep.profile:
        return _buildProfileStep();
      case _AuthFlowStep.resetPassword:
        return _buildResetPasswordStep();
    }
  }

  // --- STEP 1: ENTER 10-DIGIT MOBILE NUMBER ---

  Widget _buildMobileStep() {
    return Form(
      key: _mobileFormKey,
      child: Column(
        key: const ValueKey('step_mobile'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Sign In or Register',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Enter your 10-digit WhatsApp mobile number to continue',
            style: TextStyle(fontSize: 13.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 24),
          TextFormField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.done,
            maxLength: 10,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(10),
            ],
            onFieldSubmitted: (_) => _handleCheckMobile(),
            style: const TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
            decoration: _inputDecoration(
              label: 'Mobile Number',
              hint: '98765 43210',
              prefixWidget: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                margin: const EdgeInsets.only(right: 10),
                decoration: const BoxDecoration(
                  border: Border(
                    right: BorderSide(color: Color(0xFFE2E8F0), width: 1.5),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('🇮🇳', style: TextStyle(fontSize: 18)),
                    SizedBox(width: 6),
                    Text(
                      '+91',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
              ),
            ).copyWith(counterText: ''),
            validator: (val) {
              final v = (val ?? '').trim();
              if (!RegExp(r'^[6-9]\d{9}$').hasMatch(v)) {
                return 'Enter a valid 10-digit Indian mobile number';
              }
              return null;
            },
          ),
          const SizedBox(height: 24),
          _buildPrimaryButton(
            label: 'CONTINUE',
            onPressed: _handleCheckMobile,
          ),
        ],
      ),
    );
  }

  // --- STEP 2A: MOBILE EXISTS -> ENTER PASSWORD & LOGIN ---

  Widget _buildPasswordStep() {
    final greeting = _firstName.isNotEmpty
        ? 'Welcome back, $_firstName!'
        : 'Welcome back!';

    return Form(
      key: _passwordFormKey,
      child: Column(
        key: const ValueKey('step_password'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            greeting,
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Enter your password to sign in to your account',
            style: TextStyle(fontSize: 13.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 18),
          _buildPhoneSummaryChip(verified: false),
          const SizedBox(height: 18),
          TextFormField(
            controller: _loginPasswordController,
            obscureText: _obscureLoginPw,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _handlePasswordLogin(),
            decoration: _inputDecoration(
              label: 'Password',
              prefixIcon: Icons.lock_outline_rounded,
              suffixWidget: IconButton(
                icon: Icon(
                  _obscureLoginPw
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                  color: const Color(0xFF64748B),
                ),
                onPressed: () =>
                    setState(() => _obscureLoginPw = !_obscureLoginPw),
              ),
            ),
            validator: (val) =>
                (val == null || val.isEmpty) ? 'Enter your password' : null,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _isLoading ? null : _handleStartForgotPassword,
              child: const Text(
                'Forgot Password? Reset via WhatsApp',
                style: TextStyle(
                  color: Color(0xFF4F46E5),
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _buildPrimaryButton(
            label: 'SIGN IN',
            onPressed: _handlePasswordLogin,
          ),
        ],
      ),
    );
  }

  // --- STEP 2B: VERIFY WHATSAPP OTP (NEW REGISTRATION OR PASSWORD RESET) ---

  Widget _buildOtpStep() {
    return Form(
      key: _otpFormKey,
      child: Column(
        key: ValueKey('step_otp_$_isResetPasswordMode'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildProgressDots(activeStep: 2),
          const SizedBox(height: 14),
          Text(
            _isResetPasswordMode
                ? 'Reset Password via WhatsApp'
                : 'Verify WhatsApp OTP',
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _isResetPasswordMode
                ? 'Verify the 6-digit code sent to your WhatsApp to set a new password'
                : 'New mobile number — verify once to create your account',
            style: const TextStyle(fontSize: 13.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          _buildPhoneSummaryChip(verified: false),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFA7F3D0)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.chat_bubble_rounded,
                  color: Color(0xFF16A34A),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isResetPasswordMode
                            ? 'We sent a 6-digit password reset code to your WhatsApp.'
                            : 'We sent a 6-digit verification code to your WhatsApp.',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF065F46),
                          height: 1.35,
                        ),
                      ),
                      if (_devOtpHint != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Dev OTP: $_devOtpHint',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF047857),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          TextFormField(
            controller: _otpController,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            autofocus: true,
            maxLength: 6,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            onFieldSubmitted: (_) => _handleVerifyOtp(),
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: 10,
              color: Color(0xFF0F172A),
            ),
            decoration: _inputDecoration(
              label: '6-Digit WhatsApp OTP',
              hint: '••••••',
            ).copyWith(counterText: ''),
            validator: (val) {
              if ((val ?? '').trim().length != 6) {
                return 'Enter the 6-digit OTP from WhatsApp';
              }
              return null;
            },
          ),
          const SizedBox(height: 20),
          _buildPrimaryButton(
            label: 'VERIFY WHATSAPP OTP',
            backgroundColor: const Color(0xFF16A34A),
            onPressed: _handleVerifyOtp,
          ),
          const SizedBox(height: 14),
          Center(
            child: _resendSeconds > 0
                ? Text(
                    'Resend code in ${_resendSeconds}s',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w600,
                    ),
                  )
                : TextButton.icon(
                    onPressed: _isLoading ? null : _handleResendOtp,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text(
                      'Resend OTP on WhatsApp',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  // --- STEP 3A: COMPLETE PROFILE (NAME, EMAIL, PASSWORD) & LOGIN ---

  Widget _buildProfileStep() {
    return Form(
      key: _profileFormKey,
      child: Column(
        key: const ValueKey('step_profile'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildProgressDots(activeStep: 3),
          const SizedBox(height: 14),
          const Text(
            'Complete Your Account',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Enter your name, email, and password to finish signing in',
            style: TextStyle(fontSize: 13.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          _buildPhoneSummaryChip(verified: true),
          const SizedBox(height: 16),
          TextFormField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            decoration: _inputDecoration(
              label: 'Full Name / Organization',
              prefixIcon: Icons.person_outline_rounded,
            ),
            validator: (val) =>
                (val == null || val.trim().isEmpty) ? 'Enter your name' : null,
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: _inputDecoration(
              label: 'Email Address',
              prefixIcon: Icons.email_outlined,
            ),
            validator: (val) {
              final v = (val ?? '').trim();
              if (v.isEmpty || !v.contains('@') || !v.contains('.')) {
                return 'Enter a valid email address';
              }
              return null;
            },
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _newPasswordController,
            obscureText: _obscureNewPw,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _handleCompleteProfile(),
            decoration: _inputDecoration(
              label: 'Create Password',
              hint: 'Minimum 8 characters',
              prefixIcon: Icons.lock_outline_rounded,
              suffixWidget: IconButton(
                icon: Icon(
                  _obscureNewPw
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                  color: const Color(0xFF64748B),
                ),
                onPressed: () =>
                    setState(() => _obscureNewPw = !_obscureNewPw),
              ),
            ),
            validator: (val) => (val == null || val.length < 8)
                ? 'Password must be at least 8 characters'
                : null,
          ),
          const SizedBox(height: 24),
          _buildPrimaryButton(
            label: 'COMPLETE & SIGN IN',
            onPressed: _handleCompleteProfile,
          ),
        ],
      ),
    );
  }

  // --- STEP 3B: SET NEW PASSWORD AFTER WHATSAPP OTP RESET ---

  Widget _buildResetPasswordStep() {
    return Form(
      key: _resetPwFormKey,
      child: Column(
        key: const ValueKey('step_reset_pw'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildProgressDots(activeStep: 3),
          const SizedBox(height: 14),
          const Text(
            'Set New Password',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Enter a new password to update your account and sign straight in',
            style: TextStyle(fontSize: 13.5, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          _buildPhoneSummaryChip(verified: true),
          const SizedBox(height: 18),
          TextFormField(
            controller: _resetPasswordController,
            obscureText: _obscureResetPw,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _handleResetPasswordSubmit(),
            decoration: _inputDecoration(
              label: 'New Password',
              hint: 'Minimum 8 characters',
              prefixIcon: Icons.lock_reset_rounded,
              suffixWidget: IconButton(
                icon: Icon(
                  _obscureResetPw
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                  color: const Color(0xFF64748B),
                ),
                onPressed: () =>
                    setState(() => _obscureResetPw = !_obscureResetPw),
              ),
            ),
            validator: (val) => (val == null || val.length < 8)
                ? 'Password must be at least 8 characters'
                : null,
          ),
          const SizedBox(height: 24),
          _buildPrimaryButton(
            label: 'UPDATE PASSWORD & SIGN IN',
            onPressed: _handleResetPasswordSubmit,
          ),
        ],
      ),
    );
  }

  // --- SHARED WIDGETS ---

  Widget _buildProgressDots({required int activeStep}) {
    return Row(
      children: List.generate(3, (i) {
        final stepNum = i + 1;
        final isDone = stepNum < activeStep;
        final isActive = stepNum == activeStep;
        return Expanded(
          child: Container(
            height: 5,
            margin: EdgeInsets.only(right: i < 2 ? 6 : 0),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              color: isDone
                  ? const Color(0xFF10B981)
                  : (isActive
                        ? const Color(0xFF4F46E5)
                        : const Color(0xFFE2E8F0)),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildPhoneSummaryChip({required bool verified}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: verified ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: verified ? const Color(0xFFA7F3D0) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          Icon(
            verified ? Icons.verified_rounded : Icons.phone_iphone_rounded,
            size: 18,
            color: verified
                ? const Color(0xFF059669)
                : const Color(0xFF475569),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _formatIndianPhone(_normalizedPhone),
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: verified
                    ? const Color(0xFF065F46)
                    : const Color(0xFF0F172A),
              ),
            ),
          ),
          if (verified)
            const Text(
              'WhatsApp Verified',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF059669),
              ),
            )
          else
            InkWell(
              onTap: _resetToMobileStep,
              borderRadius: BorderRadius.circular(6),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  'Change',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF4F46E5),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String label,
    String? hint,
    IconData? prefixIcon,
    Widget? prefixWidget,
    Widget? suffixWidget,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
    );
    final focusedBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.8),
    );

    return InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      prefixIcon: prefixWidget != null
          ? Padding(
              padding: const EdgeInsets.only(left: 14),
              child: prefixWidget,
            )
          : (prefixIcon != null ? Icon(prefixIcon) : null),
      prefixIconConstraints: prefixWidget != null
          ? const BoxConstraints(minWidth: 0, minHeight: 0)
          : null,
      suffixIcon: suffixWidget,
      border: border,
      enabledBorder: border,
      focusedBorder: focusedBorder,
    );
  }

  Widget _buildPrimaryButton({
    required String label,
    required VoidCallback onPressed,
    Color backgroundColor = const Color(0xFF4F46E5),
  }) {
    return SizedBox(
      height: 52,
      child: ElevatedButton(
        onPressed: _isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: backgroundColor,
          foregroundColor: Colors.white,
          elevation: 2,
          shadowColor: backgroundColor.withValues(alpha: 0.35),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: _isLoading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2.5,
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                  letterSpacing: 0.6,
                ),
              ),
      ),
    );
  }
}
