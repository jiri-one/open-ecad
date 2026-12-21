import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

void main() {
  test('natural order compares whole text and number runs', () {
    final labels = [
      '',
      '-',
      '000',
      '1',
      '1x',
      '2',
      'R',
      'R0',
      'r02',
      'r02.000',
      'R2.2',
      'r2.10',
      'R10',
      'R-',
      'R-1',
      'RA',
      'Ř2',
      'ř10',
      '😀7',
    ];
    for (final (i, a) in labels.indexed) {
      for (final (j, b) in labels.indexed) {
        expect(naturalCompare(a, b).sign, i.compareTo(j), reason: '$a / $b');
      }
    }
    expect(naturalCompare('R002-00x02', 'r2-0X2'), 0);
  });

  test('natural order stays numeric for labels beyond the integer range', () {
    final labels = ['Q9', 'Q10', 'Q${'1' * 64}', 'Q${'9' * 64}'];
    for (var i = 0; i < labels.length; i++) {
      for (var j = 0; j < labels.length; j++) {
        expect(naturalCompare(labels[i], labels[j]).sign, i.compareTo(j));
      }
    }
    expect(naturalCompare('Q${'0' * 40}9', 'Q10'), lessThan(0));
    expect(naturalCompare('Q${'0' * 40}9', 'Q9'), 0);
    expect(naturalCompare('Q${'0' * 40}', 'Q0'), 0);
  });
}
