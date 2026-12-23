// Capture Room Image for Inspection / Detect Hazard & Compute Safety
// Score (Use Cases 4.3.2 and 4.3.16).

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../services/ai_vision_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/scan_overlay.dart';
import '../../services/image_quality.dart';
import '../../services/sfx/sfx.dart';
import '../../widgets/hazard_photo_view.dart';
import '../../widgets/view_only_note.dart';
import '../../widgets/image_picker_box.dart';
import '../../widgets/responsive.dart';

const roomTypes = ['Kitchen', 'Bedroom', 'Living Room', 'Bathroom', 'Other'];

/// A dropdown whose "Other" choice reveals a text field so the user can type a
/// custom value (e.g. a room name like "Garage", or an appliance category like
/// "Air Fryer"). The typed text becomes the stored value everywhere it is used
/// (appliance/room lists and the floor plan), because those records are keyed
/// by their label string. [onChanged] reports the effective value: the custom
/// text when "Other" is chosen, otherwise the selected option. Defaults are
/// room-oriented for backward compatibility.
class OtherablePicker extends StatefulWidget {
  final String initial;
  final bool enabled;
  final bool dense;
  final ValueChanged<String> onChanged;
  final List<String> options;
  final String otherValue;
  final String? dropdownLabel;
  final String fieldLabel;
  final String fieldHint;
  const OtherablePicker({
    super.key,
    required this.initial,
    required this.onChanged,
    this.options = roomTypes,
    this.otherValue = 'Other',
    this.dropdownLabel,
    this.fieldLabel = 'Room name',
    this.fieldHint = 'e.g. Garage, Study, Balcony',
    this.enabled = true,
    this.dense = false,
  });

  @override
  State<OtherablePicker> createState() => _OtherablePickerState();
}

class _OtherablePickerState extends State<OtherablePicker> {
  late String _type;
  late final TextEditingController _custom;

  @override
  void initState() {
    super.initState();
    final known = widget.options.contains(widget.initial);
    _type = known ? widget.initial : widget.otherValue;
    _custom = TextEditingController(text: known ? '' : widget.initial);
  }

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  String get _effective => _type == widget.otherValue
      ? (_custom.text.trim().isEmpty ? widget.otherValue : _custom.text.trim())
      : _type;

  @override
  Widget build(BuildContext context) {
    final InputDecoration? dec = widget.dropdownLabel != null
        ? InputDecoration(labelText: widget.dropdownLabel, isDense: widget.dense)
        : (widget.dense ? const InputDecoration(isDense: true) : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _type,
          isExpanded: true,
          decoration: dec,
          items: widget.options
              .map((r) => DropdownMenuItem(value: r, child: Text(r)))
              .toList(),
          onChanged: widget.enabled
              ? (v) {
                  setState(() => _type = v ?? _type);
                  widget.onChanged(_effective);
                }
              : null,
        ),
        if (_type == widget.otherValue) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _custom,
            enabled: widget.enabled,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              isDense: true,
              labelText: widget.fieldLabel,
              hintText: widget.fieldHint.isEmpty ? null : widget.fieldHint,
              prefixIcon: const Icon(Icons.edit_rounded, size: 18),
            ),
            onChanged: (_) => widget.onChanged(_effective),
          ),
        ],
      ],
    );
  }
}

class AiSafetyInspectorScreen extends StatefulWidget {
  const AiSafetyInspectorScreen({super.key});

  @override
  State<AiSafetyInspectorScreen> createState() =>
      _AiSafetyInspectorScreenState();
}

class _AiSafetyInspectorScreenState extends State<AiSafetyInspectorScreen> {
  String _roomType = roomTypes.first;
  Uint8List? _bytes;
  bool _analysing = false;
  Inspection? _resultInspection;
  String? _selectedHazardId;
  bool _marking = false;
  String? _error;
  String? _retake;
  bool _reanalysing = false;

