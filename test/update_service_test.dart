import 'package:flutter_test/flutter_test.dart';
import 'package:knu_schedule/services/update_service.dart';

void main() {
  test('Only higher SemVer releases are considered updates', () {
    expect(UpdateService.compareVersions('v1.10.0', '1.9.9'), greaterThan(0));
    expect(UpdateService.compareVersions('v1.5.0+17', '1.5.0+15'), 0);
    expect(UpdateService.compareVersions('1.5.0', '1.5.1'), lessThan(0));
    expect(UpdateService.compareVersions('1.6.0-rc.2', '1.6.0'), lessThan(0));
  });
}
