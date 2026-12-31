import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:material_ui/material_ui.dart';

class PrivacyGate extends StatefulWidget {
  final Widget child;
  const PrivacyGate({super.key, required this.child});
  @override
  State<PrivacyGate> createState() => _GateState();
}

class _GateState extends State<PrivacyGate> with WidgetsBindingObserver {
  static const settings = MethodChannel('xiaoyao/settings');
  static const documents = MethodChannel('xiaoyao/documents');
  final enabled = ValueNotifier(false);
  bool ready = false, locked = true, busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    enabled.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final value = await settings.invokeMethod<bool>('locked');
      if (!mounted) return;
      if (value == null) throw StateError('missing lock state');
      enabled.value = value;
      setState(() {
        ready = true;
        locked = value;
        error = null;
      });
    } catch (_) {
      if (mounted) setState(() => error = '无法读取应用锁设置，请重试。');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (enabled.value &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused)) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => locked = true);
    }
  }

  Future<void> verify({bool? change, BuildContext? source}) async {
    if (busy || !ready) return;
    setState(() {
      busy = true;
      error = null;
    });
    String? failure;
    try {
      final ok = await documents.invokeMethod<bool>('authenticate');
      if (!mounted) return;
      if (ok != true) {
        failure = '验证已取消';
        return;
      }
      if (change != null) {
        final saved = await settings.invokeMethod<bool>('setLock', change);
        if (!mounted) return;
        if (saved != true) throw StateError('lock not saved');
        enabled.value = change;
      }
      locked = false;
    } on PlatformException catch (e) {
      failure = e.code == 'no_lock' ? '请先在系统设置中设置手机锁屏密码。' : '暂时无法验证，请稍后重试。';
    } catch (_) {
      failure = '操作失败，请重试。';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          error = failure;
        });
        if (!locked && failure != null && source != null && source.mounted) {
          ScaffoldMessenger.of(
            source,
          ).showSnackBar(SnackBar(content: Text(failure)));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (ready)
        ExcludeFocus(
          excluding: locked,
          child: Offstage(offstage: locked, child: widget.child),
        ),
      if (locked)
        Material(
          color: const Color(0xfff1f8f5),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: Column(
                  children: [
                    const CircleAvatar(
                      radius: 40,
                      backgroundColor: Color(0xff08796b),
                      child: Icon(
                        Icons.lock_outline,
                        color: Colors.white,
                        size: 36,
                      ),
                    ),
                    const SizedBox(height: 22),
                    const Text(
                      '小药助手',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(error ?? (ready ? '验证手机锁屏密码后继续' : '正在检查应用锁…')),
                    const SizedBox(height: 24),
                    if (ready || error != null)
                      FilledButton(
                        onPressed: busy
                            ? null
                            : () => ready ? verify() : load(),
                        child: Text(ready ? '解锁' : '重试'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

class LockSetting extends StatelessWidget {
  const LockSetting({super.key});
  @override
  Widget build(BuildContext context) {
    final gate = context.findAncestorStateOfType<_GateState>();
    if (gate == null) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: gate.enabled,
      builder: (context, value, _) => SwitchListTile(
        title: const Text('应用锁'),
        subtitle: const Text('从后台返回时验证身份，开启后限制截图和最近任务预览。'),
        value: value,
        onChanged: (v) => gate.verify(change: v, source: context),
      ),
    );
  }
}
