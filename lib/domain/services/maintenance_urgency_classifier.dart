import 'dart:math' as math;

import 'maintenance_text_features.dart';

/// Curated development examples for urgency classification.
///
/// These are synthetic examples, not labelled tenant reports or a validated
/// production dataset. They must not be used to claim real-world model accuracy.
class MaintenanceUrgencyExample {
  const MaintenanceUrgencyExample(this.urgency, this.text);

  /// One of: high, medium, low.
  final String urgency;
  final String text;
}

const maintenanceUrgencyValues = <String>['high', 'medium', 'low'];

const maintenanceUrgencyTrainingExamples = <MaintenanceUrgencyExample>[
  // High: immediate safety risk or damage that can spread quickly.
  MaintenanceUrgencyExample(
    'high',
    'stop kontak mengeluarkan percikan api dan bau terbakar kabel panas berisiko korsleting',
  ),
  MaintenanceUrgencyExample(
    'high',
    'kabel listrik terkelupas muncul percikan api dan dapat menyetrum penghuni',
  ),
  MaintenanceUrgencyExample(
    'high',
    'panel listrik mengeluarkan asap dan bau hangus dari sumber listrik',
  ),
  MaintenanceUrgencyExample(
    'high',
    'terjadi korsleting listrik dan percikan api dari stop kontak kamar',
  ),
  MaintenanceUrgencyExample(
    'high',
    'pipa utama pecah air deras membanjiri kamar dan area bersama',
  ),
  MaintenanceUrgencyExample(
    'high',
    'saluran pipa besar pecah air meluap dan merendam lantai beberapa kamar',
  ),
  MaintenanceUrgencyExample(
    'high',
    'plafon ambruk material jatuh dan membahayakan penghuni kamar',
  ),
  MaintenanceUrgencyExample(
    'high',
    'toilet meluap air kotor membanjiri kamar mandi dan area kamar',
  ),
  MaintenanceUrgencyExample(
    'high',
    'kabel terbakar dan asap keluar dari instalasi listrik kamar',
  ),
  MaintenanceUrgencyExample(
    'high',
    'lantai kamar tergenang akibat kebocoran besar dari pipa utama',
  ),

  // Medium: affects normal use and should be addressed soon, without an
  // explicit immediate safety or spreading-damage signal in the description.
  MaintenanceUrgencyExample(
    'medium',
    'toilet mampet sehingga kamar mandi tidak dapat digunakan',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'ac bocor meneteskan air ke lantai kamar saat pendingin menyala',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'lampu kamar mati dan ruangan menjadi gelap pada malam hari',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'keran bocor terus menetes tetapi belum menyebabkan genangan air',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'shower rusak dan air tidak keluar dari kamar mandi',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'wifi kos mati total sehingga penghuni tidak dapat mengakses internet',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'pintu kamar macet dan sulit dibuka atau ditutup dengan normal',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'saluran pembuangan tersumbat dan air menggenang di kamar mandi',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'jendela kamar macet dan tidak dapat dibuka untuk sirkulasi udara',
  ),
  MaintenanceUrgencyExample(
    'medium',
    'ac tidak dingin dan udara kamar tetap panas meski menyala',
  ),

  // Low: cosmetic or minor issues that do not prevent safe use of the room.
  MaintenanceUrgencyExample(
    'low',
    'cat dinding mengelupas sedikit dan hanya terdapat noda kecil',
  ),
  MaintenanceUrgencyExample(
    'low',
    'cat dinding pudar pada bagian kecil tetapi kamar tetap aman digunakan',
  ),
  MaintenanceUrgencyExample(
    'low',
    'pegangan lemari longgar namun lemari masih dapat digunakan',
  ),
  MaintenanceUrgencyExample(
    'low',
    'meja memiliki goresan kecil pada permukaan tanpa kerusakan fungsi',
  ),
  MaintenanceUrgencyExample(
    'low',
    'remote ac tidak berfungsi karena baterai habis dan perlu diganti',
  ),
  MaintenanceUrgencyExample(
    'low',
    'tirai jendela sedikit lepas dari pengait tetapi masih dapat digunakan',
  ),
  MaintenanceUrgencyExample(
    'low',
    'wifi lambat sesaat namun koneksi kembali normal setelah beberapa menit',
  ),
  MaintenanceUrgencyExample(
    'low',
    'furnitur memiliki lecet kecil pada permukaan dan tidak mengganggu fungsi',
  ),
  MaintenanceUrgencyExample(
    'low',
    'cat plafon bernoda ringan tanpa kebocoran atau kerusakan struktur',
  ),
  MaintenanceUrgencyExample(
    'low',
    'gagang laci terasa longgar tetapi masih dapat dibuka dan ditutup',
  ),
];

