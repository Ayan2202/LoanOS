import 'package:flutter_test/flutter_test.dart';
import 'package:lendos_lite/src/loanos_dashboard.dart';

void main() {
  test('Indian currency grouping and integer paise', () {
    expect(loanOsMoney(123456789), '₹12,34,567.89');
    expect(loanOsMoney(1000000), '₹10,000.00');
    expect(loanOsMoney(-5), '-₹0.05');
    expect(loanOsParsePaise('123.4'), 12340);
    expect(loanOsParsePaise('123.45'), 12345);
    expect(loanOsParsePaise('0'), isNull);
    expect(loanOsParsePaise('1.001'), isNull);
    expect(loanOsParsePaise('-1'), isNull);
  });
}
