import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

/// A step-by-step user guide for every Home Safety Inspection System feature. Each module is a
/// card with numbered steps and one or more annotated screenshots: the guide
/// draws numbered rings on top of the screenshot, so the user only has to drop
/// a plain screenshot into assets/guide/ (see assets/guide/README.txt). Until
/// an image is added, a labelled placeholder is shown in its place.
class UserGuideScreen extends StatelessWidget {
  const UserGuideScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          children: [
            const _GuideHeader(),
            for (final m in _modules) ...[
              const SizedBox(height: 14),
              _ModuleCard(module: m),
            ],
            const SizedBox(height: 8),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- data model

class _Spot {
  /// Position of the ring centre, as fractions (0..1) of the shot's width and
  /// height, measured from the top-left. [r] is the ring radius as a fraction
  /// of the shot width. [n] is the step number shown in the ring's badge.
  final double x, y, r;
  final int n;
  const _Spot(this.n, this.x, this.y, {this.r = 0.085});
}

class _Shot {
  final String image; // file name under assets/guide/
  final String? caption;
  final double aspect; // width / height of the frame
  final List<_Spot> spots;
  const _Shot(this.image, {this.caption, this.aspect = 0.5, this.spots = const []});
}

class _Module {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final List<String> steps;
  final List<_Shot> shots;
  const _Module({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.steps,
    this.shots = const [],
  });
}

// ---------------------------------------------------------------- content

const _modules = <_Module>[
  _Module(
    icon: Icons.person_add_alt_1_rounded,
    color: AppColors.gold,
    title: '1. Getting Started',
    subtitle: 'Create your account and sign in.',
    steps: [
      'New here? On the welcome screen, tap “Register” at the top of the card. Already have an account? Stay on “Login”.',
      'Type your full name, your email and a password of at least 6 characters (on Login, just your email and password).',
      'Tap “Create account” (or “Login”). You land on the Safety Dashboard, your home page. After registering, open the email we send and click its link, then tap “I’ve confirmed it” on the Dashboard: a confirmed email is needed to receive family invitations. Forgot your password? Tap “Forgot password?” under the password box, enter your email, and open the link we send you to choose a new one.',
      'The first time, a short intro tour points out the main areas. Read it or tap “Skip intro”; you can open this User Guide again any time from More → User Guide.',
      'To change your name later, go to More → Settings and tap the pencil next to your name. To sign out, use “Sign out” at the bottom of Settings.',
    ],
    shots: [
      _Shot('login.png', caption: 'Welcome screen: Register / Login, Forgot password.', aspect: 498 / 792, spots: [
        _Spot(1, 0.70, 0.418, r: 0.1),
        _Spot(2, 0.50, 0.532, r: 0.13),
        _Spot(3, 0.50, 0.757, r: 0.1),
        _Spot(3, 0.78, 0.691, r: 0.09),
      ]),
    ],
  ),
  _Module(
    icon: Icons.space_dashboard_rounded,
    color: ModuleColors.dashboard,
    title: '2. Safety Dashboard',
    subtitle: 'Your household safety at a glance.',
    steps: [
      'The top card greets you and gives two shortcuts: “New Inspection” (check a room) and “View Floor Plan”.',
      'Below it is the Digital Twin: a 3D model of your home that slowly turns. Pins mark hazards; “Shield integrity” is your household Safety Score (e.g. 85% · Good). Drag to turn it; tap a room to see its details.',
      'Scroll down for the AI briefing (what to fix first and how many points it would add), the Safety Score Timeline, Quick Actions, Recent Inspections and Appliance Status.',
      'The bar at the bottom is always there: Home, Inspect, Floor Plan, Appliances and More (Sound Guardian, Family Group, Alerts, Settings and this guide).',
      'The bell at the top right opens your alerts; a red number shows how many are unread.',
    ],
    shots: [
      _Shot('dashboard.png', caption: 'Safety Dashboard.', aspect: 496 / 797, spots: [
        _Spot(1, 0.29, 0.41, r: 0.1),
        _Spot(2, 0.50, 0.74, r: 0.17),
        _Spot(4, 0.50, 0.955, r: 0.1),
        _Spot(5, 0.945, 0.047, r: 0.06),
      ]),
    ],
  ),
  _Module(
    icon: Icons.photo_camera_rounded,
    color: ModuleColors.inspector,
    title: '3. AI Safety Inspector',
    subtitle: 'Photograph a room and get a Safety Score.',
    steps: [
      'Tap “Inspect” in the bottom bar and choose the ROOM TYPE (e.g. Bedroom, Kitchen).',
      'Tap the photo area and take a photo (or pick one from your gallery). Stand in the doorway and fit as much of the room as you can, with the lights on.',
      'Tap “Analyse Image” and wait a few seconds. Use “Retake” for another photo, or “Reset” to start over. A photo that is too dark or blurred is rejected with a message, so just retake it.',
      'Read the Room Safety Score (100 is safest) and how many hazards were found. Numbered rings on the photo show where each hazard is; tap one to see it in the list.',
      'If a ring is in the wrong place, tap “Mark / adjust positions”, select the hazard, then tap or drag on the photo. Tap “Done marking” when finished.',
      'The note under the photo says which AI model analysed it. If it says “(backup)”, the main model was busy or too slow: tap “Re-analyse” a few minutes later for a fuller check.',
      'Scroll down for the hazard list: each card has the hazard name, its severity (Low, Moderate, High or Critical), what was seen and a light-bulb tip on how to fix it. “No specific spot in the photo” means it is about the whole room (e.g. no smoke alarm). Once you have dealt with a hazard, tap “Mark as fixed”: it stops costing points and leaves the floor plan, but stays on record (tap “Undo” if needed).',
      'Tap “View Full Details” to see the score breakdown, or “New Inspection” to check another room. All past checks are under the clock icon (top right) or More → Inspection History.',
    ],
    shots: [
      _Shot('inspector_capture.png',
          caption: 'Choose the room type, add a photo, then Analyse Image.',
          aspect: 497 / 800,
          spots: [
            _Spot(1, 0.50, 0.36, r: 0.1),
            _Spot(2, 0.42, 0.58, r: 0.15),
            _Spot(3, 0.39, 0.83, r: 0.1),
            _Spot(8, 0.877, 0.175, r: 0.065),
          ]),
      _Shot('inspector_result.png',
          caption: 'Result: score, hazard rings on the photo, and which AI analysed it.',
          aspect: 495 / 806,
          spots: [
            _Spot(4, 0.17, 0.26, r: 0.1),
            _Spot(5, 0.66, 0.734, r: 0.1),
            _Spot(6, 0.10, 0.82, r: 0.07),
          ]),
      _Shot('inspector_hazards.png',
          caption: 'Hazard list with severity and how to fix each one.',
          aspect: 501 / 805,
          spots: [
            _Spot(7, 0.84, 0.263, r: 0.07),
            _Spot(8, 0.72, 0.80, r: 0.1),
          ]),
    ],
  ),
  _Module(
    icon: Icons.kitchen_rounded,
    color: ModuleColors.appliances,
    title: '4. Appliance Passport',
    subtitle: 'Track appliances and maintenance reminders.',
    steps: [
      'Tap “Appliances” in the bottom bar, then “Add Appliance” at the top.',
      'Under APPLIANCE NAMEPLATE, tap “Choose Image” and take or pick a photo of the label sticker (usually on the back or side). The AI reads the brand, model and category and fills them in for you.',
      'Check the details and fill in anything missing: Brand, Model, Category, Room, Purchase date and Est. lifespan (years). Then tap “Register Appliance”.',
      'In the list, each appliance shows its Lifecycle status: how much of its expected lifespan is left. Low risk = more than half left, Medium = 20–50% left, High = under 20% (time to check or replace it).',
      'Tap “Set Reminder” to choose a maintenance date (e.g. cleaning the aircon filter). On the Android app, your phone shows a reminder at 9 a.m. on that day. The next due date appears on the card.',
      'Use the search box to find an appliance by brand, model, category or room. Tap the pencil to edit one, or “Remove” to delete it.',
    ],
    shots: [
      _Shot('appliance_nameplate.png',
          caption: 'Photograph the nameplate so the AI can fill in the details.',
          aspect: 502 / 806,
          spots: [
            _Spot(2, 0.505, 0.476, r: 0.15),
          ]),
      _Shot('appliance_add.png',
          caption: 'Add Appliance: check the details, then Register Appliance.',
          aspect: 500 / 802,
          spots: [
            _Spot(3, 0.50, 0.814, r: 0.1),
          ]),
      _Shot('appliance_list.png',
          caption: 'Appliance Passport: lifecycle status and maintenance reminders.',
          aspect: 501 / 805,
          spots: [
            _Spot(4, 0.855, 0.347, r: 0.08),
            _Spot(5, 0.28, 0.525, r: 0.1),
            _Spot(6, 0.10, 0.15, r: 0.07),
          ]),
    ],
  ),
  _Module(
    icon: Icons.grid_view_rounded,
    color: ModuleColors.floorplan,
    title: '5. Floor Plan & Escape Route',
    subtitle: 'Map your home and plan the way out.',
    steps: [
      'Tap “Floor Plan” in the bottom bar, then “Generate Floor Plan”. Add one photo per room, taken from the doorway, and choose each room’s type. Rooms you have already inspected can be added with “From inspections”. The AI measures the rooms, places the furniture and builds your plan; hazards from your inspections are pinned on the matching rooms.',
      'Switch between “2D Plan” (a drawing from above) and “3D” (a model you can turn). “Regenerate” builds the plan again from your photos.',
      'Tell the app where the way out is: tap the room with your main door and choose “Set as exit” (or, in the layout editor, add a door that leads “Outside”). Then tap “Generate Escape Route”; blue arrows show the shortest safe way out from every room.',
      'The line under the buttons sums up your plan (rooms, area, doors, hazards). Drag the TIME REPLAY slider, or press its play button, to see how your home looked after each earlier inspection; the far right is “NOW · LIVE”.',
      'On the plan, coloured pins are hazards (red Critical, orange High, yellow Moderate, green Low); yellow squares are appliances. Tap a pin for its details. Pinch or use − / + to zoom, and the frame button to fit the plan.',
      'Scroll down to the Floor Plan Editor: add room photos, “Edit floor plan layout” (add rooms, furniture and doors, or drag them into place; tap “Done editing layout” when finished), “Place registered appliance”, hide or show hazard markers, or run the fire drill.',
    ],
    shots: [
      _Shot('floorplan_generate.png',
          caption: 'Generate Floor Plan: add one photo per room.',
          aspect: 500 / 808,
          spots: [
            _Spot(1, 0.33, 0.537, r: 0.1),
            _Spot(1, 0.34, 0.624, r: 0.1),
            _Spot(1, 0.63, 0.751, r: 0.12),
          ]),
      _Shot('floorplan.png',
          caption: 'Floor plan toolbar and Time Replay.',
          aspect: 502 / 806,
          spots: [
            _Spot(2, 0.32, 0.21, r: 0.1),
            _Spot(3, 0.345, 0.377, r: 0.1),
            _Spot(4, 0.14, 0.546, r: 0.08),
          ]),
      _Shot('floorplan_plan.png',
          caption: 'The 2D plan: hazard pins, zoom controls and the colour key.',
          aspect: 496 / 802,
          spots: [
            _Spot(5, 0.30, 0.337, r: 0.07),
            _Spot(5, 0.218, 0.752, r: 0.1),
          ]),
      _Shot('floorplan_editor.png',
          caption: 'Floor Plan Editor.',
          aspect: 500 / 800,
          spots: [
            _Spot(1, 0.128, 0.375, r: 0.06),
            _Spot(6, 0.128, 0.454, r: 0.06),
          ]),
    ],
  ),
  _Module(
    icon: Icons.local_fire_department_rounded,
    color: AppColors.critical,
    title: '6. Fire Drill Simulation',
    subtitle: 'See how a fire would spread and who could get out.',
    steps: [
      'Open it with “Fire Drill” on the Floor Plan page (your plan needs an exit, see section 5).',
      'Under “Fire starts in”, choose the room where the fire begins (kitchens are the most common).',
      'Press “Play”. The fire spreads through the doorways room by room; the clock (T+) shows the time and the slider at the bottom shows progress. “Pause” stops it and the round arrow resets it.',
      'Green arrows are the escape routes, re-planned around the fire. The chips at the top count rooms On fire, Trapped (no safe way out left) and Safe.',
      'If anyone would be trapped, a red “Notify family” button appears: it sends an alert to everyone in your Family Group. Close the drill with the × at the top left.',
    ],
    shots: [
      _Shot('firedrill.png',
          caption: 'Fire Drill: choose where it starts, press Play, watch the routes.',
          aspect: 497 / 802,
          spots: [
            _Spot(2, 0.30, 0.92, r: 0.12),
            _Spot(3, 0.83, 0.92, r: 0.09),
            _Spot(4, 0.40, 0.237, r: 0.14),
          ]),
    ],
  ),
  _Module(
    icon: Icons.graphic_eq_rounded,
    color: ModuleColors.sound,
    title: '7. Sound Guardian',
    subtitle: 'Listen for danger sounds and alert you.',
    steps: [
      'Open More → Sound Guardian and turn on the switch at the top. Allow microphone access when your phone asks.',
      'The glowing orb moves with the sound it hears. On a phone it keeps listening in the background, even with the screen locked (look for the “Sound Guardian is listening” notification). Turn the switch off to stop.',
      '“LISTENS FOR” shows what it can recognise. Red ones (Glass breaking, Siren, Smoke / fire alarm, Screaming, Baby crying) raise an urgent alert; grey ones (Dog barking, Door knock) raise a normal activity alert.',
      'MICROPHONE LEVEL shows how loud it is, and HEARING NOW shows what the AI thinks it hears, with a confidence percentage. Sound is analysed on your phone and never recorded or uploaded.',
      'Each detection is listed under “Recent Sound Alerts” on this page and in Alerts; on the Android app each one also pops up as a phone notification.',
    ],
    shots: [
      _Shot('sound.png', caption: 'Turn on listening; what it listens for.', aspect: 497 / 806, spots: [
        _Spot(1, 0.85, 0.175, r: 0.09),
        _Spot(2, 0.50, 0.372, r: 0.14),
        _Spot(3, 0.10, 0.535, r: 0.07),
      ]),
      _Shot('sound_live.png', caption: 'Microphone level and what it is hearing now.', aspect: 497 / 805, spots: [
        _Spot(4, 0.12, 0.635, r: 0.07),
      ]),
    ],
  ),
  _Module(
    icon: Icons.groups_rounded,
    color: ModuleColors.family,
    title: '8. Family Group',
    subtitle: 'Share your home’s safety with the people you live with.',
    steps: [
      'Open More → Family Group and tap “Invite Member”.',
      'Enter their name and email, then tap “Send Invite”. They get an invitation; until they answer, they are counted as pending.',
      'They sign in (or register with that email) and tap “Accept” (or “Decline”). They can then see your Safety Score, floor plan, appliances and alerts, and they keep their own household too.',
      'The Constellation shows everyone joined around your home; the list below shows each member. You are marked “Owner”. Under each member, choose “View only” (they can look but not change anything) or “Can edit” (they can also run inspections, manage appliances and edit the floor plan). Only you can invite or remove people. Tap the red bin to remove someone; they lose access straight away.',
      'If you joined someone else’s household, switch between homes with “Viewing:” at the top of the Safety Dashboard. If the owner left you on “View only”, a banner says so: you can look at everything and run a fire drill, but not change anything. To stop sharing, open Family Group while viewing their home and tap “Leave”.',
    ],
    shots: [
      _Shot('family.png', caption: 'Family Group: invite people.', aspect: 498 / 801, spots: [
        _Spot(1, 0.779, 0.133, r: 0.12),
        _Spot(4, 0.50, 0.534, r: 0.14),
      ]),
      _Shot('family_invite.png', caption: 'Invite Family Member: name, email, Send Invite.', aspect: 497 / 806, spots: [
        _Spot(2, 0.50, 0.43, r: 0.13),
        _Spot(2, 0.705, 0.643, r: 0.1),
      ]),
      _Shot('family_members.png', caption: 'Household members: View only / Can edit, remove.', aspect: 498 / 801, spots: [
        _Spot(4, 0.33, 0.851, r: 0.12),
        _Spot(4, 0.898, 0.792, r: 0.065),
      ]),
    ],
  ),
  _Module(
    icon: Icons.notifications_active_rounded,
    color: ModuleColors.alerts,
    title: '9. Alerts, Settings & PDF Report',
    subtitle: 'Stay on top of warnings and share a report.',
    steps: [
      'Alerts (the bell, or More → Alerts) lists every warning: critical hazards found by the AI Safety Inspector, sounds from Sound Guardian, maintenance reminders and fire-drill warnings. A critical alert also shows a red banner at the top of the app.',
      'Use the chips at the top to filter: “All”, “Unread” or “High & critical” (the number is how many there are). When there are unread alerts, a “Mark all read” button appears next to the title; tap it once you have dealt with them.',
      'More → Settings: tap the pencil to change your name, or “Change password” (you type your current password first).',
      'Tap “Export PDF Safety Report”, tick the sections you want (inspections, hazards, alerts, appliances, floor plan) and the time range (7, 30, 90, 120 days or all time), then “Export”. You can save or share the PDF.',
      'Tap “Data & Privacy” to read what is stored and who can see it; at the bottom of that page, “Delete my account” permanently removes your account and all your data (you type your password to confirm). “Sign out” logs you out.',
    ],
    shots: [
      _Shot('alerts.png', caption: 'Alerts: each card shows where it came from and when.', aspect: 502 / 802, spots: [
        _Spot(1, 0.15, 0.448, r: 0.09),
        _Spot(2, 0.62, 0.323, r: 0.12),
      ]),
      _Shot('settings.png', caption: 'Settings: name, password, PDF report, Data & Privacy, Sign out.', aspect: 498 / 801, spots: [
        _Spot(3, 0.898, 0.270, r: 0.07),
        _Spot(3, 0.25, 0.332, r: 0.1),
        _Spot(4, 0.55, 0.583, r: 0.09),
        _Spot(5, 0.27, 0.687, r: 0.08),
        _Spot(5, 0.50, 0.768, r: 0.07),
      ]),
    ],
  ),
];

// ---------------------------------------------------------------- widgets

class _GuideHeader extends StatelessWidget {
  const _GuideHeader();

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      tint: AppColors.gold,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const AppLogoMark(size: 42),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('User Guide', style: AppFonts.displayStyle(20)),
                  const SizedBox(height: 2),
                  const Text(
                    'How to use every Home Safety Inspection System feature, step by step.',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                  ),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 14),
          const _Tip(
            'Follow the numbered steps in each section. The circled numbers on the '
            'screenshots point to the button or area for each step.',
          ),
        ],
      ),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  final _Module module;
  const _ModuleCard({required this.module});

  @override
  Widget build(BuildContext context) {
    final c = module.color;
    return Container(
      decoration: cardDecoration(tint: c),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(height: 2, color: c.withValues(alpha: 0.85)),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  IconTile(icon: module.icon, color: c, size: 42),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(module.title,
                            style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: AppColors.ink)),
                        const SizedBox(height: 2),
                        Text(module.subtitle,
                            style: const TextStyle(
                                color: AppColors.textMuted, fontSize: 12.5)),
                      ],
                    ),
                  ),
                ]),
                const SizedBox(height: 16),
                for (var i = 0; i < module.steps.length; i++)
                  _StepRow(number: i + 1, text: module.steps[i], color: c),
                for (final s in module.shots) _GuideShot(shot: s, color: c),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  final int number;
  final String text;
  final Color color;
  const _StepRow({required this.number, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _NumberBadge(number: number, color: color, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(text,
                  style: const TextStyle(
                      color: AppColors.ink2, fontSize: 13.5, height: 1.45)),
            ),
          ),
        ],
      ),
    );
  }
}