/// Runs two independent text classifiers to recommend maintenance urgency.
///
/// The models only provide a triage hint. They never update the report's
/// persisted priority or status; the owner remains responsible for review.
class MaintenanceUrgencyClassifier {
  const MaintenanceUrgencyClassifier();

  static const double _regularization = 0.01;
  static const int _epochs = 120;
  static const double _minimumReviewMargin = 0.05;
  static const double _minimumNaiveBayesScore = 0.50;

  static final _NaiveBayesModel _naiveBayesModel = _trainNaiveBayes();
  static final _SvmModel _svmModel = _trainSvm();

  MaintenanceUrgencyAssessment predict({
    required String title,
    required String description,
  }) {
    final tokens = tokenizeMaintenanceText('$title $description');
    if (tokens.isEmpty) {
      return const MaintenanceUrgencyAssessment(
        naiveBayesUrgency: 'medium',
        svmUrgency: 'medium',
        naiveBayesScore: 0,
        svmMarginGap: 0,
        needsReview: true,
      );
    }

    final naiveBayes = _predictNaiveBayes(tokens);
    final svm = _predictSvm(tokens);
    final modelsAgree = naiveBayes.urgency == svm.urgency;

    return MaintenanceUrgencyAssessment(
      naiveBayesUrgency: naiveBayes.urgency,
      svmUrgency: svm.urgency,
      naiveBayesScore: naiveBayes.score,
      svmMarginGap: svm.marginGap,
      needsReview: !modelsAgree ||
          naiveBayes.needsReview ||
          svm.needsReview,
    );
  }

