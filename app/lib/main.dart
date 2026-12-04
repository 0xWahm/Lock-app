import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'lock_service.dart';

// ---------------------------------------------------------------- palette
const _bg = Color(0xFF0A1210);
const _card = Color(0xFF121D1A);
const _cardHi = Color(0xFF182622);
const _mint = Color(0xFF34D8A5);
const _amber = Color(0xFFF5B642);
const _red = Color(0xFFFF6B6B);
const _text = Color(0xFFE8F3EF);
const _muted = Color(0xFF8AA39B);

void main() => runApp(const LockApp());

class LockApp extends StatefulWidget {
  const LockApp({super.key});
  @override
  State<LockApp> createState() => _LockAppState();
}

class _LockAppState extends State<LockApp> {
  final svc = LockService();
  @override
  void initState() {
    super.initState();
    svc.connect();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _mint,
      brightness: Brightness.dark,
    ).copyWith(surface: _bg, primary: _mint, error: _red);
    return MaterialApp(
      title: 'Smart Lock',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: _bg,
        canvasColor: _bg,
        fontFamily: 'Roboto',
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: _card,
          indicatorColor: _mint.withAlpha(40),
          labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: s.contains(WidgetState.selected) ? _mint : _muted,
              )),
          iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
              color: s.contains(WidgetState.selected) ? _mint : _muted)),
        ),
      ),
      home: SplashScreen(next: Shell(svc: svc)),
    );
  }
}

// ---------------------------------------------------------------- shell
class Shell extends StatefulWidget {
  final LockService svc;
  const Shell({super.key, required this.svc});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeTab(svc: widget.svc),
      ActivityTab(svc: widget.svc),
      CodesTab(svc: widget.svc),
    ];
    return Scaffold(
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: KeyedSubtree(key: ValueKey(_i), child: pages[_i]),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: (v) => setState(() => _i = v),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.lock_outline),
              selectedIcon: Icon(Icons.lock),
              label: 'Door'),
          NavigationDestination(
              icon: Icon(Icons.timeline_outlined),
              selectedIcon: Icon(Icons.timeline),
              label: 'Activity'),
          NavigationDestination(
              icon: Icon(Icons.key_outlined),
              selectedIcon: Icon(Icons.key),
              label: 'Guest codes'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- shared bits
String methodLabel(String m) => switch (m) {
      'rfid' => 'RFID card',
      'keypad' => 'Keypad PIN',
      'app' => 'Mobile app',
      'otp' => 'Guest code',
      _ => 'Unknown',
    };

IconData methodIcon(String m) => switch (m) {
      'rfid' => Icons.contactless_outlined,
      'keypad' => Icons.dialpad_rounded,
      'app' => Icons.smartphone_rounded,
      'otp' => Icons.key_rounded,
      _ => Icons.help_outline,
    };

String two(int n) => n.toString().padLeft(2, '0');
String clock(DateTime t) => '${two(t.hour)}:${two(t.minute)}';

String ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

class Pill extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  const Pill(this.text, this.color, {super.key, this.icon});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
            color: color.withAlpha(32),
            borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5)
          ],
          Text(text,
              style: TextStyle(
                  color: color, fontSize: 12, fontWeight: FontWeight.w600)),
        ]),
      );
}

class Header extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget? trailing;
  const Header(this.title, this.subtitle, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(
                      color: _text,
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style: const TextStyle(color: _muted, fontSize: 14)),
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      );
}

