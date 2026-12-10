import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:menwaal/core/text/persian_digits.dart';
import 'package:menwaal/features/habits/habits_controller.dart';

Future<void> showLoopImport(BuildContext context, HabitsController controller) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _LoopImportDialog(controller: controller),
  );
}

class _LoopImportDialog extends StatefulWidget {
  const _LoopImportDialog({required this.controller});

  final HabitsController controller;

  @override
  State<_LoopImportDialog> createState() => _LoopImportDialogState();
}

class _LoopImportDialogState extends State<_LoopImportDialog> {
  static const _maxBytes = 512 * 1024;
  XFile? _file;
  bool _busy = false;
  String? _error;

  Future<void> _choose() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'ZIP',
            extensions: ['zip'],
            mimeTypes: ['application/zip', 'application/x-zip-compressed'],
          ),
        ],
      );
      if (!mounted || file == null) return;
      if (await file.length() > _maxBytes) {
        if (mounted) {
          setState(() => _error = 'حداکثر اندازهٔ فایل ۵۱۲ کیلوبایت است.');
        }
        return;
      }
      if (mounted) setState(() => _file = file);
    } catch (_) {
      if (mounted) setState(() => _error = 'انتخاب فایل ممکن نشد.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final file = _file;
    if (_busy || file == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > _maxBytes) {
        setState(() => _error = 'حداکثر اندازهٔ فایل ۵۱۲ کیلوبایت است.');
        return;
      }
      final result = await widget.controller.importLoop(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            persianDigits(
              '${result.entries} ثبت تازه برای ${result.habits} عادت وارد شد.',
            ),
          ),
        ),
      );
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      scrollable: true,
      title: const Text('ورود تاریخچه از Loop'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'در Loop گزینهٔ Export as CSV را بزنید و فایل ZIP خروجی را انتخاب کنید. ثبت‌های قبلی منوال حفظ می‌شوند.',
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _busy ? null : _choose,
            child: Text(_file?.name ?? 'انتخاب فایل ZIP'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error case final error?)
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('انصراف'),
        ),
        FilledButton(
          onPressed: _busy || _file == null ? null : _import,
          child: const Text('وارد کردن'),
        ),
      ],
    ),
  );
}