  static _NaiveBayesModel _trainNaiveBayes() {
    final vocabulary = <String>{};
    final documentCounts = <String, int>{};
    final tokenCounts = <String, Map<String, int>>{};
    final tokenTotals = <String, int>{};

    for (final example in maintenanceUrgencyTrainingExamples) {
      documentCounts.update(
        example.urgency,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      final categoryCounts =
          tokenCounts.putIfAbsent(example.urgency, () => <String, int>{});
      for (final token in tokenizeMaintenanceText(example.text)) {
        vocabulary.add(token);
        categoryCounts.update(token, (count) => count + 1, ifAbsent: () => 1);
        tokenTotals.update(
          example.urgency,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }

    return _NaiveBayesModel(
      vocabulary: vocabulary,
      documentCounts: documentCounts,
      tokenCounts: tokenCounts,
      tokenTotals: tokenTotals,
    );
  }

  static _NaiveBayesResult _predictNaiveBayes(List<String> tokens) {
    final model = _naiveBayesModel;
    final knownTokens = tokens
        .where(model.vocabulary.contains)
        .toList(growable: false);
    if (knownTokens.isEmpty) {
      return const _NaiveBayesResult(
        urgency: 'medium',
        score: 0,
        needsReview: true,
      );
    }

    final scores = <String, double>{};
    for (final urgency in maintenanceUrgencyValues) {
      final documents = model.documentCounts[urgency] ?? 0;
      final tokenTotal = model.tokenTotals[urgency] ?? 0;
      final counts = model.tokenCounts[urgency] ?? const <String, int>{};
      var score = math.log(
        documents / maintenanceUrgencyTrainingExamples.length,
      );
      for (final token in knownTokens) {
        final probability =
            ((counts[token] ?? 0) + 1) /
            (tokenTotal + model.vocabulary.length);
        score += math.log(probability);
      }
      scores[urgency] = score;
    }

    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final maximum = ranked.first.value;
    final denominator = ranked.fold<double>(
      0,
      (sum, entry) => sum + math.exp(entry.value - maximum),
    );
    final relativeScore = denominator == 0 ? 0 : 1 / denominator;

    return _NaiveBayesResult(
      urgency: ranked.first.key,
      score: relativeScore.clamp(0.0, 1.0).toDouble(),
      needsReview: relativeScore < _minimumNaiveBayesScore,
    );
  }

  static _SvmModel _trainSvm() {
    final tokenizedDocuments = maintenanceUrgencyTrainingExamples
        .map((example) => tokenizeMaintenanceText(example.text))
        .toList(growable: false);

    final documentFrequency = <String, int>{};
    for (final tokens in tokenizedDocuments) {
      for (final token in tokens.toSet()) {
        documentFrequency.update(
          token,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }

    final vocabulary = <String, int>{};
    for (final token in documentFrequency.keys.toList()..sort()) {
      vocabulary[token] = vocabulary.length;
    }

    final documentCount = tokenizedDocuments.length;
    final inverseDocumentFrequency = List<double>.filled(
      vocabulary.length,
      0,
    );
    for (final entry in vocabulary.entries) {
      final frequency = documentFrequency[entry.key] ?? 0;
      inverseDocumentFrequency[entry.value] =
          math.log((documentCount + 1) / (frequency + 1)) + 1;
    }

    final vectors = tokenizedDocuments
        .map((tokens) => _vectorize(
              tokens,
              vocabulary,
              inverseDocumentFrequency,
            ))
        .toList(growable: false);

    final models = <String, List<double>>{};
    for (var categoryIndex = 0;
        categoryIndex < maintenanceUrgencyValues.length;
        categoryIndex++) {
      final urgency = maintenanceUrgencyValues[categoryIndex];
      final weights = List<double>.filled(vocabulary.length, 0);
      final order = List<int>.generate(vectors.length, (index) => index);
      final random = math.Random(720 + categoryIndex);
      var step = 0;

      for (var epoch = 0; epoch < _epochs; epoch++) {
        order.shuffle(random);
        for (final documentIndex in order) {
          step++;
          final label =
              maintenanceUrgencyTrainingExamples[documentIndex].urgency ==
                      urgency
                  ? 1.0
                  : -1.0;
          final learningRate = 1 / (_regularization * step);
          final shrink = 1 - learningRate * _regularization;
          for (var index = 0; index < weights.length; index++) {
            weights[index] *= shrink;
          }

          final vector = vectors[documentIndex];
          if (label * _dot(weights, vector) < 1) {
            for (final feature in vector.entries) {
              weights[feature.key] +=
                  learningRate * label * feature.value;
            }
          }
          _project(weights);
        }
      }
      models[urgency] = weights;
    }

    return _SvmModel(
      vocabulary: vocabulary,
      inverseDocumentFrequency: inverseDocumentFrequency,
      weights: models,
    );
  }

  static _SvmResult _predictSvm(List<String> tokens) {
    final model = _svmModel;
    final vector = _vectorize(
      tokens,
      model.vocabulary,
      model.inverseDocumentFrequency,
    );
    if (vector.isEmpty) {
      return const _SvmResult(
        urgency: 'medium',
        marginGap: 0,
        needsReview: true,
      );
    }

    final scores = model.weights.entries
        .map((entry) => MapEntry(
              entry.key,
              _dot(entry.value, vector),
            ))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final best = scores.first;
    final second = scores.length > 1 ? scores[1].value : 0.0;
    final marginGap = best.value - second;
    return _SvmResult(
      urgency: best.key,
      marginGap: marginGap,
      needsReview: marginGap < _minimumReviewMargin,
    );
  }

  static Map<int, double> _vectorize(
    List<String> tokens,
    Map<String, int> vocabulary,
    List<double> inverseDocumentFrequency,
  ) {
    final counts = <String, int>{};
    for (final token in tokens) {
      if (vocabulary.containsKey(token)) {
        counts.update(token, (count) => count + 1, ifAbsent: () => 1);
      }
    }

    final vector = <int, double>{};
    for (final entry in counts.entries) {
      final index = vocabulary[entry.key]!;
      final termFrequency = 1 + math.log(entry.value.toDouble());
      vector[index] = termFrequency * inverseDocumentFrequency[index];
    }

    final norm = math.sqrt(
      vector.values.fold<double>(0, (sum, value) => sum + value * value),
    );
    if (norm == 0) return const <int, double>{};
    for (final index in vector.keys.toList()) {
      vector[index] = vector[index]! / norm;
    }
    return vector;
  }

  static double _dot(List<double> weights, Map<int, double> vector) {
    var score = 0.0;
    for (final feature in vector.entries) {
      score += weights[feature.key] * feature.value;
    }
    return score;
  }

  static void _project(List<double> weights) {
    final squaredNorm = weights.fold<double>(
      0,
      (sum, value) => sum + value * value,
    );
    final maximumNorm = 1 / math.sqrt(_regularization);
    final norm = math.sqrt(squaredNorm);
    if (norm <= maximumNorm || norm == 0) return;

    final scale = maximumNorm / norm;
    for (var index = 0; index < weights.length; index++) {
      weights[index] *= scale;
    }
  }
}

class MaintenanceUrgencyAssessment {
  const MaintenanceUrgencyAssessment({
    required this.naiveBayesUrgency,
    required this.svmUrgency,
    required this.naiveBayesScore,
    required this.svmMarginGap,
    required this.needsReview,
  });

  final String naiveBayesUrgency;
  final String svmUrgency;

  /// Relative Naive Bayes model score; not a calibrated probability.
  final double naiveBayesScore;

  /// Difference between the two highest SVM decision margins.
  final double svmMarginGap;

  /// True when the text is insufficient, model scores are weak, or models
  /// disagree. The owner should review the report manually in that case.
  final bool needsReview;

  bool get modelsAgree => naiveBayesUrgency == svmUrgency;

  String get recommendedUrgency =>
      modelsAgree ? naiveBayesUrgency : 'manual_review';
}

String maintenanceUrgencyLabel(String urgency) {
  switch (urgency) {
    case 'high':
      return 'Tinggi';
    case 'medium':
      return 'Sedang';
    case 'low':
      return 'Rendah';
    default:
      return 'Perlu ditinjau';
  }
}

class _NaiveBayesModel {
  const _NaiveBayesModel({
    required this.vocabulary,
    required this.documentCounts,
    required this.tokenCounts,
    required this.tokenTotals,
  });

  final Set<String> vocabulary;
  final Map<String, int> documentCounts;
  final Map<String, Map<String, int>> tokenCounts;
  final Map<String, int> tokenTotals;
}

class _NaiveBayesResult {
  const _NaiveBayesResult({
    required this.urgency,
    required this.score,
    required this.needsReview,
  });

  final String urgency;
  final double score;
  final bool needsReview;
}

class _SvmModel {
  const _SvmModel({
    required this.vocabulary,
    required this.inverseDocumentFrequency,
    required this.weights,
  });

  final Map<String, int> vocabulary;
  final List<double> inverseDocumentFrequency;
  final Map<String, List<double>> weights;
}

class _SvmResult {
  const _SvmResult({
    required this.urgency,
    required this.marginGap,
    required this.needsReview,
  });

  final String urgency;
  final double marginGap;
  final bool needsReview;
}
