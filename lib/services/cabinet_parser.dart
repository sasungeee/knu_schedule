part of 'knu_api.dart';

CabinetTermData _parseCabinetTerm(
  CabinetPage page,
  Document document,
  String? requestedSemester,
) {
  final select = document.querySelector('select[name="${page.semesterField}"]');
  if (select == null) {
    throw const KnuApiException('Сайт КНУ не повернув список семестрів');
  }
  final options = select.querySelectorAll('option[value]');
  final semesters = <CabinetSemester>[
    for (final option in options)
      if (option.attributes['value']!.isNotEmpty &&
          !option.attributes.containsKey('disabled'))
        (id: option.attributes['value']!, label: _cabinetText(option)),
  ];
  final selected = options
      .where((option) => option.attributes.containsKey('selected'))
      .firstOrNull
      ?.attributes['value'];
  final grids = document.querySelectorAll('.grid-view');
  if (grids.isEmpty && semesters.isNotEmpty) {
    throw const KnuApiException('Сайт КНУ не повернув дані семестру');
  }
  final sections = <CabinetSection>[
    for (final grid in grids)
      if (grid.querySelector('table') case final table?)
        _parseCabinetSection(page, grid, table),
  ];
  return CabinetTermData(
    semesters,
    _nonempty(selected) ?? requestedSemester,
    sections,
  );
}

CabinetSection _parseCabinetSection(
  CabinetPage page,
  Element grid,
  Element table,
) {
  Element? card = grid.parent;
  while (card != null && !card.classes.contains('card')) {
    card = card.parent;
  }
  final title =
      _nonempty(_cabinetText(card?.querySelector('.card-header'))) ??
      page.title;
  final columns = table
      .querySelectorAll('thead tr:first-child th')
      .map(_cabinetText)
      .toList();
  final subjectIndex = columns.indexWhere(
    (label) => label.toLowerCase().contains('дисципліна'),
  );
  if (subjectIndex < 0) {
    throw const KnuApiException('Сайт КНУ змінив формат таблиці семестру');
  }
  String? emptyMessage;
  final entries = <CabinetEntry>[];
  for (final row in table.querySelectorAll('tbody tr')) {
    final cells = row.children
        .where((element) => element.localName == 'td')
        .toList();
    if (cells.length == 1) {
      emptyMessage = _nonempty(_cabinetText(cells.single));
      continue;
    }
    if (cells.length <= subjectIndex) continue;
    final subject = _cabinetText(cells[subjectIndex]);
    if (subject.isEmpty) continue;

    final fields = <CabinetField>[];
    for (
      var index = 0;
      index < columns.length && index < cells.length;
      index++
    ) {
      final label = columns[index];
      if (index == subjectIndex || label.isEmpty || label == '#') continue;
      final cell = cells[index];
      final annotation = cell
          .querySelector('[data-content]')
          ?.attributes['data-content'];
      final value = annotation == null
          ? _cabinetText(cell)
          : _cabinetText(html_parser.parseFragment(annotation));
      if (value.isNotEmpty && value != '—' && value != '-') {
        fields.add((label: label, value: value));
      }
    }

    final styles = [...row.classes, ...cells.expand((cell) => cell.classes)];
    final status = page == CabinetPage.examSession
        ? styles.contains('table-danger')
              ? CabinetStatus.error
              : styles.contains('table-warning')
              ? CabinetStatus.warning
              : null
        : styles.contains('table-info')
        ? CabinetStatus.info
        : styles.contains('table-warning')
        ? CabinetStatus.warning
        : null;
    final note = switch ((page, status)) {
      (CabinetPage.examSession, CabinetStatus.error) => 'Не складено',
      (CabinetPage.examSession, CabinetStatus.warning) =>
        'Відомість не проставлена',
      (CabinetPage.individualPlan, CabinetStatus.info) =>
        'Дисципліна за вибором',
      (CabinetPage.individualPlan, CabinetStatus.warning) => 'Факультатив',
      _ => null,
    };
    entries.add(CabinetEntry(subject, fields, status: status, note: note));
  }
  return CabinetSection(title, entries, emptyMessage: emptyMessage);
}

RegistrationResult _parseRegistrationResult(Document document) {
  for (final alert in document.querySelectorAll('.alert, [role="alert"]')) {
    final cleaned = alert.clone(true)
      ..querySelectorAll('button, .close, .btn-close')
          .forEach((e) => e.remove());
    final status = switch (alert.classes) {
      final classes when classes.contains('alert-success') =>
        CabinetStatus.success,
      final classes when classes.contains('alert-danger') =>
        CabinetStatus.error,
      final classes when classes.contains('alert-warning') =>
        CabinetStatus.warning,
      _ => CabinetStatus.info,
    };
    final message = _cabinetText(cleaned);
    if (message.isNotEmpty) return (status: status, message: message);
  }
  final error = document.querySelector(
    '#register-form .invalid-feedback, #register-form .help-block',
  );
  final message = _nonempty(_cabinetText(error));
  if (message != null) return (status: CabinetStatus.error, message: message);
  return (
    status: CabinetStatus.warning,
    message: 'Сайт КНУ не надіслав підтвердження реєстрації.',
  );
}

String _cabinetText(Node? node) {
  if (node == null) return '';
  return (node.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
}

String? _nonempty(String? value) =>
    value == null || value.isEmpty ? null : value;
