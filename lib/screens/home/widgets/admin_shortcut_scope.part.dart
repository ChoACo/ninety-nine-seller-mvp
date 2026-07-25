part of '../../home_screen.dart';

class _OpenAdminIntent extends Intent {
  const _OpenAdminIntent();
}

class AdminShortcutScope extends StatelessWidget {
  const AdminShortcutScope({
    super.key,
    required this.onOpenAdmin,
    required this.child,
  });

  final VoidCallback onOpenAdmin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.f12, includeRepeats: false):
            _OpenAdminIntent(),
        SingleActivator(
          LogicalKeyboardKey.keyA,
          control: true,
          shift: true,
          includeRepeats: false,
        ): _OpenAdminIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _OpenAdminIntent: CallbackAction<_OpenAdminIntent>(
            onInvoke: (_) {
              onOpenAdmin();
              return null;
            },
          ),
        },
        child: Focus(autofocus: true, child: child),
      ),
    );
  }
}
