import 'package:langbat/src/repos/study_repository.dart';

class PointService {
  static Future<void> addPoint({
    required int amount,
    required String type,
    required String description,
  }) {
    return StudyRepository().addPointLog(
      amount: amount,
      type: type,
      description: description,
    );
  }

  static Future<int> totalPoints() {
    return StudyRepository().totalPoints();
  }
}
