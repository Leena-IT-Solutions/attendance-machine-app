import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/api_service.dart';
import 'face_registration_screen.dart';

class AddEditEmployeeScreen extends StatefulWidget {
  final Map<String, dynamic>? employee;
  const AddEditEmployeeScreen({super.key, this.employee});

  @override
  State<AddEditEmployeeScreen> createState() => _AddEditEmployeeScreenState();
}

class _AddEditEmployeeScreenState extends State<AddEditEmployeeScreen> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _codeController;

  late String _initialName;
  late String _initialCode;
  int? _initialShiftId;

  Uint8List? _pendingImageBytes;
  Uint8List? _verifiedLocalBytes;
  String? _photoUrl;
  Map<String, dynamic>? _faceSignature;

  bool _isSavingDetails = false;
  bool _isUpdatingFace = false;
  bool _didAutoUpdateFace = false;
  bool _showMissingFaceError = false;

  int _expectedDimension = 512;
  List<dynamic> _shifts = [];
  int? _selectedShiftId;

  bool get _isEditing => widget.employee != null;

  @override
  void initState() {
    super.initState();
    _initialName = widget.employee?['name']?.toString() ?? '';
    _initialCode = widget.employee?['code']?.toString() ?? '';
    _initialShiftId = widget.employee?['shift_id'] as int?;

    _nameController = TextEditingController(text: _initialName)
      ..addListener(_onFormChanged);
    _codeController = TextEditingController(text: _initialCode)
      ..addListener(_onFormChanged);

    _photoUrl = widget.employee?['photo_url']?.toString();
    if (widget.employee?['face_signature'] != null &&
        widget.employee!['face_signature'] is Map) {
      _faceSignature = Map<String, dynamic>.from(
        widget.employee!['face_signature'],
      );
    }
    _selectedShiftId = _initialShiftId;

    _loadActiveDimension();
    _fetchShifts();
  }

  void _onFormChanged() {
    if (mounted) setState(() {});
  }

  bool get _hasUnsavedDetailChanges {
    if (!_isEditing) {
      return _nameController.text.trim().isNotEmpty ||
          _codeController.text.trim().isNotEmpty ||
          _selectedShiftId != null ||
          _pendingImageBytes != null;
    }
    return _nameController.text.trim() != _initialName.trim() ||
        _codeController.text.trim() != _initialCode.trim() ||
        _selectedShiftId != _initialShiftId;
  }

  bool get _hasValidServerSignature {
    if (_faceSignature == null || _faceSignature!.isEmpty) return false;
    final firstSig = _faceSignature!.values.first;
    if (firstSig is! List || firstSig.length != _expectedDimension) {
      return false;
    }
    return firstSig.any((v) => (v is num) && v != 0);
  }

  bool get _hasOutdatedSignature {
    if (_faceSignature == null || _faceSignature!.isEmpty) return false;
    final firstSig = _faceSignature!.values.first;
    if (firstSig is List && firstSig.length != _expectedDimension) {
      return true;
    }
    return false;
  }

  Future<void> _fetchShifts() async {
    try {
      final shifts = await ApiService.getShifts();
      if (mounted) {
        setState(() {
          _shifts = shifts;
          final hasSelected = shifts.any((s) => s['id'] == _selectedShiftId);
          if (!hasSelected) {
            _selectedShiftId = null;
            if (_isEditing) _initialShiftId = null;
          }
        });
      }
    } catch (e) {
      debugPrint('Error fetching shifts: $e');
    }
  }

  String _formatTimeStr(String timeStr) {
    try {
      final parts = timeStr.split(':');
      final hour = int.parse(parts[0]);
      final minute = int.parse(parts[1]);
      final ampm = hour >= 12 ? 'PM' : 'AM';
      final formattedHour = hour > 12 ? hour - 12 : (hour == 0 ? 12 : hour);
      final formattedMinute = minute.toString().padLeft(2, '0');
      return '$formattedHour:$formattedMinute $ampm';
    } catch (_) {
      return timeStr;
    }
  }

  Future<void> _loadActiveDimension() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _expectedDimension = prefs.getInt('active_biometric_dimension') ?? 512;
        });
      }
    } catch (e) {
      debugPrint('Error loading active dimension: $e');
    }
  }

  @override
  void dispose() {
    _nameController.removeListener(_onFormChanged);
    _codeController.removeListener(_onFormChanged);
    _nameController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _scanFace() async {
    if (_isUpdatingFace || _isSavingDetails) return;

    try {
      final result = await Navigator.push<Map<String, dynamic>>(
        context,
        MaterialPageRoute(builder: (context) => const FaceRegistrationScreen()),
      );

      if (result == null || result['image_bytes'] == null) return;
      final Uint8List capturedBytes = result['image_bytes'] as Uint8List;

      if (!_isEditing) {
        // New Employee: Hold captured face preview ready to create with Name & ID
        setState(() {
          _pendingImageBytes = capturedBytes;
          _showMissingFaceError = false;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                'Face captured! Enter employee details and tap Save Employee.',
              ),
              behavior: SnackBarBehavior.floating,
              backgroundColor: Colors.indigo[700],
            ),
          );
        }
        return;
      }

      // Edit Employee: Auto-verify and save photo + face signature immediately!
      await _autoSaveScannedFace(capturedBytes);
    } catch (e) {
      debugPrint('Face scan error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error scanning face: $e'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.red[700],
          ),
        );
      }
    }
  }

  Future<void> _autoSaveScannedFace(Uint8List capturedBytes) async {
    setState(() {
      _isUpdatingFace = true;
      _pendingImageBytes = capturedBytes;
    });

    try {
      final updatedEmployee = await ApiService.updateEmployee(
        widget.employee!['id'] as int,
        {
          'photo_base64': 'data:image/jpeg;base64,${base64Encode(capturedBytes)}',
        },
      );

      if (!mounted) return;
      setState(() {
        _verifiedLocalBytes = capturedBytes;
        _pendingImageBytes = null;
        if (updatedEmployee['photo_url'] != null) {
          _photoUrl = updatedEmployee['photo_url'].toString();
        }
        if (updatedEmployee['face_signature'] is Map) {
          _faceSignature = Map<String, dynamic>.from(
            updatedEmployee['face_signature'],
          );
        }
        _didAutoUpdateFace = true;
        _isUpdatingFace = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.verified_rounded, color: Colors.white, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text('Face photo & biometric signature updated!'),
              ),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.green[700],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pendingImageBytes = null;
        _isUpdatingFace = false;
      });

      final message = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.red[700],
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            label: 'RESCAN',
            textColor: Colors.white,
            onPressed: _scanFace,
          ),
        ),
      );
    }
  }

  Future<void> _handleSave() async {
    if (_isSavingDetails || _isUpdatingFace) return;

    // In Edit mode, if no detail fields changed and face was already auto-saved, finish immediately
    if (_isEditing && !_hasUnsavedDetailChanges) {
      Navigator.pop(context, _didAutoUpdateFace);
      return;
    }

    final isFormValid = _formKey.currentState!.validate();
    if (!_isEditing && _pendingImageBytes == null) {
      setState(() => _showMissingFaceError = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Please scan the employee\'s face before saving.'),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.orange[800],
        ),
      );
      return;
    }

    if (!isFormValid) return;

    setState(() => _isSavingDetails = true);
    try {
      final Map<String, dynamic> data = {
        'name': _nameController.text.trim(),
        'code': _codeController.text.trim(),
        'shift_id': _selectedShiftId,
      };

      if (!_isEditing && _pendingImageBytes != null) {
        data['photo_base64'] =
            'data:image/jpeg;base64,${base64Encode(_pendingImageBytes!)}';
      }

      if (_isEditing) {
        await ApiService.updateEmployee(widget.employee!['id'] as int, data);
      } else {
        await ApiService.createEmployee(data);
      }

      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        final message = e.toString().replaceFirst('Exception: ', '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.red[700],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSavingDetails = false);
    }
  }

  Future<void> _handleBackNavigation() async {
    if (_isSavingDetails || _isUpdatingFace) return;

    if (!_hasUnsavedDetailChanges) {
      Navigator.pop(context, _didAutoUpdateFace);
      return;
    }

    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Discard Unsaved Changes?'),
        content: Text(
          _isEditing
              ? 'You edited employee details that haven\'t been saved yet.'
              : 'This new employee profile hasn\'t been saved yet.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('KEEP EDITING'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red[700]),
            child: const Text('DISCARD'),
          ),
        ],
      ),
    );

    if (discard == true && mounted) {
      Navigator.pop(context, _didAutoUpdateFace);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final horizontalPadding = screenWidth > 600 ? 32.0 : 20.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackNavigation();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          centerTitle: true,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
            onPressed: (_isSavingDetails || _isUpdatingFace)
                ? null
                : _handleBackNavigation,
          ),
          title: Text(
            _isEditing ? 'Edit Employee' : 'Add Employee',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: 20,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildBiometricFaceHeader(),
                      const SizedBox(height: 20),
                      _buildDetailsCard(),
                      const SizedBox(height: 24),
                      _buildPrimaryActionButton(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBiometricFaceHeader() {
    final displayBytes = _pendingImageBytes ?? _verifiedLocalBytes;
    final bool hasFacePreview =
        displayBytes != null || (_photoUrl != null && _photoUrl!.isNotEmpty);

    // Determine unified biometric visual state
    Color accentColor;
    Color surfaceTint;
    IconData statusIcon;
    String statusTitle;
    String statusSubtitle;
    bool hasExistingFace = false;

    if (_isUpdatingFace) {
      accentColor = const Color(0xFF4F46E5);
      surfaceTint = const Color(0xFFEEF2FF);
      statusIcon = Icons.sync_rounded;
      statusTitle = 'Verifying Face Biometrics...';
      statusSubtitle =
          'Extracting $_expectedDimension-point signature & saving photo automatically.';
      hasExistingFace = true;
    } else if (!_isEditing && _pendingImageBytes != null) {
      accentColor = const Color(0xFF4F46E5);
      surfaceTint = const Color(0xFFEEF2FF);
      statusIcon = Icons.check_circle_rounded;
      statusTitle = 'Face Captured • Ready to Save';
      statusSubtitle =
          'This face scan sets both the profile photo and biometric signature.';
      hasExistingFace = true;
    } else if (_hasValidServerSignature) {
      accentColor = const Color(0xFF059669);
      surfaceTint = const Color(0xFFECFDF5);
      statusIcon = Icons.verified_rounded;
      statusTitle = 'Face Biometrics Active';
      statusSubtitle =
          'Displayed photo matches the active $_expectedDimension-point face signature.';
      hasExistingFace = true;
    } else if (_hasOutdatedSignature) {
      accentColor = const Color(0xFFDC2626);
      surfaceTint = const Color(0xFFFEF2F2);
      statusIcon = Icons.warning_amber_rounded;
      statusTitle = 'Biometric Rescan Needed';
      statusSubtitle =
          'Signature format is outdated. Rescan to sync photo & $_expectedDimension-dim model.';
      hasExistingFace = hasFacePreview;
    } else {
      accentColor = _showMissingFaceError
          ? const Color(0xFFDC2626)
          : const Color(0xFFD97706);
      surfaceTint = _showMissingFaceError
          ? const Color(0xFFFEF2F2)
          : const Color(0xFFFFFBEB);
      statusIcon = Icons.face_retouching_natural_rounded;
      statusTitle = _showMissingFaceError
          ? 'Face Scan Required to Save'
          : 'Face Scan Required';
      statusSubtitle =
          'Scan once to capture the profile photo and biometric signature together.';
      hasExistingFace = false;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: _showMissingFaceError
              ? const Color(0xFFFCA5A5)
              : const Color(0xFFE2E8F0),
          width: _showMissingFaceError ? 1.5 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          // Tappable Biometric Face Avatar
          GestureDetector(
            onTap: (_isUpdatingFace || _isSavingDetails) ? null : _scanFace,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: accentColor, width: 3),
                    boxShadow: [
                      BoxShadow(
                        color: accentColor.withValues(alpha: 0.16),
                        blurRadius: 16,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: CircleAvatar(
                    radius: 58,
                    backgroundColor: surfaceTint,
                    child: ClipOval(
                      child: SizedBox(
                        width: 116,
                        height: 116,
                        child: _buildFacePreviewImage(
                          displayBytes: displayBytes,
                          accentColor: accentColor,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_isUpdatingFace)
                  Container(
                    width: 116,
                    height: 116,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 3,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  bottom: 2,
                  right: 2,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: accentColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                    ),
                    child: Icon(
                      hasExistingFace
                          ? Icons.verified_user_rounded
                          : Icons.center_focus_strong_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Unified Status Pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: surfaceTint,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(statusIcon, size: 16, color: accentColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    statusTitle,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: accentColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            statusSubtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: Color(0xFF64748B),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 18),

          // Single Clear Action Button: Scan Face / Rescan Face
          SizedBox(
            height: 44,
            child: hasExistingFace
                ? OutlinedButton.icon(
                    onPressed:
                        (_isUpdatingFace || _isSavingDetails) ? null : _scanFace,
                    icon: const Icon(Icons.camera_front_rounded, size: 19),
                    label: Text(
                      _isEditing
                          ? 'Rescan & Auto-Update Face'
                          : 'Rescan Face',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF4F46E5),
                      side: const BorderSide(color: Color(0xFFC7D2FE), width: 1.5),
                      backgroundColor: const Color(0xFFEEF2FF).withValues(alpha: 0.5),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  )
                : ElevatedButton.icon(
                    onPressed:
                        (_isUpdatingFace || _isSavingDetails) ? null : _scanFace,
                    icon: const Icon(Icons.center_focus_strong_rounded, size: 20),
                    label: const Text(
                      'Scan Employee Face',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4F46E5),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFacePreviewImage({
    required Uint8List? displayBytes,
    required Color accentColor,
  }) {
    if (displayBytes != null) {
      return Image.memory(displayBytes, fit: BoxFit.cover);
    }
    if (_photoUrl != null && _photoUrl!.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: ApiService.fixUrl(_photoUrl),
        fit: BoxFit.cover,
        placeholder: (context, url) => const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
        errorWidget: (context, url, error) => Icon(
          Icons.face_rounded,
          size: 52,
          color: accentColor.withValues(alpha: 0.7),
        ),
      );
    }
    return Icon(
      Icons.face_retouching_natural_rounded,
      size: 52,
      color: accentColor.withValues(alpha: 0.75),
    );
  }

  Widget _buildDetailsCard() {
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
    );
    final focusedBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.8),
    );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'EMPLOYEE DETAILS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: Color(0xFF94A3B8),
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _nameController,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: 'Full Name',
              prefixIcon: const Icon(Icons.person_outline_rounded),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              border: inputBorder,
              enabledBorder: inputBorder,
              focusedBorder: focusedBorder,
            ),
            validator: (value) =>
                (value == null || value.trim().isEmpty) ? 'Enter full name' : null,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _codeController,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: 'Employee Code / ID',
              prefixIcon: const Icon(Icons.badge_outlined),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              border: inputBorder,
              enabledBorder: inputBorder,
              focusedBorder: focusedBorder,
            ),
            validator: (value) => (value == null || value.trim().isEmpty)
                ? 'Enter employee code'
                : null,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<int>(
            key: ValueKey('shift_${_shifts.length}_$_selectedShiftId'),
            isExpanded: true,
            initialValue: _shifts.any((s) => s['id'] == _selectedShiftId)
                ? _selectedShiftId
                : null,
            decoration: InputDecoration(
              labelText: 'Shift Template',
              prefixIcon: const Icon(Icons.schedule_outlined),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              border: inputBorder,
              enabledBorder: inputBorder,
              focusedBorder: focusedBorder,
            ),
            items: [
              const DropdownMenuItem<int>(
                value: null,
                child: Text(
                  'Standard Shift (07:30 AM - 04:30 PM)',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ..._shifts.map((shift) {
                return DropdownMenuItem<int>(
                  value: shift['id'] as int,
                  child: Text(
                    '${shift['name']} (${_formatTimeStr(shift['start_time'])} - ${_formatTimeStr(shift['end_time'])})',
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }),
            ],
            onChanged: (val) {
              setState(() {
                _selectedShiftId = val;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryActionButton() {
    if (!_isEditing) {
      return SizedBox(
        height: 54,
        child: ElevatedButton(
          onPressed: (_isSavingDetails || _isUpdatingFace) ? null : _handleSave,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF4F46E5),
            foregroundColor: Colors.white,
            elevation: 2,
            shadowColor: const Color(0xFF4F46E5).withValues(alpha: 0.35),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          child: _isSavingDetails
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2.5,
                  ),
                )
              : const Text(
                  'SAVE EMPLOYEE',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    letterSpacing: 0.6,
                  ),
                ),
        ),
      );
    }

    // Edit Mode: Only need to save if Name, Code, or Shift changed!
    final bool hasDetailChanges = _hasUnsavedDetailChanges;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!hasDetailChanges && _didAutoUpdateFace)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.check_circle_rounded, size: 15, color: Colors.green[700]),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'New face scan is already saved automatically.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.green[700],
                    ),
                  ),
                ),
              ],
            ),
          ),
        SizedBox(
          height: 54,
          child: ElevatedButton(
            onPressed: (_isSavingDetails || _isUpdatingFace)
                ? null
                : (hasDetailChanges
                      ? _handleSave
                      : () => Navigator.pop(context, _didAutoUpdateFace)),
            style: ElevatedButton.styleFrom(
              backgroundColor: hasDetailChanges
                  ? const Color(0xFF4F46E5)
                  : (_didAutoUpdateFace
                        ? const Color(0xFF059669)
                        : const Color(0xFF334155)),
              foregroundColor: Colors.white,
              elevation: hasDetailChanges ? 2 : 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: _isSavingDetails
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.5,
                    ),
                  )
                : Text(
                    hasDetailChanges
                        ? 'SAVE DETAILS'
                        : (_didAutoUpdateFace ? 'DONE' : 'CLOSE'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      letterSpacing: 0.6,
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