  /// Redoes a backup model's result on the main model only; if that is
  /// still busy, the result is left as it is.
  Future<void> _reanalyseOnMainModel(AppState appState) async {
    final inspection = _resultInspection;
    if (inspection == null) return;
    setState(() => _reanalysing = true);
    try {
      await appState.reanalyseInspection(inspection.inspectionId, mainModelOnly: true);
      if (!mounted) return;
      setState(() {
        _selectedHazardId = null;
        _marking = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Re-analysed by '
              '${aiModelName(inspection.analysedBy, inspection.analysedModel)}.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('The main model is still busy — nothing was changed. '
              'Please try again in a few minutes.')));
    } finally {
      if (mounted) setState(() => _reanalysing = false);
    }
  }

  Future<void> _analyse() async {
    if (_bytes == null) return;
    setState(() {
      _analysing = true;
      _error = null;
      _retake = null;
      _resultInspection = null;
      _selectedHazardId = null;
      _marking = false;
    });
    final appState = context.read<AppState>();
    // Reject photos that are too dark or too blurred to inspect, so the AI is
    // not asked to analyse an image it cannot read.
    final poor = await poorImageReason(_bytes!);
    if (poor != null) {
      if (!mounted) return;
      setState(() {
        _analysing = false;
        _retake = poor;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(poor)));
      return;
    }
    Sfx.scan();
    try {
      final inspection = await appState.runInspection(
        roomLabel: _roomType,
        imageBytes: _bytes!,
      );
      if (!mounted) return;
      final hazards = appState.hazardsOf(inspection.inspectionId);
      if (hazards.any((h) => h.severity == HazardSeverity.critical)) {
        Sfx.alert();
      } else {
        Sfx.ok();
      }
      setState(() {
        _analysing = false;
        _resultInspection = inspection;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _analysing = false;
        _error = '$e';
      });
    }
  }

  void _reset() {
    setState(() {
      _bytes = null;
      _error = null;
      _retake = null;
      _resultInspection = null;
      _selectedHazardId = null;
      _marking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();

    final capturePanel = SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('AI Safety Inspector',
                    style:
                        TextStyle(fontFamily: AppFonts.display, fontSize: 21, fontWeight: FontWeight.w600)),
              ),
              // Icon-only on phones, where the label doesn't fit.
              if (screenSizeOf(context) == ScreenSize.phone)
                IconButton(
                  tooltip: 'Inspection History',
                  onPressed: () => context.go('/inspector/history'),
                  icon: const Icon(Icons.history_rounded),
                )
              else
                TextButton.icon(
                  onPressed: () => context.go('/inspector/history'),
                  icon: const Icon(Icons.history_rounded, size: 18),
                  label: const Text('Inspection History'),
                ),
            ],
          ),
          const Text(
            'Photograph a room to identify potential hazards and compute '
            'a transparent Safety Score.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
          if (!appState.canEditHousehold)
            const ViewOnlyNote(action: 'run inspections')
          else ...[
          const SizedBox(height: 18),
          const Text('ROOM TYPE',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted)),
          const SizedBox(height: 6),
          OtherablePicker(
            initial: _roomType,
            enabled: !_analysing,
            onChanged: (v) => setState(() => _roomType = v),
          ),
          const SizedBox(height: 14),
          Stack(
            children: [
              ImagePickerBox(
                bytes: _bytes,
                placeholderTitle: 'Choose a room photograph',
                placeholderSubtitle:
                    'Use your camera or select an existing image.',
                onPicked: (b) => setState(() {
                  _bytes = b;
                  _resultInspection = null;
                }),
              ),
              if (_analysing)
                Positioned.fill(
                  child: ScanOverlay(log: [
                    'Preparing the $_roomType photo',
                    appState.hasLiveAiKey
                        ? 'Sending to ${appState.liveAiProviderName} vision'
                        : 'Running the offline hazard analyser',
                    'Detecting hazards and their positions',
                    'Scoring with the Safety Rule Engine',
                  ]),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: (_bytes == null || _analysing) ? null : _analyse,
                  child: _analysing
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppColors.sidebar),
                        )
                      : const Text('Analyse Image'),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: _analysing ? null : _reset,
                child: const Text('Reset'),
              ),
            ],
          ),
          ],
          if (!appState.hasLiveAiKey) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Running in offline prototype mode (simulated AI Engine). '
                'Add a Gemini or Groq (free) or Claude API key in Settings to '
                'use live analysis.',
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
              ),
            ),
          ],
        ],
      ),
    );

    final resultPanel = SectionCard(
      title: 'Inspection Result',
      trailing: Text(
        _analysing
            ? 'Analysing…'
            : (_resultInspection == null ? 'Awaiting analysis' : 'Complete'),
        style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
      ),
      child: _buildResultBody(appState),
    );

    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 900;
      if (!wide) {
        return SingleChildScrollView(
          child: Column(
            children: [capturePanel, const SizedBox(height: 16), resultPanel],
          ),
        );
      }
      // The result panel (photo with hazard boxes + hazard list) can be
      // taller than the window, so the wide layout scrolls too.
      return SingleChildScrollView(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: capturePanel),
            const SizedBox(width: 16),
            Expanded(child: resultPanel),
          ],
        ),
      );
    });
  }

  Widget _buildResultBody(AppState appState) {
    if (_analysing) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Column(
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('Running AI hazard detection…',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
            ],
          ),
        ),
      );
    }
    if (_retake != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.gold.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(children: [
              Icon(Icons.wb_incandescent_outlined, color: AppColors.gold, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text('Please retake the photo',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ]),
            const SizedBox(height: 8),
            Text(_retake!, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 6),
            const Text(
              'Nothing was saved. Use a clear, well-lit photo that shows the '
              'room, then analyse again.',
              style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _reset,
              icon: const Icon(Icons.add_a_photo_outlined, size: 16),
              label: const Text('Choose another photo'),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.critical.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(children: [
              Icon(Icons.error_outline_rounded, color: AppColors.critical, size: 18),
              SizedBox(width: 8),
              Text('The photo was not analysed',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ]),
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 6),
            const Text(
              'Nothing was saved. Check the API key in Settings and your '
              'internet connection; if the free tier is busy or rate-limited, '
              'wait a minute and try again.',
              style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _bytes == null ? null : _analyse,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    if (_resultInspection == null) {
      return const EmptyState(
        icon: Icons.search_rounded,
        title: 'No analysis yet',
        message:
            'Capture a room image and run the AI Safety Inspector to view '
            'hazards, severity, recommendations and Safety Score.',
      );
    }

    final hazards = appState.hazardsOf(_resultInspection!.inspectionId);
    final score = appState.scoreOf(_resultInspection!.inspectionId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (score != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.forRiskLevel(score.riskLevel).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Text('${score.score}',
                    style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                        color: AppColors.forRiskLevel(score.riskLevel))),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Room Safety Score — ${score.riskLevel}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text('${hazards.length} hazard(s) detected in $_roomType',
                          style: const TextStyle(
                              fontSize: 11.5, color: AppColors.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (_bytes != null && hazards.isNotEmpty) ...[
          const SizedBox(height: 14),
          HazardPhotoView(
            bytes: _bytes!,
            hazards: hazards,
            selectedId: _selectedHazardId,
            maxHeight: 360,
            onSelect: (id) => setState(() => _selectedHazardId = id),
            onBoxChanged: _marking
                ? (id, box) => appState.updateHazardImageBox(id, box)
                : null,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: _marking
                ? FilledButton.icon(
                    onPressed: () => setState(() => _marking = false),
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: const Text('Done marking'),
                  )
                : OutlinedButton.icon(
                    onPressed: () => setState(() {
                      _marking = true;
                      _selectedHazardId ??= hazards
                              .where((h) => h.imageBox == null)
                              .firstOrNull
                              ?.hazardId ??
                          hazards.first.hazardId;
                    }),
                    icon: const Icon(Icons.edit_location_alt_outlined, size: 16),
                    label: const Text('Mark / adjust positions'),
                  ),
          ),
        ],
        HazardSourceNote(
          analysedBy: _resultInspection!.analysedBy,
          model: _resultInspection!.analysedModel,
          anyUnlocated: hazards.any((h) => h.imageBox == null),
          editable: _marking,
          failure: appState.hasLiveAiKey ? appState.lastAiFailure : null,
          backup: appState.isBackupAnalysis(_resultInspection!),
          mainModelName: aiModelName(appState.liveAiProvider, appState.mainAiModel),
          reanalysing: _reanalysing,
          onReanalyse: () => _reanalyseOnMainModel(appState),
        ),
        const SizedBox(height: 14),
        if (hazards.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.low.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              children: [
                Icon(Icons.check_circle_rounded, color: AppColors.low),
                SizedBox(width: 10),
                Expanded(
                    child: Text(
                        'No hazards detected — this room looks safe right now.')),
              ],
            ),
          )
        else
          for (var i = 0; i < hazards.length; i++)
            HazardListItem(
              number: i + 1,
              hazard: hazards[i],
              selected: hazards[i].hazardId == _selectedHazardId,
              onTap: () => setState(() => _selectedHazardId =
                  _selectedHazardId == hazards[i].hazardId && !_marking
                      ? null
                      : hazards[i].hazardId),
              onSetFixed: appState.canEditHousehold
                  ? (f) => appState.setHazardFixed(hazards[i].hazardId, f)
                  : null,
            ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => context.go(
                    '/inspector/history/${_resultInspection!.inspectionId}'),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('View Full Details'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: _reset,
                icon: const Icon(Icons.add_a_photo_outlined, size: 16),
                label: const Text('New Inspection'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
