import 'dart:math' as math;

import 'maintenance_text_features.dart';

enum MaintenanceUrgency {
  high('high', 'Tinggi'),
  medium('medium', 'Sedang'),
  low('low', 'Rendah');

  const MaintenanceUrgency(this.code, this.label);
  final String code;
  final String label;
}

class UrgencyTrainingExample {
  const UrgencyTrainingExample({
    required this.urgency,
    required this.text,
  });

  final MaintenanceUrgency urgency;
  final String text;
}

class UrgencyModelVote {
  const UrgencyModelVote({
    required this.urgency,
    required this.confidence,
  });

  final MaintenanceUrgency? urgency;
  final double confidence;
}

class MaintenanceUrgencyRecommendation {
  const MaintenanceUrgencyRecommendation({
    required this.recommendedUrgency,
    required this.naiveBayesVote,
    required this.svmVote,
    required this.needsManualReview,
    required this.reason,
  });

  final MaintenanceUrgency? recommendedUrgency;
  final UrgencyModelVote naiveBayesVote;
  final UrgencyModelVote svmVote;
  final bool needsManualReview;
  final String reason;
}

/// Starter synthetic training samples for Indonesian boarding-house maintenance urgency.
/// NOTE: This starter corpus is synthetic and MUST NOT be claimed as production accuracy.
const List<UrgencyTrainingExample> starterUrgencyTrainingData = [
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.high,
    text: 'air pipa kamar mandi bocor terus lantai tergenang banjir',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.high,
    text: 'korsleting listrik bau terbakar stop kontak berasap bahaya',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.high,
    text: 'kunci pintu kamar rusak tidak bisa dikunci keamanan darurat',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.high,
    text: 'atap bocor parah air hujan masuk mengenai kasur dan kabel',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.high,
    text: 'saluran air mampet meluap bau menyengat banjir kamar mandi',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.medium,
    text: 'lampu kamar mati gelap perlu ganti bohlam',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.medium,
    text: 'ac kamar tidak dingin kurang freon angin panas',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.medium,
    text: 'wifi internet lambat putus nyambung tidak bisa kerja',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.medium,
    text: 'keran wastafel menetes pelan agak longgar',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.medium,
    text: 'kipas angin berisik berputar lambat',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.low,
    text: 'cat dinding sedikit terkelupas kusam kosmetik kecil',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.low,
    text: 'engsel pintu lemari sedikit berdecit perlu pelumas',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.low,
    text: 'gorden jendela sedikit kotor minta dicuci atau dirapikan',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.low,
    text: 'cat meja belajar tergores ringan tidak mengganggu',
  ),
  UrgencyTrainingExample(
    urgency: MaintenanceUrgency.low,
    text: 'stiker dinding lepas sedikit tampilan kurang rapi',
  ),
];

/// Dual-algorithm (Multinomial Naive Bayes + Linear SVM with TF-IDF) urgency recommender.
/// Advisory only: never mutates database priority or maintenance status automatically.
class MaintenanceUrgencyClassifier {
  MaintenanceUrgencyClassifier({
    List<UrgencyTrainingExample> examples = starterUrgencyTrainingData,
  }) : _examples = examples {
    _fit();
  }

  final List<UrgencyTrainingExample> _examples;
  final Map<MaintenanceUrgency, Map<String, int>> _nbTokenCounts = {};
  final Map<MaintenanceUrgency, int> _nbTotalTokens = {};
  final Map<MaintenanceUrgency, int> _classCounts = {};
  final Set<String> _vocab = {};
  final Map<String, double> _idf = {};
  final Map<MaintenanceUrgency, Map<String, double>> _svmWeights = {};
  final Map<MaintenanceUrgency, double> _svmBias = {};

