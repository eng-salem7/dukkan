// شاشة إعادة تعيين كلمة مرور المالك برمز تحقق داخل التطبيق
// (وضع Supabase فقط) — بلا أي رابط خارجي:
// ١) إدخال البريد ← إرسال رمز من ٦ أرقام إلى البريد.
// ٢) إدخال الرمز ← التحقق منه.
// ٣) إدخال كلمة المرور الجديدة وتأكيدها ← تحديثها والعودة للدخول.
// تُعرض هذه الشاشة تحت FlutterMaterialScope (انظر AuthGate)،
// لأن MaterialApp الأعلى من material_ui لا يزوّدها بتوطين
// Flutter ولا ScaffoldMessenger.
// خدمة البريد المدمجة في Supabase تسمح برسالتين في الساعة فقط.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/auth_service.dart';

/// مدة الانتظار قبل السماح بإعادة إرسال الرمز.
const int kOtpResendCooldownSeconds = 60;

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, this.initialEmail = ''});

  final String initialEmail;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmController = TextEditingController();
  final _auth = AuthService.instance;

  /// ٠ = البريد، ١ = الرمز، ٢ = كلمة المرور الجديدة.
  var _step = 0;
  var _busy = false;
  var _obscure = true;
  String? _error;
  String? _info;
  var _resendSeconds = 0;
  Timer? _resendTimer;

  @override
  void initState() {
    super.initState();
    _emailController.text = widget.initialEmail;
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailController.dispose();
    _codeController.dispose();
    _newPasswordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _startResendCooldown() {
    _resendTimer?.cancel();
    setState(() => _resendSeconds = kOtpResendCooldownSeconds);
    _resendTimer = Timer.periodic(
      const Duration(seconds: 1),
      (timer) {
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
      },
    );
  }

  Future<void> _sendCode({required bool isResend}) async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'أدخل البريد الإلكتروني أولاً');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    final result = await _auth.sendPasswordResetOtp(email);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.isOk) {
      setState(() => _error = result.error);
      return;
    }
    _startResendCooldown();
    setState(() {
      _step = 1;
      _info = isResend
          ? 'أُرسل رمز جديد إلى بريدك — أدخله هنا'
          : 'إن كان هذا البريد مسجلاً فسيصلك رمز تحقق من ٦ أرقام '
              'خلال لحظات (تحقق من البريد الوارد والبريد غير المرغوب)';
    });
  }

  Future<void> _verifyCode() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'أدخل رمز التحقق');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    final result = await _auth.verifyPasswordResetOtp(
      email: _emailController.text.trim(),
      token: code,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.isOk) {
      setState(() => _error = result.error);
      return;
    }
    setState(() {
      _step = 2;
      _info = 'الرمز صحيح — أدخل كلمة المرور الجديدة';
    });
  }

  Future<void> _saveNewPassword() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    final result = await _auth.updatePasswordAfterReset(
      newPassword: _newPasswordController.text,
      confirmPassword: _confirmController.text,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!result.isOk) {
      setState(() => _error = result.error);
      return;
    }
    // نجاح: العودة لشاشة الدخول مع إشعار بالنجاح.
    if (mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('إعادة تعيين كلمة المرور')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // مؤشر الخطوات.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _stepChip(theme, 0, 'البريد'),
                      _stepConnector(theme, _step > 0),
                      _stepChip(theme, 1, 'الرمز'),
                      _stepConnector(theme, _step > 1),
                      _stepChip(theme, 2, 'كلمة جديدة'),
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (_step == 0) ...[
                    Text(
                      'أدخل بريدك الإلكتروني ليصلك رمز تحقق من ٦ أرقام، '
                      'ثم غيّر كلمة المرور من داخل التطبيق.',
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'البريد الإلكتروني',
                        prefixIcon: Icon(Icons.email),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : () => _sendCode(isResend: false),
                      child: _busy
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('إرسال رمز التحقق'),
                    ),
                  ],
                  if (_step == 1) ...[
                    Text(
                      'أُرسل الرمز إلى ${_emailController.text.trim()}',
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _codeController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'رمز التحقق (٦ أرقام)',
                        prefixIcon: Icon(Icons.pin),
                        border: OutlineInputBorder(),
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _verifyCode,
                      child: _busy
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('تحقق من الرمز'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: (_busy || _resendSeconds > 0)
                          ? null
                          : () => _sendCode(isResend: true),
                      child: Text(
                        _resendSeconds > 0
                            ? 'إعادة إرسال الرمز بعد $_resendSeconds ثانية'
                            : 'إعادة إرسال الرمز',
                      ),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _step = 0;
                                _error = null;
                                _info = null;
                              }),
                      child: const Text('تغيير البريد الإلكتروني'),
                    ),
                  ],
                  if (_step == 2) ...[
                    Text(
                      'أدخل كلمة المرور الجديدة (٦ أحرف على الأقل).',
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _newPasswordController,
                      obscureText: _obscure,
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور الجديدة',
                        prefixIcon: const Icon(Icons.lock),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscure
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () =>
                              setState(() => _obscure = !_obscure),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _confirmController,
                      obscureText: _obscure,
                      decoration: const InputDecoration(
                        labelText: 'تأكيد كلمة المرور الجديدة',
                        prefixIcon: Icon(Icons.lock_outline),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _saveNewPassword,
                      child: _busy
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('حفظ كلمة المرور الجديدة'),
                    ),
                  ],
                  if (_info != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _info!,
                      style: TextStyle(color: theme.colorScheme.primary),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stepChip(ThemeData theme, int index, String label) {
    final active = _step == index;
    final done = _step > index;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: active || done
            ? theme.colorScheme.primary
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: active || done
              ? theme.colorScheme.onPrimary
              : theme.colorScheme.onSurfaceVariant,
          fontWeight: active ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }

  Widget _stepConnector(ThemeData theme, bool done) {
    return Container(
      width: 16,
      height: 2,
      color: done
          ? theme.colorScheme.primary
          : theme.colorScheme.surfaceContainerHighest,
    );
  }
}
