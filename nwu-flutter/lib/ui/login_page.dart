import 'dart:async';

import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../api/nwu_api.dart';
import '../models.dart';
import 'widgets.dart';
import 'appearance.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.onLoggedIn,
    this.notice,
    this.savedAccounts = const [],
    this.onSavedAccount,
  });

  final VoidCallback onLoggedIn;
  final String? notice;
  final List<SavedAccountInfo> savedAccounts;
  final Future<void> Function(String username)? onSavedAccount;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _loading = false;
  bool _remember = true;
  String? _busyAccount;
  String? _error;

  bool get _busy => _loading || _busyAccount != null;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final user = _username.text.trim();
    final password = _password.text;
    if (user.isEmpty || password.isEmpty) {
      setState(() => _error = '请输入学号和密码');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await api.login(user, password, remember: _remember);
      if (!mounted) return;
      _password.clear();
      widget.onLoggedIn();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loginSaved(SavedAccountInfo account) async {
    if (_busy || widget.onSavedAccount == null) return;
    setState(() {
      _busyAccount = account.username;
      _error = null;
    });
    try {
      await widget.onSavedAccount!(account.username);
    } finally {
      if (mounted) setState(() => _busyAccount = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 880;
    return Stack(
      fit: StackFit.expand,
      children: [
        SafeArea(
          child: Padding(
            padding: EdgeInsets.all(wide ? 18 : 0),
            child: Row(
              children: [
                if (wide) const Expanded(child: _CampusCover()),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 30,
                        vertical: 28,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 390),
                        child: _form(context, wide),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _form(BuildContext context, bool wide) {
    final scheme = Theme.of(context).colorScheme;
    final labelStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    );
    final message = _error ?? widget.notice;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!wide) ...[
          const Align(
            alignment: Alignment.centerLeft,
            child: BrandMark(size: 50),
          ),
          const SizedBox(height: 20),
          Text('智慧西法大', style: labelStyle),
          const SizedBox(height: 6),
        ],
        Text(
          '登录教务系统',
          style: TextStyle(
            fontSize: 36,
            fontWeight: FontWeight.w700,
            height: 1.18,
            letterSpacing: -.9,
            color: scheme.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '使用西北政法大学统一身份认证账号',
          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 30),
        if (widget.savedAccounts.isNotEmpty) ...[
          Text('已保存的账号', style: labelStyle),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final account in widget.savedAccounts)
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _loginSaved(account),
                  icon: _busyAccount == account.username
                      ? const ActivityIndicator(size: 15)
                      : const Icon(Icons.person_outline_rounded, size: 17),
                  label: Text(
                    account.displayName.isEmpty
                        ? account.username
                        : account.displayName,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 25),
        ],
        Text('学号 / 工号', style: labelStyle),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('login-username'),
          controller: _username,
          enabled: !_busy,
          autofocus: true,
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _passwordFocus.requestFocus(),
          decoration: const InputDecoration(hintText: '请输入学号或工号'),
        ),
        const SizedBox(height: 17),
        Text('密码', style: labelStyle),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('login-password'),
          controller: _password,
          focusNode: _passwordFocus,
          enabled: !_busy,
          obscureText: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(hintText: '请输入统一身份认证密码'),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Checkbox(
              value: _remember,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _remember = value ?? false),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _busy
                    ? null
                    : () => setState(() => _remember = !_remember),
                child: Text('在此设备上记住账号并自动登录', style: labelStyle),
              ),
            ),
          ],
        ),
        if (message != null) ...[
          const SizedBox(height: 5),
          if (_error != null)
            ErrorBox(message, key: const ValueKey('login-error'))
          else
            Text(
              message,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          height: 48,
          child: FilledButton.icon(
            key: const ValueKey('login-submit'),
            onPressed: _busy ? null : _submit,
            icon: _loading
                ? ActivityIndicator(size: 17, color: scheme.onSurfaceVariant)
                : const Icon(Icons.arrow_forward_rounded, size: 18),
            label: Text(_loading ? '正在登录…' : '登录'),
          ),
        ),
      ],
    );
  }
}

class _CampusCover extends StatefulWidget {
  const _CampusCover();
  @override
  State<_CampusCover> createState() => _CampusCoverState();
}

class _CampusCoverState extends State<_CampusCover> {
  int photo = 1;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (mounted && !MediaQuery.disableAnimationsOf(context)) {
        setState(() => photo = photo % (wallpapers.length - 1) + 1);
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF10213C),
                  Color(0xFF1A3B69),
                  Color(0xFF101C36),
                ],
              ),
            ),
          ),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 650),
            layoutBuilder: (current, previous) =>
                Stack(fit: StackFit.expand, children: [...previous, ?current]),
            child: Image.asset(
              'assets/campus/$photo.jpg',
              key: ValueKey(photo),
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
          ),
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x90101C36),
                    Color(0x10101C36),
                    Color(0xB0101C36),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            right: 22,
            bottom: 28,
            child: Row(
              children: [
                for (int i = 1; i < wallpapers.length; i++)
                  GestureDetector(
                    onTap: () => setState(() => photo = i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 2,
                      ),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        height: 6,
                        width: i == photo ? 24 : 7,
                        decoration: BoxDecoration(
                          color: i == photo
                              ? const Color(0xffffffff)
                              : const Color(0x88ffffff),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            top: 30,
            left: 30,
            child: Row(
              children: [
                const BrandMark(size: 46),
                const SizedBox(width: 12),
                Text(
                  '智慧西法大',
                  style: TextStyle(
                    color: const Color(0xFFFFFFFF).withValues(alpha: .94),
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const Positioned(
            left: 32,
            right: 32,
            bottom: 32,
            child: Text(
              '西北政法大学',
              style: TextStyle(
                color: Color(0xFFE6EEFE),
                fontSize: 25,
                fontWeight: FontWeight.w600,
                letterSpacing: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
