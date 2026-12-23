// Manage Appliance Passport — Register / Edit Appliance flow
// (Use Case 4.3.5).

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/scan_overlay.dart';
import '../../services/sfx/sfx.dart';
import '../../widgets/image_picker_box.dart';
import '../../widgets/view_only_note.dart';
import '../inspector/ai_safety_inspector_screen.dart'
    show roomTypes, OtherablePicker;

const applianceCategories = [
  'Refrigerator',
  'Air Conditioner',
  'Washing Machine',
  'Water Heater',
  'Microwave Oven',
  'Air Fryer',
  'Television',
  'Other',
];

class AddApplianceScreen extends StatefulWidget {
  /// When set, the form edits the matching appliance instead of
  /// registering a new one.
  final String? applianceId;
  const AddApplianceScreen({super.key, this.applianceId});

  @override
  State<AddApplianceScreen> createState() => _AddApplianceScreenState();
}

class _AddApplianceScreenState extends State<AddApplianceScreen> {
  final _formKey = GlobalKey<FormState>();
  final _brandCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();

  Uint8List? _nameplateBytes;
  String _category = applianceCategories.first;
  String _roomLabel = roomTypes.first;
  DateTime _purchaseDate = DateTime.now();
  int _lifespanYears = 8;

  bool _scanning = false;
  bool _scanAttempted = false;
  bool _recognised = false;
  bool _submitting = false;

  bool get _editing => widget.applianceId != null;

  @override
  void initState() {
    super.initState();
    if (widget.applianceId == null) return;
    final existing = context
        .read<AppState>()
        .appliances
        .where((a) => a.applianceId == widget.applianceId)
        .firstOrNull;
    if (existing == null) return;
    _brandCtrl.text = existing.brand;
    _modelCtrl.text = existing.model;
    // Keep the raw stored values; OtherablePicker shows an unknown value as a
    // custom "Other" entry so custom categories / room names are preserved.
    _category = existing.category;
    _roomLabel = existing.roomLabel;
    _purchaseDate = existing.purchaseDate;
    _lifespanYears = existing.estimatedLifespanYears;
    if (existing.nameplateImageBase64 != null &&
        existing.nameplateImageBase64!.isNotEmpty) {
      try {
        _nameplateBytes = base64Decode(existing.nameplateImageBase64!);
      } catch (_) {
        // Leave the nameplate preview empty rather than crash on a
        // corrupted/legacy value.
      }
    }
  }

