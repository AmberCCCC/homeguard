// Runs every request on a primary AI backend and, when that fails (e.g.
// every Gemini model busy on the free tier), on a backup backend instead
// -- so an inspection only fails when both are unavailable. The result
// records which engine actually answered (lastSource).

import 'dart:typed_data';

import 'ai_vision_service.dart';

class FallbackVisionService implements AIVisionService {
  final AIVisionService primary;
  final AIVisionService backup;

  FallbackVisionService(this.primary, this.backup);

  @override
  String get engineId => primary.engineId;

  @override
  String lastSource = 'offline-demo';

  @override
  String? lastModel;

  @override
  String? lastFailure;

  /// Why the primary engine failed on the last request, when the backup
  /// had to answer instead (null when the primary answered).
  String? primaryFailure;

  @override
  Future<List<DetectedHazard>> analyseRoomImage({
    required String roomType,
    required Uint8List imageBytes,
  }) async {
    final first = await primary.analyseRoomImage(roomType: roomType, imageBytes: imageBytes);
    if (primary.lastSource != 'offline-demo') {
      lastSource = primary.lastSource;
      lastModel = primary.lastModel;
      lastFailure = null;
      primaryFailure = null;
      return first;
    }
    primaryFailure = primary.lastFailure;
    final second = await backup.analyseRoomImage(roomType: roomType, imageBytes: imageBytes);
    lastSource = backup.lastSource;
    lastModel = backup.lastModel;
    if (backup.lastSource != 'offline-demo') {
      lastFailure = null;
      return second;
    }
    lastFailure = '${aiEngineName(primary.engineId)}: ${primary.lastFailure ?? 'failed'} '
        '| backup ${aiEngineName(backup.engineId)}: ${backup.lastFailure ?? 'failed'}';
    return second;
  }

  @override
  Future<RoomLayoutResult> analyseRoomLayout({
    required String roomType,
    required Uint8List imageBytes,
  }) async {
    // The engines fall back to the offline layout themselves; a failure
    // shows up as lastFailure being set.
    final first = await primary.analyseRoomLayout(roomType: roomType, imageBytes: imageBytes);
    if (first.aiDetected) return first;
    final second = await backup.analyseRoomLayout(roomType: roomType, imageBytes: imageBytes);
    if (second.aiDetected) return second;
    return second.withFailure('${aiEngineName(primary.engineId)}: ${first.failure ?? 'failed'} '
        '| backup ${aiEngineName(backup.engineId)}: ${second.failure ?? 'failed'}');
  }

  @override
  Future<NameplateResult> analyseApplianceNameplate({required Uint8List imageBytes}) async {
    final first = await primary.analyseApplianceNameplate(imageBytes: imageBytes);
    if (primary.lastFailure == null) return first;
    return backup.analyseApplianceNameplate(imageBytes: imageBytes);
  }
}
