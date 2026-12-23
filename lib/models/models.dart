// Data models for Home Safety Inspection System.
//
// These mirror the Entity Relationship Diagram (Section 4.5 of the FYP1
// report): User, FamilyGroup, FamilyGroupMember, FloorPlan, Room,
// EscapePlan, Inspection, Hazard, SafetyScore, Appliance, Reminder, Alert.
//
// Every entity exposes toJson()/fromJson() so FirestoreService
// (lib/services/firestore_service.dart) can read/write it as a Firestore
// document with no extra mapping layer. Household-scoped entities also
// carry a denormalised [householdId] field -- not part of the logical
// ERD, but a standard NoSQL/Firestore practice that lets every collection
// be queried directly (`where('householdId', isEqualTo: ...)`) instead of
// joining through FloorPlan/Inspection/Appliance, matching the "NoSQL
// Database" role Cloud Firestore plays in Section 4.4. This is what lets
// a Homeowner and the Family Members they invite share one household's
// Safety Score, inspections, appliances and alerts (Section 1.3, Scope).
//
// Photos (inspection photos, appliance nameplates, floor-plan room
// photos) are stored as base64 strings directly on their document rather
// than in Cloud Storage, since Cloud Storage now requires the paid Blaze
// billing plan -- Firestore's free Spark tier covers everything this app
// needs. Each document stays well under Firestore's 1 MiB limit because
// images are resized/compressed at capture time (see ImagePickerBox and
// the floor-plan photo picker), and a multi-room floor plan's photos are
// spread across each Room's own document (Room.photoBase64) instead of
// being bundled as a list on one FloorPlan document.

/// Role of a registered user, per Use Case 4.3.1 / 4.3.15.
enum UserRole { homeowner, familyMember }

/// Severity levels used by the Rule-Based Safety Scoring Engine (2.3.5).
enum HazardSeverity { low, moderate, high, critical }

extension HazardSeverityX on HazardSeverity {
  String get label => switch (this) {
        HazardSeverity.low => 'Low',
        HazardSeverity.moderate => 'Moderate',
        HazardSeverity.high => 'High',
        HazardSeverity.critical => 'Critical',
      };

  /// Points deducted from the household Safety Score for one occurrence.
  int get scoreDeduction => switch (this) {
        HazardSeverity.low => 4,
        HazardSeverity.moderate => 9,
        HazardSeverity.high => 16,
        HazardSeverity.critical => 26,
      };
}

HazardSeverity hazardSeverityFromString(String value) =>
    HazardSeverity.values.firstWhere(
      (e) => e.name == value,
      orElse: () => HazardSeverity.moderate,
    );

enum ReminderStatus { upcoming, dueSoon, overdue, done }

ReminderStatus reminderStatusFromString(String value) =>
    ReminderStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ReminderStatus.upcoming,
    );

/// -------------------- User --------------------
/// Credentials (email + password) are managed entirely by Firebase
/// Authentication (Section 2.3.2) and are never stored in this document;
/// [userId] is the Firebase Auth UID, and this Firestore document only
/// holds the profile fields the rest of the app needs to display.
class HgUser {
  final String userId;
  String name;
  String email;
  UserRole role;

  /// The household this user belongs to. For a Homeowner this equals
  /// [userId]; for an invited Family Member it equals the owning
  /// Homeowner's userId (see FamilyGroup.ownerId).
  String householdId;
  final DateTime createdAt;

