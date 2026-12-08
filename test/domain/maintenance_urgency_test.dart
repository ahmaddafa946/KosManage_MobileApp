import 'package:flutter_test/flutter_test.dart';
import 'package:kos_manage_mobile/domain/services/maintenance_urgency_classifier.dart';

void main() {
  const classifier = MaintenanceUrgencyClassifier();

  test('recommends high urgency for electrical fire and shock hazards', () {
    final result = classifier.predict(
      title: 'Stop kontak mengeluarkan percikan api',
      description:
          'Kabel terkelupas, tercium bau terbakar, dan ada risiko korsleting.',
    );

    expect(result.naiveBayesUrgency, 'high');
    expect(result.svmUrgency, 'high');
    expect(result.modelsAgree, isTrue);
    expect(result.needsReview, isFalse);
  });

  test('recommends high urgency for a burst pipe that floods a room', () {
    final result = classifier.predict(
      title: 'Pipa utama pecah',
      description:
          'Air deras membanjiri kamar dan mulai masuk ke area bersama.',
    );

    expect(result.naiveBayesUrgency, 'high');
    expect(result.svmUrgency, 'high');
    expect(result.modelsAgree, isTrue);
  });

  test('recommends low urgency for minor cosmetic damage', () {
    final result = classifier.predict(
      title: 'Cat dinding mengelupas',
      description:
          'Hanya ada noda kecil dan cat terkelupas sedikit, kamar tetap aman digunakan.',
    );

    expect(result.naiveBayesUrgency, 'low');
    expect(result.svmUrgency, 'low');
    expect(result.modelsAgree, isTrue);
    expect(result.needsReview, isFalse);
  });

  test('requests manual review when the report has no useful text', () {
    final result = classifier.predict(title: '  ', description: '');

    expect(result.naiveBayesUrgency, 'medium');
    expect(result.svmUrgency, 'medium');
    expect(result.needsReview, isTrue);
    expect(result.modelsAgree, isTrue);
  });
}
