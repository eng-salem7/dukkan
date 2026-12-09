// شاشة الدخول وإنشاء حساب المالك الأول — مكتبة Flutter الأصلية فقط.
// في الوضع المحلي بلا أي حساب تُعرض شاشة إنشاء حساب المالك أولاً.
// ملاحظة: تُعرض هذه الشاشة تحت MaterialApp من material_ui، لذا
// تُغلَّف بشاشة ScaffoldMessenger وTheme خاصين بمكتبة Flutter
// (انظر AuthGate) حتى تعمل SnackBar والألوان كما هو متوقع.

import 'package:flutter/material.dart';
import '../../core/auth_service.dart';
import '../../core/customer_auth.dart';
import '../../core/local_auth_store.dart';
import 'auth_gate.dart';
import 'reset_password_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  final _nameController = TextEditingController();
  final _auth = AuthService.instance;
  final _customerAuth = CustomerAuthService.instance;
  var _busy = false;
  var _obscure = true;
  var _customerMode = false;
  var _registerMode = false;
  String? _error;

  /// هل نحتاج إنشاء حساب المالك الأول؟ (وضع محلي بلا أي حساب).
  bool get _needsSetup =>
      _auth.mode == AuthMode.local &&
      LocalAuthStore().listRecords().isEmpty;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    // تسجيل زبون جديد بنفسه: الاسم + رقم الجوال + PIN يختاره.
    if (_customerMode && _registerMode) {
      final name = _nameController.text.trim();
      final phone = _emailController.text.trim();
      final pin = _passwordController.text;
      if (pin != _confirmController.text) {
        setState(() => _error = 'كلمتا المرور غير متطابقتين');
        return;
      }
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        final result = await _customerAuth.registerSelf(
          name: name,
          phone: phone,
          pin: pin,
        );
        // عند النجاح يعيد AuthGate بناء الشاشة تلقائياً (ValueNotifier).
        if (!result.isOk && mounted) {
          setState(() => _error = result.error);
        }
      } finally {
        if (mounted) {
          setState(() => _busy = false);
        }
      }
      return;
    }
    // دخول الزبون برقم جواله وكلمة المرور (حسابه للطلب بالدين).
    if (_customerMode) {
      final phone = _emailController.text.trim();
      final pin = _passwordController.text;
      if (phone.isEmpty || pin.isEmpty) {
        setState(() => _error = 'أدخل رقم الجوال وكلمة المرور');
        return;
      }
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        final result =
            await _customerAuth.signIn(phone: phone, pin: pin);
        // عند النجاح يعيد AuthGate بناء الشاشة تلقائياً (ValueNotifier).
        if (!result.isOk && mounted) {
          setState(() => _error = result.error);
        }
      } finally {
        if (mounted) {
          setState(() => _busy = false);
        }
      }
      return;
    }
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'أدخل البريد الإلكتروني وكلمة المرور');
      return;
    }
    if (_needsSetup) {
      if (password.length < 6) {
        setState(() => _error = 'كلمة المرور من ٦ أحرف على الأقل');
        return;
      }
      if (password != _confirmController.text) {
        setState(() => _error = 'كلمتا المرور غير متطابقتين');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final AuthResult result;
      if (_needsSetup) {
        final record = await LocalAuthStore().createUser(
          email: email,
          password: password,
        );
        result = await _auth.signIn(
          email: record.user.email,
          password: password,
        );
      } else {
        result = await _auth.signIn(email: email, password: password);
      }
      // عند النجاح يعيد AuthGate بناء الشاشة تلقائياً (ValueNotifier).
      if (!result.isOk && mounted) {
        setState(() => _error = result.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _forgotPassword() async {
    if (_auth.mode == AuthMode.local) {
      // لا يوجد زر يمسح الحسابات بلا إثبات هوية: إعادة التعيين
      // المحلي تتطلب مسح بيانات التطبيق من إعدادات الجهاز نفسه،
      // وهو إثبات ملكية الجهاز عبر نظام التشغيل. تنبيه: مسح
      // بيانات التطبيق يحذف كل بيانات الدكان المحفوظة على الجهاز.
      await showDialog<void>(
        context: context,
        // الحوار يُدرج في Overlay خارج شجرة الشاشة، فلا يرث توطين
        // Flutter من النطاق الأب — يُغلَّف محتواه هنا مباشرة.
        builder: (context) => FlutterMaterialScope(
          child: AlertDialog(
            title: const Text('نسيت كلمة المرور؟'),
            content: const Text(
              'الوضع المحلي بلا استعادة بالبريد، ولا يمكن إعادة تعيين '
              'الحساب من داخل التطبيق. لإعادة التعيين امسح بيانات '
              'التطبيق من إعدادات جهازك (الإعدادات ← التطبيقات ← '
              'دكان ← التخزين ← مسح البيانات)، ثم أنشئ حساب مالك '
              'جديداً عند فتح التطبيق.\n\n'
              'تنبيه: مسح بيانات التطبيق يحذف كل بيانات الدكان '
              'المحفوظة على هذا الجهاز (المنتجات والمبيعات والديون).',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('فهمت'),
              ),
            ],
          ),
        ),
      );
      return;
    }
    // وضع Supabase: رمز تحقق يُرسل إلى البريد ويُدخل داخل التطبيق
    // (بلا أي رابط خارجي — رابط localhost القديم كان يفشل).
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => FlutterMaterialScope(
          child: ResetPasswordScreen(
            initialEmail: _emailController.text.trim(),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (changed == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'تم تغيير كلمة المرور بنجاح — سجّل دخولك بكلمة المرور الجديدة',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final needsSetup = _needsSetup;
    return Scaffold(
      appBar: AppBar(title: const Text('دكان')),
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
                  Text(
                    needsSetup
                        ? 'إنشاء حساب المالك'
                        : _customerMode
                            ? _registerMode
                                ? 'تسجيل زبون جديد'
                                : 'دخول الزبون'
                            : 'تسجيل الدخول',
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    needsSetup
                        ? 'هذه أول مرة على هذا الجهاز — أنشئ حساب مالك '
                            'الدكان (يُحفظ محلياً على جهازك فقط).'
                        : _customerMode
                            ? _registerMode
                                ? 'سجّل اسمك ورقم جوالك واختر كلمة مرور '
                                    'من ٦ أحرف على الأقل لتتصفح المنتجات '
                                    'وتطلب من جوالك.'
                                : 'ادخل برقم جوالك وكلمة المرور التي أعطاك '
                                    'إياها صاحب الدكان لتطلب بالدين.'
                            : _auth.mode == AuthMode.local
                                ? 'وضع محلي — الحسابات على هذا الجهاز فقط.'
                                : 'تسجيل دخول عبر Supabase.',
                    style: Theme.of(context).textTheme.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  if (_customerMode && _registerMode) ...[
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: 'الاسم',
                        prefixIcon: Icon(Icons.person),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: _emailController,
                    keyboardType: _customerMode
                        ? TextInputType.phone
                        : TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText:
                          _customerMode ? 'رقم الجوال' : 'البريد الإلكتروني',
                      prefixIcon: Icon(
                        _customerMode ? Icons.phone : Icons.email,
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    obscureText: _obscure,
                    decoration: InputDecoration(
                      labelText: 'كلمة المرور',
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
                  if ((needsSetup && !_customerMode) ||
                      (_customerMode && _registerMode)) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _confirmController,
                      obscureText: _obscure,
                      decoration: const InputDecoration(
                        labelText: 'تأكيد كلمة المرور',
                        prefixIcon: Icon(Icons.lock_outline),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(
                            needsSetup
                                ? 'إنشاء الحساب'
                                : _customerMode
                                    ? _registerMode
                                        ? 'تسجيل'
                                        : 'دخول الزبون'
                                    : 'دخول',
                          ),
                  ),
                  if (!needsSetup && !_customerMode)
                    TextButton(
                      onPressed: _busy ? null : _forgotPassword,
                      child: const Text('نسيت كلمة المرور؟'),
                    ),
                  if (!needsSetup)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _customerMode = !_customerMode;
                                _registerMode = false;
                                _error = null;
                              }),
                      child: Text(
                        _customerMode ? 'دخول المالك' : 'دخول زبون',
                      ),
                    ),
                  if (!needsSetup && _customerMode)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _registerMode = !_registerMode;
                                _error = null;
                              }),
                      child: Text(
                        _registerMode
                            ? 'عندي حساب — دخول'
                            : 'تسجيل جديد',
                      ),
                    ),
                  if (!needsSetup && _customerMode && !_registerMode)
                    const Text(
                      'نسيت كلمة المرور؟ راجع صاحب الدكان ليعيّن لك '
                      'كلمة مرور جديدة.',
                      textAlign: TextAlign.center,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
