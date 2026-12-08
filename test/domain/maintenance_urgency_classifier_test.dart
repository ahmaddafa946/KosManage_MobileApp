import 'package:flutter_test/flutter_test.dart';
import 'package:kos_manage_mobile/domain/services/maintenance_urgency_classifier.dart';

void main() {
  final classifier = MaintenanceUrgencyClassifier();

  test('predicts high urgency for severe pipe leak / flooding', () {
    final rec = classifier.recommend(
      title: 'Pipa bocor banjir',
      description: 'Air dari kamar mandi bocor terus dan lantai tergenang banjir.',
    );
    expect(rec.recommendedUrgency, MaintenanceUrgency.high);
    expect(rec.naiveBayesVote.urgency, MaintenanceUrgency.high);
    expect(rec.svmVote.urgency, MaintenanceUrgency.high);
    expect(rec.needsManualReview, isFalse);
  });

  test('predicts medium urgency for room lamp / AC issue', () {
    final rec = classifier.recommend(
      title: 'Lampu kamar mati',
      description: 'Lampu kamar mati gelap perlu ganti bohlam.',
    );
    expect(rec.recommendedUrgency, MaintenanceUrgency.medium);
    expect(rec.needsManualReview, isFalse);
  });

  test('predicts low urgency for minor cosmetic paint peeling', () {
    final rec = classifier.recommend(
      title: 'Cat terkelupas',
      description: 'Cat dinding sedikit terkelupas kusam kosmetik kecil.',
    );
    expect(rec.recommendedUrgency, MaintenanceUrgency.low);
    expect(rec.needsManualReview, isFalse);
  });

  test('empty or unrecognized input flags needsManualReview without guessing', () {
    final empty = classifier.recommend(title: '', description: '   ');
    expect(empty.recommendedUrgency, isNull);
    expect(empty.needsManualReview, isTrue);

    final unknown = classifier.recommend(
      title: 'xyzqwe',
      description: 'qwertyuiop asdfghjkl',
    );
    expect(unknown.recommendedUrgency, isNull);
    expect(unknown.needsManualReview, isTrue);
  });
}