  void _fit() {
    for (final u in MaintenanceUrgency.values) {
      _nbTokenCounts[u] = {};
      _nbTotalTokens[u] = 0;
      _classCounts[u] = 0;
      _svmWeights[u] = {};
      _svmBias[u] = 0;
    }

    final docTokens = <List<String>>[];
    final df = <String, int>{};

    for (final ex in _examples) {
      final tokens = tokenizeMaintenanceText(ex.text);
      docTokens.add(tokens);
      _classCounts[ex.urgency] = (_classCounts[ex.urgency] ?? 0) + 1;
      for (final tok in tokens.toSet()) {
        df[tok] = (df[tok] ?? 0) + 1;
      }
      for (final tok in tokens) {
        _vocab.add(tok);
        final counts = _nbTokenCounts[ex.urgency]!;
        counts[tok] = (counts[tok] ?? 0) + 1;
        _nbTotalTokens[ex.urgency] = (_nbTotalTokens[ex.urgency] ?? 0) + 1;
      }
    }

    final nDocs = _examples.length.toDouble();
    for (final entry in df.entries) {
      _idf[entry.key] = math.log((1 + nDocs) / (1 + entry.value)) + 1.0;
    }

    // One-vs-rest Linear SVM trained with hinge loss + L2 regularization over TF-IDF vectors
    final vectors = docTokens.map(_toTfIdf).toList();
    const epochs = 40;
    const lr = 0.2;
    const reg = 0.01;

    for (final targetClass in MaintenanceUrgency.values) {
      final weights = _svmWeights[targetClass]!;
      var bias = 0.0;
      for (var epoch = 0; epoch < epochs; epoch++) {
        for (var i = 0; i < _examples.length; i++) {
          final y = _examples[i].urgency == targetClass ? 1.0 : -1.0;
          final x = vectors[i];
          var score = bias;
          for (final e in x.entries) {
            score += (weights[e.key] ?? 0.0) * e.value;
          }
          // L2 weight decay
          for (final key in weights.keys.toList()) {
            weights[key] = weights[key]! * (1.0 - lr * reg);
          }
          if (y * score < 1.0) {
            for (final e in x.entries) {
              weights[e.key] = (weights[e.key] ?? 0.0) + lr * y * e.value;
            }
            bias += lr * y;
          }
        }
      }
      _svmBias[targetClass] = bias;
    }
  }

  Map<String, double> _toTfIdf(List<String> tokens) {
    if (tokens.isEmpty) return const {};
    final tf = <String, int>{};
    for (final tok in tokens) {
      if (_vocab.contains(tok)) {
        tf[tok] = (tf[tok] ?? 0) + 1;
      }
    }
    if (tf.isEmpty) return const {};
    final vec = <String, double>{};
    var normSq = 0.0;
    for (final e in tf.entries) {
      final val = (e.value / tokens.length) * (_idf[e.key] ?? 1.0);
      vec[e.key] = val;
      normSq += val * val;
    }
    final norm = math.sqrt(normSq);
    if (norm > 0) {
      for (final k in vec.keys.toList()) {
        vec[k] = vec[k]! / norm;
      }
    }
    return vec;
  }

  UrgencyModelVote _predictNaiveBayes(List<String> tokens) {
    final known = tokens.where(_vocab.contains).toList();
    if (known.isEmpty) {
      return const UrgencyModelVote(urgency: null, confidence: 0);
    }

    final logScores = <MaintenanceUrgency, double>{};
    final vocabSize = _vocab.length;
    final totalDocs = _examples.length;

    for (final u in MaintenanceUrgency.values) {
      final prior = math.log(((_classCounts[u] ?? 0) + 1) / (totalDocs + 3));
      var sum = prior;
      final counts = _nbTokenCounts[u]!;
      final denom = (_nbTotalTokens[u] ?? 0) + vocabSize;
      for (final tok in known) {
        sum += math.log(((counts[tok] ?? 0) + 1) / denom);
      }
      logScores[u] = sum;
    }

    final maxLog = logScores.values.reduce(math.max);
    final expScores = {
      for (final e in logScores.entries) e.key: math.exp(e.value - maxLog),
    };
    final expSum = expScores.values.reduce((a, b) => a + b);

    MaintenanceUrgency best = MaintenanceUrgency.medium;
    var bestProb = -1.0;
    for (final e in expScores.entries) {
      final prob = e.value / expSum;
      if (prob > bestProb) {
        bestProb = prob;
        best = e.key;
      }
    }
    return UrgencyModelVote(urgency: best, confidence: bestProb);
  }