  Future<void> _scan(Uint8List bytes) async {
    setState(() {
      _nameplateBytes = bytes;
      _scanning = true;
    });
    Sfx.scan();
    final result = await context.read<AppState>().inspectNameplate(bytes);
    if (!mounted) return;
    if (result.recognised) Sfx.ok();
    setState(() {
      _scanning = false;
      _scanAttempted = true;
      _recognised = result.recognised;
      if (result.recognised) {
        _brandCtrl.text = result.brand ?? _brandCtrl.text;
        _modelCtrl.text = result.model ?? _modelCtrl.text;
        if (result.category != null &&
            applianceCategories.contains(result.category)) {
          _category = result.category!;
        }
      }
    });
    if (!result.recognised && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Nameplate details could not be clearly identified — please '
            'enter the brand, model and purchase date manually.',
          ),
        ),
      );
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    final appState = context.read<AppState>();
    try {
      if (_editing) {
        await appState.updateAppliance(
          applianceId: widget.applianceId!,
          brand: _brandCtrl.text,
          model: _modelCtrl.text,
          category: _category,
          roomLabel: _roomLabel,
          purchaseDate: _purchaseDate,
          estimatedLifespanYears: _lifespanYears,
          nameplateImageBytes: _nameplateBytes,
        );
      } else {
        await appState.registerAppliance(
          nameplateImageBytes: _nameplateBytes,
          manualBrand: _brandCtrl.text.trim().isEmpty
              ? null
              : _brandCtrl.text.trim(),
          manualModel: _modelCtrl.text.trim().isEmpty
              ? null
              : _modelCtrl.text.trim(),
          category: _category,
          roomLabel: _roomLabel,
          purchaseDate: _purchaseDate,
          estimatedLifespanYears: _lifespanYears,
        );
      }
      if (!mounted) return;
      context.go('/appliances');
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not ${_editing ? 'save changes to' : 'register'} the appliance: $e',
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _brandCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!context.watch<AppState>().canEditHousehold) {
      return const SingleChildScrollView(
        child: ViewOnlyNote(action: 'add or edit appliances'),
      );
    }
    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Form(
          key: _formKey,
          child: SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _editing ? 'Edit Appliance' : 'Register Appliance',
                  style: const TextStyle(fontFamily: AppFonts.display, fontSize: 21, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                const Text(
                  'APPLIANCE NAMEPLATE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Stack(
                  children: [
                    ImagePickerBox(
                      bytes: _nameplateBytes,
                      height: 180,
                      placeholderTitle: 'Photograph the appliance nameplate',
                      placeholderSubtitle:
                          'The AI Engine will try to read the brand, model and category.',
                      onPicked: _scan,
                    ),
                    if (_scanning) const Positioned.fill(child: ScanOverlay()),
                  ],
                ),
                if (_scanning) ...[
                  const SizedBox(height: 10),
                  const Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Reading nameplate…',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ] else if (_scanAttempted && _recognised) ...[
                  const SizedBox(height: 10),
                  const Row(
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.low,
                        size: 16,
                      ),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Nameplate recognised — details pre-filled below.',
                          style: TextStyle(fontSize: 12, color: AppColors.low),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                _FieldPair(
                  first: TextFormField(
                    controller: _brandCtrl,
                    decoration: const InputDecoration(labelText: 'Brand'),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Required' : null,
                  ),
                  second: TextFormField(
                    controller: _modelCtrl,
                    decoration: const InputDecoration(labelText: 'Model'),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Required' : null,
                  ),
                ),
                const SizedBox(height: 14),
                _FieldPair(
                  first: OtherablePicker(
                    initial: _category,
                    options: applianceCategories,
                    dropdownLabel: 'Category',
                    fieldLabel: 'Category name',
                    fieldHint: 'e.g. Air Fryer, Water Heater',
                    onChanged: (v) => setState(() => _category = v),
                  ),
                  second: OtherablePicker(
                    initial: _roomLabel,
                    dropdownLabel: 'Room',
                    onChanged: (v) => setState(() => _roomLabel = v),
                  ),
                ),
                const SizedBox(height: 14),
                _FieldPair(
                  first: InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _purchaseDate,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                      );
                      if (picked != null) {
                        setState(() => _purchaseDate = picked);
                      }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Purchase date',
                      ),
                      child: Text(
                        DateFormat('d MMM yyyy').format(_purchaseDate),
                      ),
                    ),
                  ),
                  second: DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue: _lifespanYears,
                    decoration: const InputDecoration(
                      labelText: 'Est. lifespan (years)',
                    ),
                    items: [3, 5, 8, 10, 12, 15]
                        .map(
                          (y) => DropdownMenuItem(
                            value: y,
                            child: Text('$y years'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) =>
                        setState(() => _lifespanYears = v ?? _lifespanYears),
                  ),
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _submitting ? null : _submit,
                    child: _submitting
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.sidebar,
                            ),
                          )
                        : Text(
                            _editing ? 'Save Changes' : 'Register Appliance',
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

/// Two form fields side by side, or stacked on narrow phones.
class _FieldPair extends StatelessWidget {
  final Widget first;
  final Widget second;
  const _FieldPair({required this.first, required this.second});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 440) {
          return Column(children: [first, const SizedBox(height: 14), second]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: first),
            const SizedBox(width: 12),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}