class _NumberBadge extends StatelessWidget {
  final int number;
  final Color color;
  final double size;
  const _NumberBadge({required this.number, required this.color, this.size = 24});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 8, spreadRadius: -2),
        ],
      ),
      alignment: Alignment.center,
      child: Text('$number',
          style: TextStyle(
              color: AppColors.onGold,
              fontWeight: FontWeight.w800,
              fontSize: size * 0.5)),
    );
  }
}

class _GuideShot extends StatelessWidget {
  final _Shot shot;
  final Color color;
  const _GuideShot({required this.shot, required this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(builder: (context, constraints) {
            final w = constraints.maxWidth;
            final h = w / shot.aspect;
            return Container(
              width: w,
              height: h,
              decoration: BoxDecoration(
                color: AppColors.inset,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: color.withValues(alpha: 0.30)),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x59000000),
                      blurRadius: 24,
                      offset: Offset(0, 12),
                      spreadRadius: -12),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Image.asset(
                      'assets/guide/${shot.image}',
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stack) =>
                          _ShotPlaceholder(fileName: shot.image, color: color),
                    ),
                  ),
                  for (final sp in shot.spots) _ring(sp, w, h),
                ],
              ),
            );
          }),
          if (shot.caption != null)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 2),
              child: Text(shot.caption!,
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
            ),
        ],
      ),
    );
  }

  /// Ring colour: a soft pink no module card uses; on the red/coral cards
  /// (Fire Drill, Family, Alerts) a lavender instead, so a ring never looks
  /// like the card it sits in.
  static const _pink = Color(0xFFFF7EB6);
  static const _lavender = Color(0xFFC39BFF);
  static const _reddish = [AppColors.critical, ModuleColors.family, ModuleColors.alerts];

  Color get _pointColor => _reddish.contains(color) ? _lavender : _pink;

  Widget _ring(_Spot sp, double w, double h) {
    final color = _pointColor;
    final d = w * sp.r * 2;
    return Positioned(
      left: (sp.x * w) - d / 2,
      top: (sp.y * h) - d / 2,
      child: SizedBox(
        width: d,
        height: d,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: color, width: 3),
                boxShadow: const [
                  // dark halo keeps the white ring readable on light photos
                  BoxShadow(color: Color(0xB3000000), blurRadius: 6, spreadRadius: 1),
                ],
              ),
            ),
            Positioned(
              left: -9,
              top: -9,
              child: _NumberBadge(number: sp.n, color: color, size: 22),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShotPlaceholder extends StatelessWidget {
  final String fileName;
  final Color color;
  const _ShotPlaceholder({required this.fileName, required this.color});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_photo_alternate_rounded,
                size: 38, color: color.withValues(alpha: 0.7)),
            const SizedBox(height: 10),
            const Text('Screenshot goes here',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: AppColors.ink2, fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 6),
            Text('Add  assets/guide/$fileName',
                textAlign: TextAlign.center,
                style: AppFonts.label(size: 10.5)),
          ],
        ),
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  final String text;
  const _Tip(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.lightbulb_outline_rounded,
              color: AppColors.gold, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    color: AppColors.ink2, fontSize: 12.5, height: 1.4)),
          ),
        ],
      ),
    );
  }
}