// ---------------------------------------------------------------- door tab
class HomeTab extends StatefulWidget {
  final LockService svc;
  const HomeTab({super.key, required this.svc});
  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  bool _pending = false;
  bool? _before;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    widget.svc.addListener(_onSvc);
  }

  @override
  void dispose() {
    widget.svc.removeListener(_onSvc);
    _t?.cancel();
    super.dispose();
  }

  void _onSvc() {
    if (_pending && widget.svc.locked != _before && mounted)
      setState(() => _pending = false);
  }

  void _toggle() {
    final s = widget.svc;
    if (!s.connected || s.lockOnline == false || _pending) return;
    HapticFeedback.mediumImpact();
    _before = s.locked;
    setState(() => _pending = true);
    s.locked == false ? s.lock() : s.unlock();
    _t?.cancel();
    _t = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _pending = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.svc;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final l = s.locked;
        final lockDown = s.connected && s.lockOnline == false;
        final color = (l == null || lockDown) ? _muted : (l ? _mint : _amber);
        final now = DateTime.now();
        LogEntry? last;
        for (final e in s.log) {
          if (e.success) {
            last = e;
            break;
          }
        }
        final failedToday = s.log
            .where((e) =>
                !e.success &&
                e.time.year == now.year &&
                e.time.month == now.month &&
                e.time.day == now.day)
            .length;
        final active = s.otps.values.where((v) => v.isAfter(now)).length;

        return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Header('My Door', 'Smart lock',
              trailing: !s.connected
                  ? const Pill('No internet', _red, icon: Icons.wifi_off)
                  : (s.lockOnline == false
                      ? const Pill('Lock offline', _amber,
                          icon: Icons.portable_wifi_off)
                      : const Pill('Online', _mint, icon: Icons.wifi))),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            child: s.alert == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                      decoration: BoxDecoration(
                        color: _red.withAlpha(30),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: _red.withAlpha(110)),
                      ),
                      child: Row(children: [
                        const Icon(Icons.shield_outlined, color: _red),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Text(s.alert!,
                                style: const TextStyle(
                                    color: _text,
                                    fontWeight: FontWeight.w600))),
                        IconButton(
                            onPressed: s.clearAlert,
                            icon: const Icon(Icons.close, color: _muted)),
                      ]),
                    ),
                  ),
          ),
          const SizedBox(height: 28),
          Center(
            child: GestureDetector(
              onTap: _toggle,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeOutCubic,
                width: 236,
                height: 236,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                      colors: [color.withAlpha(46), color.withAlpha(8)]),
                  border: Border.all(color: color.withAlpha(70), width: 2),
                  boxShadow: [
                    BoxShadow(
                        color: color.withAlpha(55),
                        blurRadius: 60,
                        spreadRadius: 6)
                  ],
                ),
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 400),
                    width: 168,
                    height: 168,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _card,
                      border: Border.all(color: color, width: 3),
                    ),
                    child: _pending
                        ? Padding(
                            padding: const EdgeInsets.all(60),
                            child: CircularProgressIndicator(
                                strokeWidth: 4, color: color),
                          )
                        : AnimatedSwitcher(
                            duration: const Duration(milliseconds: 300),
                            transitionBuilder: (c, a) => ScaleTransition(
                                scale: a,
                                child: FadeTransition(opacity: a, child: c)),
                            child: Icon(
                              lockDown
                                  ? Icons.cloud_off_rounded
                                  : (l == null
                                      ? Icons.sync
                                      : (l
                                          ? Icons.lock_rounded
                                          : Icons.lock_open_rounded)),
                              key: ValueKey('$l$lockDown'),
                              size: 76,
                              color: color,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 26),
          Center(
            child: Text(
              lockDown
                  ? 'Lock offline'
                  : (l == null ? 'Connecting…' : (l ? 'Locked' : 'Unlocked')),
              style: TextStyle(
                  color: color,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              !s.connected
                  ? 'Check your internet connection'
                  : (lockDown
                      ? 'The lock is not responding. Check its power and WiFi.'
                      : (l == false
                          ? 'Tap to lock the door'
                          : 'Tap to unlock the door')),
              style: const TextStyle(color: _muted, fontSize: 14),
            ),
          ),
          const SizedBox(height: 32),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(children: [
              Expanded(
                  child: _Stat(
                      Icons.history_rounded,
                      'Last access',
                      last == null ? '—' : ago(last.time),
                      last == null ? '' : methodLabel(last.method),
                      _mint)),
              const SizedBox(width: 12),
              Expanded(
                  child: _Stat(
                      Icons.gpp_maybe_outlined,
                      'Failed today',
                      '$failedToday',
                      failedToday == 1 ? 'attempt' : 'attempts',
                      failedToday > 0 ? _red : _muted)),
              const SizedBox(width: 12),
              Expanded(
                  child: _Stat(Icons.key_rounded, 'Guest codes', '$active',
                      'active', _amber)),
            ]),
          ),
        ]);
      },
    );
  }
}