  HgUser({
    required this.userId,
    required this.name,
    required this.email,
    required this.role,
    required this.householdId,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'name': name,
        'email': email,
        'role': role.name,
        'householdId': householdId,
        'createdAt': createdAt.toIso8601String(),
      };

  factory HgUser.fromJson(Map<String, dynamic> j) => HgUser(
        userId: j['userId'] as String,
        name: j['name'] as String,
        email: j['email'] as String,
        role: UserRole.values.firstWhere((e) => e.name == j['role'],
            orElse: () => UserRole.homeowner),
        householdId: j['householdId'] as String,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// -------------------- FamilyGroup / FamilyGroupMember --------------------
class FamilyGroup {
  final String groupId;
  final String ownerId;

  FamilyGroup({required this.groupId, required this.ownerId});

  Map<String, dynamic> toJson() => {'groupId': groupId, 'ownerId': ownerId};

  factory FamilyGroup.fromJson(Map<String, dynamic> j) => FamilyGroup(
        groupId: j['groupId'] as String,
        ownerId: j['ownerId'] as String,
      );
}

class FamilyGroupMember {
  final String memberId;
  final String groupId;
  String? userId; // null while invitation is pending
  String invitedName;
  String invitedEmail;
  final DateTime joinedAt;
  bool isPending;

  /// Who sent the invitation, stored on it so the invited person can see
  /// it without reading the owner's private profile.
  final String? invitedByName;
  final String? invitedByEmail;

  /// Set by the owner: false = can view only, true = can also edit the
  /// household (inspections, appliances, floor plan). Only the owner ever
  /// manages the Family Group itself.
  bool canEdit;

  FamilyGroupMember({
    required this.memberId,
    required this.groupId,
    this.userId,
    required this.invitedName,
    required this.invitedEmail,
    DateTime? joinedAt,
    this.isPending = false,
    this.invitedByName,
    this.invitedByEmail,
    this.canEdit = false,
  }) : joinedAt = joinedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'memberId': memberId,
        'groupId': groupId,
        'userId': userId,
        'invitedName': invitedName,
        'invitedEmail': invitedEmail,
        'joinedAt': joinedAt.toIso8601String(),
        'isPending': isPending,
        'invitedByName': ?invitedByName,
        'invitedByEmail': ?invitedByEmail,
        'canEdit': canEdit,
      };

  factory FamilyGroupMember.fromJson(Map<String, dynamic> j) =>
      FamilyGroupMember(
        memberId: j['memberId'] as String,
        groupId: j['groupId'] as String,
        userId: j['userId'] as String?,
        invitedName: j['invitedName'] as String? ?? '',
        invitedEmail: j['invitedEmail'] as String? ?? '',
        joinedAt: DateTime.tryParse(j['joinedAt'] as String? ?? '') ??
            DateTime.now(),
        isPending: j['isPending'] as bool? ?? false,
        invitedByName: j['invitedByName'] as String?,
        invitedByEmail: j['invitedByEmail'] as String?,
        canEdit: j['canEdit'] as bool? ?? false,
      );
}

/// -------------------- FloorPlan / Room / EscapePlan --------------------
/// A doorway on one of Room [roomAId]'s four walls (or between that room
/// and a neighbour, when [roomBId] is set), editable on the Floor Plan
/// Editor (Use Case 4.3.9). Stored as a list on its FloorPlan document
/// rather than a separate collection -- a plan has only a handful of
/// doors, so this stays well inside Firestore's 1 MiB document limit and
/// needs no new security rule (it's covered by the existing floorPlans
/// rule).
///
/// Position is [side] + [t] (how far along that side, 0..1) rather than
/// a raw canvas x/y, so the door is always derived from roomA's CURRENT
/// position/size and stays glued to the wall when the room is dragged or
/// resized -- an earlier version stored an absolute x/y that froze at
/// generation time and visibly drifted off the wall the moment the room
/// moved.
class Door {
  final String doorId;
  String roomAId;
  String? roomBId;
  String side; // 'left' | 'right' | 'top' | 'bottom', relative to roomA
  double t;

  Door({
    required this.doorId,
    required this.roomAId,
    this.roomBId,
    this.side = 'left',
    this.t = 0.5,
  });

  /// True for a door in a wall running vertically (rooms side by side);
  /// false for a horizontal wall (rooms stacked above/below). Decides
  /// which way the door-swing symbol is drawn.
  bool get vertical => side == 'left' || side == 'right';

  Map<String, dynamic> toJson() => {
        'doorId': doorId,
        'roomAId': roomAId,
        'roomBId': roomBId,
        'side': side,
        't': t,
      };

  factory Door.fromJson(Map<String, dynamic> j) => Door(
        doorId: j['doorId'] as String,
        roomAId: j['roomAId'] as String,
        roomBId: j['roomBId'] as String?,
        side: j['side'] as String? ?? 'left',
        t: (j['t'] as num?)?.toDouble() ?? 0.5,
      );
}

class FloorPlan {
  final String planId;
  final String householdId;
  String status; // draft | generated | edited
  String? exitRoomId;
  List<Door> doors;
  final DateTime createdAt;
  DateTime updatedAt;

  FloorPlan({
    required this.planId,
    required this.householdId,
    this.status = 'generated',
    this.exitRoomId,
    List<Door>? doors,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : doors = doors ?? [],
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'planId': planId,
        'householdId': householdId,
        'status': status,
        'exitRoomId': exitRoomId,
        'doors': doors.map((d) => d.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory FloorPlan.fromJson(Map<String, dynamic> j) => FloorPlan(
        planId: j['planId'] as String,
        householdId: j['householdId'] as String,
        status: j['status'] as String? ?? 'generated',
        exitRoomId: j['exitRoomId'] as String?,
        doors: (j['doors'] as List? ?? [])
            .map((d) => Door.fromJson(Map<String, dynamic>.from(d as Map)))
            .toList(),
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
            DateTime.now(),
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// A piece of furniture placed within a Room on the Floor Plan Editor
/// (Use Case 4.3.9). [icon] is a furniture type key into
/// kFurnitureCatalog (lib/services/furniture_catalog.dart), e.g.
/// 'bed-1600' or 'stove' -- older plans saved short keys like 'bed',
/// which the catalog still resolves through its alias table.
///
/// [relX]/[relY] are the item's centre as a fraction of the room's
/// width/height. [widthM]/[depthM] are its real footprint in metres
/// (null = the catalog default for that type), and [rotation] is which
/// wall its back faces, in degrees clockwise on the plan: 0 = back to
/// the top wall, 90 = right, 180 = bottom, 270 = left. Real dimensions
/// are what let the 2D plan and the 3D view draw it to scale.
class FurniturePlacement {
  final String furnitureId;
  String icon;
  double relX;
  double relY;
  double size;
  double? widthM;
  double? depthM;
  int rotation;

  /// Height (metres) and height of its underside above the floor, when
  /// known -- e.g. from the AI's reading of the photo. Null = catalog
  /// default; elevation > 0 for wall cabinets, cooker hoods, wall TVs.
  double? heightM;
  double? elevationM;

  /// What the AI called it ("Washing machine", "Rice cooker"), shown for
  /// items without a catalog symbol of their own.
  String? label;

  /// Where the AI saw it in the room photo: [x0, y0, x1, y1] as fractions
  /// of the photo. Null for items not detected from the photo.
  List<double>? imageBox;

  FurniturePlacement({
    required this.furnitureId,
    required this.icon,
    required this.relX,
    required this.relY,
    this.size = 22,
    this.widthM,
    this.depthM,
    this.rotation = 0,
    this.heightM,
    this.elevationM,
    this.label,
    this.imageBox,
  });

  /// True when this item came from AI detection on the room photo.
  bool get detected => imageBox != null;

  Map<String, dynamic> toJson() => {
        'furnitureId': furnitureId,
        'icon': icon,
        'relX': relX,
        'relY': relY,
        'size': size,
        'widthM': widthM,
        'depthM': depthM,
        'rotation': rotation,
        'heightM': heightM,
        'elevationM': elevationM,
        'label': label,
        'imageBox': imageBox,
      };

  factory FurniturePlacement.fromJson(Map<String, dynamic> j) =>
      FurniturePlacement(
        furnitureId: j['furnitureId'] as String,
        icon: j['icon'] as String,
        relX: (j['relX'] as num).toDouble(),
        relY: (j['relY'] as num).toDouble(),
        size: (j['size'] as num?)?.toDouble() ?? 22,
        widthM: (j['widthM'] as num?)?.toDouble(),
        depthM: (j['depthM'] as num?)?.toDouble(),
        rotation: ((j['rotation'] as num?)?.toInt() ?? 0) % 360,
        heightM: (j['heightM'] as num?)?.toDouble(),
        elevationM: (j['elevationM'] as num?)?.toDouble(),
        label: j['label'] as String?,
        imageBox: (j['imageBox'] as List?)?.length == 4
            ? (j['imageBox'] as List).map((v) => (v as num).toDouble()).toList()
            : null,
      );
}

class Room {
  final String roomId;
  final String planId;
  final String householdId;
  String roomType;
  double width;
  double height;
  double x;
  double y;

  /// Base64-encoded source photo this room was generated from (Use Case
  /// 4.3.8), stored per-room rather than as a list on FloorPlan so a
  /// multi-room plan never risks exceeding Firestore's 1 MiB per-document
  /// limit -- see the note at the top of this file.
  String? photoBase64;

  /// Furniture glyphs placed in this room, editable on the Floor Plan
  /// Editor (Use Case 4.3.9). Seeded from a per-room-type template when
  /// the room is generated, then freely added/moved/removed.
  List<FurniturePlacement> furniture;

  /// How this room's furniture was produced: 'ai' (detected in the room
  /// photo), 'template' (standard layout for the room type), or null for
  /// rooms added by hand / saved by earlier versions.
  String? furnitureSource;

  /// Why the AI couldn't analyse the photo, when furnitureSource is
  /// 'template' because of a failure.
  String? layoutFailure;

  Room({
    required this.roomId,
    required this.planId,
    required this.householdId,
    required this.roomType,
    required this.width,
    required this.height,
    required this.x,
    required this.y,
    this.photoBase64,
    List<FurniturePlacement>? furniture,
    this.furnitureSource,
    this.layoutFailure,
  }) : furniture = furniture ?? [];

  double get centerX => x + width / 2;
  double get centerY => y + height / 2;

  Map<String, dynamic> toJson() => {
        'roomId': roomId,
        'planId': planId,
        'householdId': householdId,
        'roomType': roomType,
        'width': width,
        'height': height,
        'x': x,
        'y': y,
        'photoBase64': photoBase64,
        'furniture': furniture.map((f) => f.toJson()).toList(),
        'furnitureSource': furnitureSource,
        'layoutFailure': layoutFailure,
      };

  factory Room.fromJson(Map<String, dynamic> j) => Room(
        roomId: j['roomId'] as String,
        planId: j['planId'] as String,
        householdId: j['householdId'] as String? ?? '',
        roomType: j['roomType'] as String,
        width: (j['width'] as num).toDouble(),
        height: (j['height'] as num).toDouble(),
        x: (j['x'] as num).toDouble(),
        y: (j['y'] as num).toDouble(),
        photoBase64: j['photoBase64'] as String?,
        furniture: (j['furniture'] as List? ?? [])
            .map((f) =>
                FurniturePlacement.fromJson(Map<String, dynamic>.from(f as Map)))
            .toList(),
        furnitureSource: j['furnitureSource'] as String?,
        layoutFailure: j['layoutFailure'] as String?,
      );
}

class EscapePlan {
  final String escapePlanId;
  final String planId;
  final String householdId;
  List<String> routeRoomIds; // ordered room ids forming the route
  bool generatedByAi;
  final DateTime createdAt;

  EscapePlan({
    required this.escapePlanId,
    required this.planId,
    required this.householdId,
    required this.routeRoomIds,
    this.generatedByAi = true,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'escapePlanId': escapePlanId,
        'planId': planId,
        'householdId': householdId,
        'routeRoomIds': routeRoomIds,
        'generatedByAi': generatedByAi,
        'createdAt': createdAt.toIso8601String(),
      };

  factory EscapePlan.fromJson(Map<String, dynamic> j) => EscapePlan(
        escapePlanId: j['escapePlanId'] as String,
        planId: j['planId'] as String,
        householdId: j['householdId'] as String? ?? '',
        routeRoomIds: (j['routeRoomIds'] as List? ?? []).cast<String>(),
        generatedByAi: j['generatedByAi'] as bool? ?? true,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

/// -------------------- Inspection / Hazard / SafetyScore --------------------
class Inspection {
  final String inspectionId;
  final String householdId;
  final String createdByUserId;
  String roomLabel;
  String? roomId; // optional link to a floor-plan Room

  /// Base64-encoded inspection photograph, stored directly on the
  /// document (Cloud Firestore, Section 2.3.2) rather than in Cloud
  /// Storage -- see the note at the top of this file. Images are
  /// compressed/resized at capture time (ImagePickerBox) to stay well
  /// under Firestore's 1 MiB per-document limit.
  String imageBase64;
  final DateTime date;

  /// Which AI engine produced this inspection's hazards: 'claude' (live
  /// Claude Vision, which also locates each hazard on the photo) or
  /// 'offline-demo' (the simulated engine, which can't see the photo).
  /// Null for inspections saved before this was recorded.
  String? analysedBy;

  /// The exact AI model that answered (e.g. 'gemini-3.5-flash-lite'), so
  /// a result from a smaller backup model can be told apart and
  /// re-analysed later. Null for the offline engine and older inspections.
  String? analysedModel;

  Inspection({
    required this.inspectionId,
    required this.householdId,
    required this.createdByUserId,
    required this.roomLabel,
    this.roomId,
    required this.imageBase64,
    DateTime? date,
    this.analysedBy,
    this.analysedModel,
  }) : date = date ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'inspectionId': inspectionId,
        'householdId': householdId,
        'createdByUserId': createdByUserId,
        'roomLabel': roomLabel,
        'roomId': roomId,
        'imageBase64': imageBase64,
        'date': date.toIso8601String(),
        'analysedBy': analysedBy,
        'analysedModel': analysedModel,
      };

  factory Inspection.fromJson(Map<String, dynamic> j) => Inspection(
        inspectionId: j['inspectionId'] as String,
        householdId: j['householdId'] as String,
        createdByUserId: j['createdByUserId'] as String? ?? '',
        roomLabel: j['roomLabel'] as String,
        roomId: j['roomId'] as String?,
        imageBase64: j['imageBase64'] as String? ?? '',
        date: DateTime.tryParse(j['date'] as String? ?? '') ?? DateTime.now(),
        analysedBy: j['analysedBy'] as String?,
        analysedModel: j['analysedModel'] as String?,
      );
}

class Hazard {
  final String hazardId;
  final String inspectionId;
  final String householdId;
  String? roomId;
  String type;
  HazardSeverity severity;
  String description;
  String recommendation;

  /// Relative position (0..1) within the room, used to draw a marker on
  /// the floor plan (Use Case 4.3.12). Only used directly when
  /// [manuallyPlaced] is set or no [anchor] object can be found in the
  /// room -- otherwise the marker is positioned live next to its anchor
  /// (see FloorPlanService.resolveHazardPositions).
  double relX;
  double relY;

  /// What the hazard is next to, as reported by the AI Safety Inspector
  /// (e.g. 'stove', 'sink', 'bed', 'door', 'ceiling'). Lets the floor
  /// plan pin the marker on the actual object instead of a guessed spot,
  /// and keeps it there when that furniture is moved or rotated.
  String? anchor;

  /// True once the homeowner has dragged the marker themselves, which
  /// then takes priority over the anchor-based position.
  bool manuallyPlaced;

  /// Where the hazard is in the inspection photo: [x0, y0, x1, y1] as
  /// fractions (0..1) of the photo's width/height. Set by Claude Vision,
  /// or by the homeowner marking it on the photo. Null = not located.
  List<double>? imageBox;

  /// When the homeowner marked this hazard as dealt with. A fixed hazard
  /// stays on record but no longer costs points or shows on the plan.
  DateTime? fixedAt;
  bool get isFixed => fixedAt != null;

  Hazard({
    required this.hazardId,
    required this.inspectionId,
    required this.householdId,
    this.roomId,
    required this.type,
    required this.severity,
    required this.description,
    required this.recommendation,
    this.relX = 0.5,
    this.relY = 0.5,
    this.anchor,
    this.manuallyPlaced = false,
    this.imageBox,
    this.fixedAt,
  });

  Map<String, dynamic> toJson() => {
        'hazardId': hazardId,
        'inspectionId': inspectionId,
        'householdId': householdId,
        'roomId': roomId,
        'type': type,
        'severity': severity.name,
        'description': description,
        'recommendation': recommendation,
        'relX': relX,
        'relY': relY,
        'anchor': anchor,
        'manuallyPlaced': manuallyPlaced,
        'imageBox': imageBox,
        'fixedAt': fixedAt?.toIso8601String(),
      };

  factory Hazard.fromJson(Map<String, dynamic> j) => Hazard(
        hazardId: j['hazardId'] as String,
        inspectionId: j['inspectionId'] as String,
        householdId: j['householdId'] as String? ?? '',
        roomId: j['roomId'] as String?,
        type: j['type'] as String,
        severity: hazardSeverityFromString(j['severity'] as String? ?? ''),
        description: j['description'] as String? ?? '',
        recommendation: j['recommendation'] as String? ?? '',
        relX: (j['relX'] as num? ?? 0.5).toDouble(),
        relY: (j['relY'] as num? ?? 0.5).toDouble(),
        anchor: j['anchor'] as String?,
        manuallyPlaced: j['manuallyPlaced'] as bool? ?? false,
        imageBox: (j['imageBox'] as List?)?.length == 4
            ? (j['imageBox'] as List).map((v) => (v as num).toDouble()).toList()
            : null,
        fixedAt: DateTime.tryParse(j['fixedAt'] as String? ?? ''),
      );
}

class SafetyScoreRecord {
  final String scoreId;
  final String inspectionId;
  final String householdId;
  int score; // 0-100
  String riskLevel;
  List<String> breakdown; // human-readable deduction trail

  SafetyScoreRecord({
    required this.scoreId,
    required this.inspectionId,
    required this.householdId,
    required this.score,
    required this.riskLevel,
    required this.breakdown,
  });

  Map<String, dynamic> toJson() => {
        'scoreId': scoreId,
        'inspectionId': inspectionId,
        'householdId': householdId,
        'score': score,
        'riskLevel': riskLevel,
        'breakdown': breakdown,
      };

  factory SafetyScoreRecord.fromJson(Map<String, dynamic> j) =>
      SafetyScoreRecord(
        scoreId: j['scoreId'] as String,
        inspectionId: j['inspectionId'] as String,
        householdId: j['householdId'] as String? ?? '',
        score: j['score'] as int,
        riskLevel: j['riskLevel'] as String,
        breakdown: (j['breakdown'] as List? ?? []).cast<String>(),
      );
}

/// -------------------- Appliance / Reminder --------------------
class Appliance {
  final String applianceId;
  final String householdId;
  String? roomId;
  String roomLabel;
  String brand;
  String model;
  String category;
  DateTime purchaseDate;
  int estimatedLifespanYears;

  /// Base64-encoded nameplate photo, stored directly on the document
  /// (Cloud Firestore, Section 2.3.2) rather than in Cloud Storage.
  String? nameplateImageBase64;

  /// Position on the floor plan (Use Case 4.3.10), 0..1 relative to room.
  double relX;
  double relY;
  bool placedOnFloorPlan;

  Appliance({
    required this.applianceId,
    required this.householdId,
    this.roomId,
    required this.roomLabel,
    required this.brand,
    required this.model,
    required this.category,
    required this.purchaseDate,
    required this.estimatedLifespanYears,
    this.nameplateImageBase64,
    this.relX = 0.5,
    this.relY = 0.5,
    this.placedOnFloorPlan = false,
  });

  /// 0.0 (end of life) .. 1.0 (brand new) based on purchase date and the
  /// estimated lifespan extracted / entered for the appliance.
  double get lifecycleRemainingFraction {
    final totalDays = estimatedLifespanYears * 365;
    if (totalDays <= 0) return 0;
    final usedDays = DateTime.now().difference(purchaseDate).inDays;
    final remaining = 1 - (usedDays / totalDays);
    return remaining.clamp(0.0, 1.0);
  }

  DateTime get estimatedEndOfLife =>
      purchaseDate.add(Duration(days: estimatedLifespanYears * 365));

  String get riskLevel {
    final r = lifecycleRemainingFraction;
    if (r > 0.5) return 'Low';
    if (r > 0.2) return 'Medium';
    return 'High';
  }

  Map<String, dynamic> toJson() => {
        'applianceId': applianceId,
        'householdId': householdId,
        'roomId': roomId,
        'roomLabel': roomLabel,
        'brand': brand,
        'model': model,
        'category': category,
        'purchaseDate': purchaseDate.toIso8601String(),
        'estimatedLifespanYears': estimatedLifespanYears,
        'nameplateImageBase64': nameplateImageBase64,
        'relX': relX,
        'relY': relY,
        'placedOnFloorPlan': placedOnFloorPlan,
      };

  factory Appliance.fromJson(Map<String, dynamic> j) => Appliance(
        applianceId: j['applianceId'] as String,
        householdId: j['householdId'] as String,
        roomId: j['roomId'] as String?,
        roomLabel: j['roomLabel'] as String? ?? 'Unassigned',
        brand: j['brand'] as String,
        model: j['model'] as String,
        category: j['category'] as String,
        purchaseDate:
            DateTime.tryParse(j['purchaseDate'] as String? ?? '') ??
                DateTime.now(),
        estimatedLifespanYears: j['estimatedLifespanYears'] as int? ?? 8,
        nameplateImageBase64: j['nameplateImageBase64'] as String?,
        relX: (j['relX'] as num? ?? 0.5).toDouble(),
        relY: (j['relY'] as num? ?? 0.5).toDouble(),
        placedOnFloorPlan: j['placedOnFloorPlan'] as bool? ?? false,
      );
}

class Reminder {
  final String reminderId;
  final String applianceId;
  final String householdId;
  DateTime dueDate;
  ReminderStatus status;
  String notes;

  Reminder({
    required this.reminderId,
    required this.applianceId,
    required this.householdId,
    required this.dueDate,
    this.status = ReminderStatus.upcoming,
    this.notes = '',
  });

  Map<String, dynamic> toJson() => {
        'reminderId': reminderId,
        'applianceId': applianceId,
        'householdId': householdId,
        'dueDate': dueDate.toIso8601String(),
        'status': status.name,
        'notes': notes,
      };

  factory Reminder.fromJson(Map<String, dynamic> j) => Reminder(
        reminderId: j['reminderId'] as String,
        applianceId: j['applianceId'] as String,
        householdId: j['householdId'] as String? ?? '',
        dueDate:
            DateTime.tryParse(j['dueDate'] as String? ?? '') ?? DateTime.now(),
        status: reminderStatusFromString(j['status'] as String? ?? ''),
        notes: j['notes'] as String? ?? '',
      );
}

/// -------------------- Alert --------------------
class HgAlert {
  final String alertId;
  final String householdId;
  String source; // SoundGuardian | MaintenanceReminder | AISafetyInspector
  String message;
  HazardSeverity severity;
  final DateTime timestamp;
  bool read;

  HgAlert({
    required this.alertId,
    required this.householdId,
    required this.source,
    required this.message,
    this.severity = HazardSeverity.moderate,
    DateTime? timestamp,
    this.read = false,
  }) : timestamp = timestamp ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'alertId': alertId,
        'householdId': householdId,
        'source': source,
        'message': message,
        'severity': severity.name,
        'timestamp': timestamp.toIso8601String(),
        'read': read,
      };

  factory HgAlert.fromJson(Map<String, dynamic> j) => HgAlert(
        alertId: j['alertId'] as String,
        householdId: j['householdId'] as String,
        source: j['source'] as String,
        message: tidyAlertMessage(j['message'] as String),
        severity: hazardSeverityFromString(j['severity'] as String? ?? ''),
        timestamp: DateTime.tryParse(j['timestamp'] as String? ?? '') ??
            DateTime.now(),
        read: j['read'] as bool? ?? false,
      );

  /// Older Sound Guardian alerts were saved as "Baby crying detected (80%
  /// confidence, YAMNet)."; the recogniser's name is dropped when shown.
  static String tidyAlertMessage(String m) => m.replaceAll(', YAMNet)', ')');
}
