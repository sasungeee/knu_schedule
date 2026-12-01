import 'package:flutter/material.dart';

import '../services/update_service.dart';

bool _updateInProgress = false;

Future<void> showUpdateAction(BuildContext context) async {
  if (_updateInProgress) return;
  _updateInProgress = true;
  try {
    final update = await updateService.checkForUpdate();
    if (!context.mounted) return;
    if (update == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('У вас остання версія')));
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Доступна версія ${update.version}'),
        content: update.notes.trim().isEmpty
            ? null
            : SingleChildScrollView(child: Text(update.notes.trim())),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Пізніше'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Завантажити'),
          ),
        ],
      ),
    );
    if (accepted == true) await updateService.downloadAndInstall(update);
  } on Exception catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не вдалося перевірити оновлення. $error')),
      );
    }
  } finally {
    _updateInProgress = false;
  }
}