class _Stat extends StatelessWidget {
  final IconData icon;
  final String label, value, sub;
  final Color color;
  const _Stat(this.icon, this.label, this.value, this.sub, this.color);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: _card, borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 12),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: _text, fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(sub.isEmpty ? label : sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _muted, fontSize: 12)),
          if (sub.isNotEmpty)
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: color.withAlpha(200),
                    fontSize: 11,
                    fontWeight: FontWeight.w600)),
        ]),
      );
}

// ---------------------------------------------------------------- activity tab
class ActivityTab extends StatelessWidget {
  final LockService svc;
  const ActivityTab({super.key, required this.svc});

  String _day(DateTime t) {
    final now = DateTime.now();
    final d0 = DateTime(now.year, now.month, now.day);
    final d1 = DateTime(t.year, t.month, t.day);
    final diff = d0.difference(d1).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    const m = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    return '${t.day} ${m[t.month - 1]}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: svc,
        builder: (context, _) {
          final items = <Widget>[];
          String? lastDay;
          for (final e in svc.log) {
            final d = _day(e.time);
            if (d != lastDay) {
              lastDay = d;
              items.add(Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
                child: Text(d.toUpperCase(),
                    style: const TextStyle(
                        color: _muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2)),
              ));
            }
            final c = e.success ? _mint : _red;
            items.add(Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: _card, borderRadius: BorderRadius.circular(18)),
                child: Row(children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                        color: c.withAlpha(30),
                        borderRadius: BorderRadius.circular(14)),
                    child: Icon(methodIcon(e.method), color: c),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(methodLabel(e.method),
                              style: const TextStyle(
                                  color: _text,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16)),
                          const SizedBox(height: 2),
                          Text(clock(e.time),
                              style:
                                  const TextStyle(color: _muted, fontSize: 13)),
                        ]),
                  ),
                  Pill(e.success ? 'Granted' : 'Denied', c,
                      icon: e.success
                          ? Icons.check_rounded
                          : Icons.close_rounded),
                ]),
              ),
            ));
          }
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Header('Activity', '${svc.log.length} recent attempts'),
                Expanded(
                  child: svc.log.isEmpty
                      ? const _Empty(Icons.timeline_outlined, 'Nothing yet',
                          'Every unlock attempt will show up here.')
                      : ListView(
                          padding: const EdgeInsets.only(bottom: 24),
                          children: items),
                ),
              ]);
        },
      );
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title, sub;
  const _Empty(this.icon, this.title, this.sub);
  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 88,
            height: 88,
            decoration:
                const BoxDecoration(color: _card, shape: BoxShape.circle),
            child: Icon(icon, color: _muted, size: 38),
          ),
          const SizedBox(height: 18),
          Text(title,
              style: const TextStyle(
                  color: _text, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(sub, style: const TextStyle(color: _muted)),
        ]),
      );
}

// ---------------------------------------------------------------- guest codes
class CodesTab extends StatefulWidget {
  final LockService svc;
  const CodesTab({super.key, required this.svc});
  @override
  State<CodesTab> createState() => _CodesTabState();
}

