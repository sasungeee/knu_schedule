import 'package:flutter/material.dart';

import '../models/cabinet.dart';
import '../services/knu_api.dart';

class CabinetScreen extends StatefulWidget {
  const CabinetScreen({super.key, required this.page, required this.api});

  final CabinetPage page;
  final KnuApi api;

  @override
  State<CabinetScreen> createState() => _CabinetScreenState();
}

class _CabinetScreenState extends State<CabinetScreen> {
  CabinetTermData? _data;
  String? _semester;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load(null);
  }

  Future<void> _load(String? semester) async {
    setState(() {
      _semester = semester;
      _error = null;
      _loading = true;
    });
    try {
      var data = await widget.api.getCabinetTerm(
        widget.page,
        semester: semester,
      );
      if (!mounted) return;
      if (semester == null) {
        final current = data.currentSemester(DateTime.now());
        if (current != null && current != data.selectedSemester) {
          setState(() {
            _data = data;
            _semester = current;
          });
          data = await widget.api.getCabinetTerm(
            widget.page,
            semester: current,
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _data = data;
        _semester = data.selectedSemester;
      });
    } on KnuApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(
          () =>
              _error = 'Не вдалося завантажити дані КНУ. Перевірте з’єднання.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final error = _error;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.page.title),
        actions: [
          IconButton(
            tooltip: 'Оновити',
            onPressed: _loading ? null : () => _load(_semester),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (data != null && data.semesters.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: DropdownButtonFormField<String>(
                  key: ValueKey(_semester),
                  initialValue:
                      data.semesters.any((item) => item.id == _semester)
                      ? _semester
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'Семестр',
                    border: OutlineInputBorder(),
                  ),
                  isExpanded: true,
                  items: [
                    for (final semester in data.semesters)
                      DropdownMenuItem(
                        value: semester.id,
                        child: Text(
                          semester.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _loading ? null : (semester) => _load(semester),
                ),
              ),
            if (_loading)
              const LinearProgressIndicator()
            else if (error != null)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(error, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () => _load(_semester),
                          child: const Text('Спробувати ще раз'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (data == null || data.sections.isEmpty)
              const Expanded(
                child: Center(child: Text('Дані за семестр відсутні')),
              )
            else
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: [
                    for (final section in data.sections) ...[
                      if (data.sections.length > 1)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                          child: Text(
                            section.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      if (section.entries.isEmpty)
                        ListTile(
                          title: Text(
                            section.emptyMessage ?? 'Дані за семестр відсутні',
                          ),
                        ),
                      for (final entry in section.entries) _EntryCard(entry),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard(this.entry);

  final CabinetEntry entry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final background = switch (entry.status) {
      CabinetStatus.error => colors.errorContainer,
      CabinetStatus.warning => colors.tertiaryContainer,
      CabinetStatus.info => colors.secondaryContainer,
      _ => null,
    };
    final summary = [
      ?entry.note,
      for (final field in entry.fields)
        if (const {
          'Вид контролю',
          'Оцінка',
          'Дата складання',
        }.contains(field.label))
          field.value,
    ].join(' · ');
    final title = Text(entry.title);
    final subtitle = summary.isEmpty ? null : Text(summary);
    return Card(
      color: background,
      clipBehavior: Clip.antiAlias,
      child: entry.fields.isEmpty
          ? ListTile(title: title, subtitle: subtitle)
          : ExpansionTile(
              title: title,
              subtitle: subtitle,
              children: [
                for (final field in entry.fields)
                  ListTile(
                    dense: true,
                    title: Text(field.label),
                    subtitle: Text(field.value),
                  ),
              ],
            ),
    );
  }
}
