import 'package:flutter/material.dart';

/// Protects an unsaved form, not a persistent draft. Successful saves pop normally.
class DraftExitGuard extends StatefulWidget {
  const DraftExitGuard({
    super.key,
    required this.dirty,
    required this.busy,
    required this.child,
  });
  final bool dirty;
  final bool busy;
  final Widget child;

  @override
  State<DraftExitGuard> createState() => _DraftExitGuardState();
}

class _DraftExitGuardState extends State<DraftExitGuard> {
  bool _asking = false;

  Future<void> _onPop(bool didPop, Object? result) async {
    if (didPop || _asking || widget.busy || !widget.dirty) {
      return;
    }
    _asking = true;
    try {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Bỏ nội dung chưa lưu?'),
          content: const Text(
            'Thông tin bạn vừa nhập chưa được lưu. Bạn muốn tiếp tục nhập hay thoát?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Tiếp tục nhập'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Bỏ nội dung'),
            ),
          ],
        ),
      );
      if (mounted &&
          discard == true &&
          !widget.busy &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !widget.dirty && !widget.busy,
    onPopInvokedWithResult: _onPop,
    child: widget.child,
  );
}
