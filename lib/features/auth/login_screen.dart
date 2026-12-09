// شاشة الدخول وإنشاء حساب المالك الأول — مكتبة Flutter الأصلية فقط.
// في الوضع المحلي بلا أي حساب تُعرض شاشة إنشاء حساب المالك أولاً.
// ملاحظة: تُعرض هذه الشاشة تحت MaterialApp من material_ui، لذا
// تُغلَّف بشاشة ScaffoldMessenger وTheme خاصين بمكتبة Flutter
// (انظر AuthGate) حتى تعمل SnackBar والألوان كما هو متوقع.

import 'package:flutter/material.dart';
import '../../core/auth_service.dart';
import '../../core/customer_auth.dart';
import '../../core/local_auth_store.dart';
import '../../core/shop_context.dart';
import '../../core/shop_service.dart';
import 'auth_gate.dart';
import 'reset_password_screen.dart';
import 'shop_qr_code.dart';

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
  // (المرحلة 8) تسجيل صاحب دكان جديد بنفسه في وضع Supabase.
  var _ownerRegisterMode = false;
  // طلب الدكان أُرسل وبانتظار موافقة سالم.
  var _shopRequestPending = false;
  String? _requestedShopCode;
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
    // تسجيل صاحب دكان جديد بنفسه (المرحلة 8): بريده وكلمة
    // مروره عبر Supabase Auth، ثم طلب دكان يبقى بانتظار
    // موافقة سالم قبل أن يستطيع الدخول.
    if (_ownerRegisterMode) {
      final email = _emailController.text.trim();
      final password = _passwordController.text;
      if (email.isEmpty || password.isEmpty) {
        setState(() => _error = 'أدخل البريد الإلكتروني وكلمة المرور');
        return;
      }
      if (password.length < 6) {
        setState(() => _error = 'كلمة المرور من ٦ أحرف على الأقل');
        return;
      }
      if (password != _confirmController.text) {
        setState(() => _error = 'كلمتا المرور غير متطابقتين');
        return;
      }
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        final result = await _auth.signUpOwner(
          email: email,
          password: password,
        );
        if (!result.isOk) {
          if (mounted) setState(() => _error = result.error);
          return;
        }
        await _sendShopRequest();
      } finally {
        if (mounted) {
          setState(() => _busy = false);
        }
      }
      return;
    }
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

  /// يرسل طلب دكان جديد لصاحب الدكان المسجّل للتو (أو يعيد
  /// إرساله)؛ وعند النجاح يعرض شاشة انتظار موافقة سالم.
  Future<void> _sendShopRequest() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ShopService().requestShop();
      if (!mounted) return;
      if (!result.isOk) {
        setState(() => _error = result.error);
        return;
      }
      setState(() {
        _shopRequestPending = true;
        _requestedShopCode = result.shop?.code;
      });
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

  /// شاشة انتظار موافقة سالم على طلب الدكان الجديد: تُعرض
  /// بعد إرسال الطلب، مع رمز الدكان الجديد وزر إعادة الإرسال.
  Widget _shopRequestPendingView() {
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
                  const Icon(
                    Icons.hourglass_top,
                    size: 56,
                    color: Color(0xFF8A6D2B),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'طلب دكانك بانتظار موافقة سالم',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _requestedShopCode != null &&
                            _requestedShopCode!.isNotEmpty
                        ? 'رمز دكانك هو $_requestedShopCode — احتفظ به '
                            'وأعطه لزبائنك بعد الاعتماد. ستستطيع '
                            'الدخول بعد أن يوافق سالم على طلبك.'
                        : 'ستستطيع الدخول بعد أن يوافق سالم على طلبك.',
                    textAlign: TextAlign.center,
                  ),
                  // رمز QR للرمز: يعرضه المالك لزبائنه (أو يصوّره
                  // ويطبعه) فيمسحونه فيدخلون دكانه بلا إدخال يدوي.
                  if (_requestedShopCode != null &&
                      _requestedShopCode!.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    ShopQrCode(code: _requestedShopCode!, size: 180),
                    const SizedBox(height: 8),
                    const Text(
                      'أعرض هذا الرمز لزبائنك ليمسحوه ويدخلوا '
                      'دكانك مباشرة.',
                      textAlign: TextAlign.center,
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
                    onPressed: _busy ? null : _sendShopRequest,
                    child: const Text('إعادة إرسال الطلب'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _shopRequestPending = false;
                              _ownerRegisterMode = false;
                              _error = null;
                            }),
                    child: const Text('عودة إلى الدخول'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final needsSetup = _needsSetup;
    if (_shopRequestPending) return _shopRequestPendingView();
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
                        : _ownerRegisterMode
                            ? 'تسجيل صاحب دكان جديد'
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
                        : _ownerRegisterMode
                            ? 'أنشئ حسابك ببريدك، ثم أرسل طلب دكانك — '
                                'يبقى بانتظار موافقة سالم قبل أن تستطيع '
                                'الدخول.'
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
                  // (المرحلة 8) رمز دكان الزبون الحالي مع زر تغييره.
                  if (_customerMode &&
                      ShopContext.instance.shopCode != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'رمز دكانك: ${ShopContext.instance.shopCode}',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () async {
                                  await ShopContext.instance
                                      .clearShopCode();
                                  // عند المسح يعيد AuthGate البناء إلى
                                  // شاشة الرمز تلقائياً.
                                },
                          child: const Text('تغيير'),
                        ),
                      ],
                    ),
                  ],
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
                      (_customerMode && _registerMode) ||
                      _ownerRegisterMode) ...[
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
                                : _ownerRegisterMode
                                    ? 'إنشاء الحساب وإرسال الطلب'
                                    : _customerMode
                                        ? _registerMode
                                            ? 'تسجيل'
                                            : 'دخول الزبون'
                                        : 'دخول',
                          ),
                  ),
                  if (!needsSetup && !_customerMode && !_ownerRegisterMode)
                    TextButton(
                      onPressed: _busy ? null : _forgotPassword,
                      child: const Text('نسيت كلمة المرور؟'),
                    ),
                  // (المرحلة 8) تسجيل صاحب دكان جديد — وضع Supabase فقط.
                  if (!needsSetup &&
                      !_customerMode &&
                      _auth.mode == AuthMode.supabase)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _ownerRegisterMode = !_ownerRegisterMode;
                                _error = null;
                              }),
                      child: Text(
                        _ownerRegisterMode
                            ? 'عندي حساب — دخول المالك'
                            : 'تسجيل صاحب دكان جديد',
                      ),
                    ),
                  if (!needsSetup)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _customerMode = !_customerMode;
                                _registerMode = false;
                                _ownerRegisterMode = false;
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
