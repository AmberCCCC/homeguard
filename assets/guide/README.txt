Home Safety Inspection System — User Guide screenshots
======================================================

Screenshots in THIS folder appear in the in-app User Guide (More -> User Guide).
Use these exact file names:

  login.png                Welcome screen (Login / Register)
  dashboard.png            Safety Dashboard (top)
  inspector_capture.png    Inspector — room type, photo, Analyse Image
  inspector_result.png     Inspector — score, hazard rings, "Analysed by"
  inspector_hazards.png    Inspector — hazard list
  appliance_add.png        Add Appliance form
  appliance_list.png       Appliance Passport list
  floorplan.png            Floor Plan toolbar + Time Replay
  floorplan_plan.png       2D plan with pins, zoom and colour key
  floorplan_editor.png     Floor Plan Editor buttons
  firedrill.png            Fire Drill Simulation
  sound.png                Sound Guardian (switch, orb, LISTENS FOR)
  sound_live.png           Sound Guardian (mic level, HEARING NOW)
  family.png               Family Group (invite + constellation)
  family_members.png       Household members, View only / Can edit (emails blurred)
  alerts.png               Alerts page with filters
  settings.png             Settings with Change password (email blurred)
  floorplan_generate.png   Generate Floor Plan dialog
  appliance_nameplate.png  Add Appliance — nameplate photo
  family_invite.png        Invite Family Member dialog

The guide draws the numbered rings itself. To move a ring, edit that shot's
_Spot(n, x, y, r: radius) in lib/screens/guide/user_guide_screen.dart
(x, y = fractions 0.0–1.0 from the top-left; r = fraction of the width).
A missing file shows a labelled placeholder instead.