  UrgencyModelVote _predictSvm(List<String> tokens) {
    final vec = _toTfIdf(tokens);
    if (vec.isEmpty) {
      return const UrgencyModelVote(urgency: null, confidence: 0);
    }

    final rawScores = <MaintenanceUrgency, double>{};
    for (final u in MaintenanceUrgency.values) {
      var s = _svmBias[u] ?? 0.0;
      final w = _svmWeights[u]!;
      for (final e in vec.entries) {
        s += (w[e.key] ?? 0.0) * e.value;
      }
      rawScores[u] = s;
    }

    final maxScore = rawScores.values.reduce(math.max);
    final expScores = {
      for (final e in rawScores.entries) e.key: math.exp(e.value - maxScore),
    };
    final expSum = expScores.values.reduce((a, b) => a + b);

    MaintenanceUrgency best = MaintenanceUrgency.medium;
    var bestProb = -1.0;
    for (final e in expScores.entries) {
      final prob = e.value / expSum;
      if (prob > bestProb) {
        bestProb = prob;
        best = e.key;
      }
    }
    return UrgencyModelVote(urgency: best, confidence: bestProb);
  }

  MaintenanceUrgencyRecommendation recommend({
    required String title,
    required String description,
  }) {
    final combined = '$title $description'.trim();
    final tokens = tokenizeMaintenanceText(combined);
    if (tokens.isEmpty) {
      return const MaintenanceUrgencyRecommendation(
        recommendedUrgency: null,
        naiveBayesVote: UrgencyModelVote(urgency: null, confidence: 0),
        svmVote: UrgencyModelVote(urgency: null, confidence: 0),
        needsManualReview: true,
        reason: 'Judul dan deskripsi kosong; pemeriksaan manual oleh Owner diperlukan.',
      );
    }

    final nb = _predictNaiveBayes(tokens);
    final svm = _predictSvm(tokens);

    if (nb.urgency == null || svm.urgency == null) {
      return MaintenanceUrgencyRecommendation(
        recommendedUrgency: null,
        naiveBayesVote: nb,
        svmVote: svm,
        needsManualReview: true,
        reason: 'Kata kunci tidak cukup dikenali model; pemeriksaan manual oleh Owner diperlukan.',
      );
    }

    if (nb.urgency != svm.urgency) {
      return MaintenanceUrgencyRecommendation(
        recommendedUrgency: null,
        naiveBayesVote: nb,
        svmVote: svm,
        needsManualReview: true,
        reason:
            'Naive Bayes (${nb.urgency!.label}) dan Linear SVM (${svm.urgency!.label}) berbeda pendapat; pemeriksaan manual oleh Owner diperlukan.',
      );
    }

    final avgConfidence = (nb.confidence + svm.confidence) / 2.0;
    if (avgConfidence < 0.45) {
      return MaintenanceUrgencyRecommendation(
        recommendedUrgency: nb.urgency,
        naiveBayesVote: nb,
        svmVote: svm,
        needsManualReview: true,
        reason: 'Tingkat keyakinan model rendah; pemeriksaan manual oleh Owner disarankan.',
      );
    }

    return MaintenanceUrgencyRecommendation(
      recommendedUrgency: nb.urgency,
      naiveBayesVote: nb,
      svmVote: svm,
      needsManualReview: false,
      reason: 'Naive Bayes dan Linear SVM sepakat pada tingkat urgensi ${nb.urgency!.label}.',
    );
  }
}
