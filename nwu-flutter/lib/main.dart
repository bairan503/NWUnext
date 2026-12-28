import 'package:flutter/widgets.dart';
import 'package:flutter/semantics.dart';
import 'package:prism_ui/prism_ui.dart';

import 'api/nwu_api.dart';
import 'models.dart';
import 'ui/appearance.dart';
import 'ui/desktop_frame.dart';
import 'ui/login_page.dart';
import 'ui/nwu_localizations.dart';
import 'ui/shell_page.dart';
import 'ui/widgets.dart';

// Keep the semantics tree enabled so screen readers and UI-automation tools
// can inspect the Flutter canvas (also makes smoke testing possible).
SemanticsHandle? _semanticsHandle;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  _semanticsHandle = SemanticsBinding.instance.ensureSemantics();
  assert(_semanticsHandle != null);
  appearance.load();
  runApp(const NwuApp());
}

class NwuApp extends StatefulWidget {
  const NwuApp({super.key});

  @override
  State<NwuApp> createState() => _NwuAppState();
}

class _NwuAppState extends State<NwuApp> {
  bool _loggedIn = false;
  bool _bootstrapping = true;
  bool _autoLoginRunning = false;
  String? _notice;
  String? _displayName;
  List<SavedAccountInfo> _savedAccounts = const [];
  // A fresh navigator key on each auth transition drops the old route
  // completely (including the password field's semantics/value) instead of
  // keeping the login page around offstage.
  GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: Color(Appearance.colors[appearance.accent]),
      brightness: brightness,
      style: ColorStyle.soft,
    ),
    fontFamily: 'NwuSans',
    fontFamilyFallback: const ['Segoe UI', 'Microsoft YaHei UI', 'sans-serif'],
  );

  void _onLoggedIn() {
    setState(() {
      _loggedIn = true;
      _notice = null;
      _displayName = null;
      _navigatorKey = GlobalKey<NavigatorState>();
    });
    _refreshSavedAccounts();
  }

  void _onProfile(StudentDetail profile) {
    if (!mounted || !_loggedIn) return;
    final name = profile.name.trim();
    if (name.isNotEmpty && name != _displayName) {
      setState(() => _displayName = name);
    }
  }

  Future<void> _refreshSavedAccounts() async {
    try {
      final state = await api.fetchSavedAccounts();
      if (!mounted) return;
      setState(() => _savedAccounts = state.accounts);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    String? notice;
    String? user;
    List<SavedAccountInfo> accounts = const [];
    try {
      final state = await api.fetchSavedAccounts();
      accounts = state.accounts;
      if (state.autoLogin && state.activeUsername != null) {
        try {
          user = await api.autoLogin();
        } catch (e) {
          notice = '自动登录失败：$e';
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _savedAccounts = accounts;
      _bootstrapping = false;
      _loggedIn = user != null;
      _notice = notice;
      _navigatorKey = GlobalKey<NavigatorState>();
    });
  }

  Future<void> _autoLoginAs(String username) async {
    if (_autoLoginRunning) return;
    _autoLoginRunning = true;
    try {
      final user = await api.autoLogin(username: username);
      if (!mounted) return;
      if (user != null) {
        _onLoggedIn();
      } else {
        setState(() => _notice = '该账号未能自动登录，请重新输入密码');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _notice = '自动登录失败：$e');
    } finally {
      _autoLoginRunning = false;
    }
  }

  Future<void> _onSwitchAccount() async {
    await api.logout(keepSession: true);
    List<SavedAccountInfo> accounts = const [];
    try {
      accounts = (await api.fetchSavedAccounts()).accounts;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _loggedIn = false;
      _displayName = null;
      _savedAccounts = accounts;
      _notice = '已退出当前账号，请选择已保存的账号自动登录，或直接登录新账号';
      _navigatorKey = GlobalKey<NavigatorState>();
    });
  }

  Future<void> _onLogout({String? notice}) async {
    await api.logout();
    List<SavedAccountInfo> accounts = const [];
    try {
      accounts = (await api.fetchSavedAccounts()).accounts;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _loggedIn = false;
      _displayName = null;
      _savedAccounts = accounts;
      _notice = notice;
      _navigatorKey = GlobalKey<NavigatorState>();
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget home;
    if (_bootstrapping) {
      home = Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: GlassPanel(
              padding: const EdgeInsets.all(30),
              radius: 30,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ActivityIndicator(size: 22),
                  const SizedBox(width: 14),
                  const Text('正在恢复教务会话…'),
                ],
              ),
            ),
          ),
        ],
      );
    } else if (_loggedIn) {
      home = ShellPage(
        key: const ValueKey('shell'),
        onLogout: _onLogout,
        onSwitchAccount: _onSwitchAccount,
        onProfile: _onProfile,
        displayName: _displayName,
        username: api.username,
      );
    } else {
      home = LoginPage(
        key: const ValueKey('login'),
        onLoggedIn: _onLoggedIn,
        notice: _notice,
        savedAccounts: _savedAccounts,
        onSavedAccount: _autoLoginAs,
      );
    }
    return ListenableBuilder(
      listenable: appearance,
      builder: (context, _) => PrismApp(
        navigatorKey: _navigatorKey,
        title: '智慧西法大',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: ThemeMode.values[appearance.mode],
        liquidGlass: LiquidGlassQuality.standard,
        localizationsDelegates: const [NwuLocalizationsDelegate()],
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, child) {
          final size = MediaQuery.sizeOf(context);
          return ViewScope(
            size: size,
            isMobile: size.width < 820,
            child: DefaultTextStyle(
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(decoration: TextDecoration.none),
              child: DesktopFrame(child: child ?? const SizedBox.shrink()),
            ),
          );
        },
        home: FrameContent(child: home),
      ),
    );
  }
}