class _CodesTabState extends State<CodesTab> {
  Timer? _tick;
  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _new() async {
    final minutes = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: _card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                    child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                            color: _muted.withAlpha(90),
                            borderRadius: BorderRadius.circular(4)))),
                const SizedBox(height: 18),
                const Text('New guest code',
                    style: TextStyle(
                        color: _text,
                        fontSize: 22,
                        fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                const Text('How long should it work?',
                    style: TextStyle(color: _muted)),
                const SizedBox(height: 18),
                for (final o in const [
                  (15, '15 minutes', Icons.bolt_rounded),
                  (60, '1 hour', Icons.schedule_rounded),
                  (240, '4 hours', Icons.hourglass_bottom_rounded),
                  (1440, '24 hours', Icons.today_rounded)
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: _cardHi,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => Navigator.pop(context, o.$1),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(children: [
                            Icon(o.$3, color: _mint),
                            const SizedBox(width: 14),
                            Text(o.$2,
                                style: const TextStyle(
                                    color: _text,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600)),
                            const Spacer(),
                            const Icon(Icons.chevron_right, color: _muted),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ]),
        ),
      ),
    );
    if (minutes == null) return;
    final code = widget.svc.createOtp(minutes);
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: _cardHi,
      content: Text('Code $code created and copied',
          style: const TextStyle(color: _text)),
    ));
  }

  String _left(Duration d) {
    if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes % 60} min left';
    if (d.inMinutes >= 1) return '${d.inMinutes} min left';
    return 'under a minute left';
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.svc;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final now = DateTime.now();
        final active = s.otps.entries
            .where((e) => e.value.isAfter(now))
            .toList()
          ..sort((a, b) => a.value.compareTo(b.value));
        return Stack(children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Header(
                'Guest codes',
                active.isEmpty
                    ? 'Temporary access for visitors'
                    : '${active.length} active'),
            Expanded(
              child: active.isEmpty
                  ? const _Empty(Icons.key_outlined, 'No active codes',
                      'Create one to let a guest in for a while.')
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
                      children: [
                          for (final e in active)
                            _CodeCard(
                              code: e.key,
                              left: _left(e.value.difference(now)),
                              progress: (e.value.difference(now).inSeconds /
                                      ((s.otpMinutes[e.key] ?? 60) * 60))
                                  .clamp(0.0, 1.0),
                              onCopy: () async {
                                await Clipboard.setData(
                                    ClipboardData(text: e.key));
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        behavior: SnackBarBehavior.floating,
                                        duration: Duration(seconds: 1),
                                        content: Text('Copied')));
                              },
                              onDelete: () => s.revokeOtp(e.key),
                            ),
                        ]),
            ),
          ]),
          Positioned(
            right: 20,
            bottom: 20,
            child: FloatingActionButton.extended(
              onPressed: s.connected ? _new : null,
              backgroundColor: s.connected ? _mint : _cardHi,
              foregroundColor: const Color(0xFF04231A),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New code',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        ]);
      },
    );
  }
}

class _CodeCard extends StatelessWidget {
  final String code, left;
  final double progress;
  final VoidCallback onCopy, onDelete;
  const _CodeCard(
      {required this.code,
      required this.left,
      required this.progress,
      required this.onCopy,
      required this.onDelete});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 18, 8, 16),
          decoration: BoxDecoration(
              color: _card, borderRadius: BorderRadius.circular(22)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('${code.substring(0, 3)}  ${code.substring(3)}',
                    style: const TextStyle(
                        color: _text,
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 3)),
              ),
              IconButton(
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_rounded, color: _mint)),
              IconButton(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded, color: _red)),
            ]),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: _cardHi,
                    color: progress < 0.2 ? _amber : _mint),
              ),
            ),
            const SizedBox(height: 8),
            Text(left, style: const TextStyle(color: _muted, fontSize: 13)),
          ]),
        ),
      );
}

// ---------------------------------------------------------------- splash
class SplashScreen extends StatefulWidget {
  final Widget next;
  const SplashScreen({super.key, required this.next});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400))
    ..forward();
  Timer? _go;

  @override
  void initState() {
    super.initState();
    _go = Timer(const Duration(milliseconds: 2300), () {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 500),
        pageBuilder: (_, __, ___) => widget.next,
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
      ));
    });
  }

  @override
  void dispose() {
    _go?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pop = CurvedAnimation(parent: _c, curve: Curves.elasticOut);
    final fade = CurvedAnimation(
        parent: _c, curve: const Interval(0.4, 1, curve: Curves.easeOut));
    return Scaffold(
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ScaleTransition(
            scale: pop,
            child: Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _card,
                border: Border.all(color: _mint, width: 3),
                boxShadow: [
                  BoxShadow(
                      color: _mint.withAlpha(70),
                      blurRadius: 60,
                      spreadRadius: 6)
                ],
              ),
              child: const Icon(Icons.lock_rounded, color: _mint, size: 64),
            ),
          ),
          const SizedBox(height: 32),
          FadeTransition(
            opacity: fade,
            child: const Column(children: [
              Text('Smart Lock',
                  style: TextStyle(
                      color: _text,
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5)),
              SizedBox(height: 6),
              Text('Your door, in your pocket',
                  style: TextStyle(color: _muted, fontSize: 15)),
            ]),
          ),
          const SizedBox(height: 48),
          FadeTransition(
            opacity: fade,
            child: const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 3, color: _mint)),
          ),
        ]),
      ),
    );
  }
}
