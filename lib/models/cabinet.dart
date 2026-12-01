enum CabinetPage {
  individualPlan(
    'Індивідуальний план',
    '/self/individual-plan',
    'IndividualPlanForm[semester]',
  ),
  examSession(
    'Екзаменаційна сесія',
    '/self/exam-session',
    'ExamSessionForm[semester]',
  );

  const CabinetPage(this.title, this.path, this.semesterField);

  final String title;
  final String path;
  final String semesterField;
}

typedef CabinetSemester = ({String id, String label});
typedef CabinetField = ({String label, String value});

enum CabinetStatus { success, warning, error, info }

class CabinetEntry {
  const CabinetEntry(this.title, this.fields, {this.status, this.note});

  final String title;
  final List<CabinetField> fields;
  final CabinetStatus? status;
  final String? note;
}

class CabinetSection {
  const CabinetSection(this.title, this.entries, {this.emptyMessage});

  final String title;
  final List<CabinetEntry> entries;
  final String? emptyMessage;
}

class CabinetTermData {
  const CabinetTermData(this.semesters, this.selectedSemester, this.sections);

  final List<CabinetSemester> semesters;
  final String? selectedSemester;
  final List<CabinetSection> sections;

  String? currentSemester(DateTime now) {
    final year = now.month >= 9 ? now.year : now.year - 1;
    final season = now.month >= 9 || now.month == 1 ? 'Осінній' : 'Весняний';
    return semesters
        .where(
          (semester) =>
              semester.label.contains('$year/${year + 1}') &&
              semester.label.contains(season),
        )
        .firstOrNull
        ?.id;
  }
}

typedef RegistrationResult = ({CabinetStatus status, String message});
