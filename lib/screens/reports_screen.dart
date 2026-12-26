import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../services/api_service.dart';

enum _CompanyLogFilter { all, today, completed, missingOut }

enum _EmployeeLedgerFilter { all, present, lateOrLop, absent, offOrHoliday }

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => ReportsScreenState();
}

class ReportsScreenState extends State<ReportsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _companySearchController =
      TextEditingController();

  // Loading states
  bool _isLoadingCompany = true;
  bool _isLoadingEmployee = false;
  bool _isExportingExcel = false;
  bool _isSharingExcel = false;
  bool _isExportingCompanyPdf = false;
  bool _isSharingCompanyPdf = false;
  bool _isExportingEmpPdf = false;
  bool _isSharingEmpPdf = false;
  bool _isDeletingCycle = false;

  // Selection & filter states
  int _selectedMonthInt = DateTime.now().month;
  int _selectedYearInt = DateTime.now().year;
  String? _selectedEmployeeCode;
  String _companySearchQuery = '';
  _CompanyLogFilter _companyFilter = _CompanyLogFilter.all;
  _EmployeeLedgerFilter _empLedgerFilter = _EmployeeLedgerFilter.all;

  // Data states
  List<dynamic> _employeesList = [];
  String _companyStartStr = '';
  String _companyEndStr = '';
  Map<String, dynamic> _companySummary = {
    'total_employees': 0,
    'present_employees': 0,
    'absent_employees': 0,
    'attendance_rate': 0.0,
    'total_punches': 0,
  };
  List<dynamic> _companyLogs = [];

  // Employee report data
  String _empStartStr = '';
  String _empEndStr = '';
  Map<String, dynamic> _empSummary = {
    'total_days': 0,
    'present_days': 0,
    'absent_days': 0,
    'late_minutes': 0,
    'total_lop': 0.0,
  };
  List<dynamic> _empLedger = [];

  static const List<String> _monthFullNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static const List<String> _monthShortNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String get _selectedMonth => _selectedMonthInt.toString().padLeft(2, '0');
  String get _selectedYear => _selectedYearInt.toString();

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return _selectedMonthInt == now.month && _selectedYearInt == now.year;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(_handleTabSelection);
    _companySearchController.addListener(() {
      if (mounted) {
        setState(() {
          _companySearchQuery = _companySearchController.text.trim();
        });
      }
    });
    _loadEmployees();
    _fetchCompanySummaryData();
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabSelection);
    _tabController.dispose();
    _companySearchController.dispose();
    super.dispose();
  }

  void refreshData() {
    _loadEmployees();
    _fetchCompanySummaryData();
    if (_selectedEmployeeCode != null && _tabController.index == 1) {
      _fetchEmployeeReportData();
    }
  }

  void _handleTabSelection() {
    if (!_tabController.indexIsChanging &&
        _tabController.index == 1 &&
        _selectedEmployeeCode != null &&
        _empLedger.isEmpty &&
        !_isLoadingEmployee) {
      _fetchEmployeeReportData();
    }
  }

  Map<String, dynamic>? _findEmployeeByCode(String? code) {
    if (code == null) return null;
    for (final emp in _employeesList) {
      if (emp is Map && emp['code']?.toString() == code) {
        return Map<String, dynamic>.from(emp);
      }
    }
    return null;
  }

  Future<void> _loadEmployees() async {
    try {
      final list = await ApiService.getEmployees();
      if (!mounted) return;
      setState(() {
        _employeesList = list;
        final hasSelected =
            list.any((e) => e['code'] == _selectedEmployeeCode);
        if (!hasSelected) {
          _selectedEmployeeCode = list.isNotEmpty ? list.first['code'] : null;
        }
      });
      if (_tabController.index == 1 && _selectedEmployeeCode != null) {
        _fetchEmployeeReportData();
      }
    } catch (e) {
      debugPrint('Error fetching employees list: $e');
    }
  }

  Future<void> _fetchCompanySummaryData() async {
    setState(() => _isLoadingCompany = true);
    try {
      final response = await ApiService.fetchReportSummary(
        _selectedMonth,
        _selectedYear,
      );
      if (!mounted) return;

      final List<dynamic> rawLogs = List<dynamic>.from(response['logs'] ?? []);
      // Sort newest dates first, then by employee name
      rawLogs.sort((a, b) {
        final dateCmp =
            (b['date']?.toString() ?? '').compareTo(a['date']?.toString() ?? '');
        if (dateCmp != 0) return dateCmp;
        return (a['name']?.toString() ?? '')
            .toLowerCase()
            .compareTo((b['name']?.toString() ?? '').toLowerCase());
      });

      setState(() {
        _companyStartStr = response['start_date']?.toString() ?? '';
        _companyEndStr = response['end_date']?.toString() ?? '';
        _companySummary =
            Map<String, dynamic>.from(response['summary'] ?? _companySummary);
        _companyLogs = rawLogs;
        _isLoadingCompany = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingCompany = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error loading report: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _fetchEmployeeReportData() async {
    if (_selectedEmployeeCode == null) return;
    setState(() => _isLoadingEmployee = true);
    try {
      final response = await ApiService.fetchEmployeeReport(
        _selectedEmployeeCode!,
        _selectedMonth,
        _selectedYear,
      );
      if (!mounted) return;
      setState(() {
        _empStartStr = response['start_date']?.toString() ?? '';
        _empEndStr = response['end_date']?.toString() ?? '';
        _empSummary =
            Map<String, dynamic>.from(response['summary'] ?? _empSummary);
        _empLedger = List<dynamic>.from(response['ledger'] ?? []);
        _isLoadingEmployee = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingEmployee = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error loading employee report: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _changeCycleMonth(int deltaMonths) {
    final next = DateTime(_selectedYearInt, _selectedMonthInt + deltaMonths, 1);
    setState(() {
      _selectedMonthInt = next.month;
      _selectedYearInt = next.year;
    });
    _fetchCompanySummaryData();
    if (_selectedEmployeeCode != null) {
      _fetchEmployeeReportData();
    }
  }

  void _jumpToCurrentMonth() {
    final now = DateTime.now();
    if (_selectedMonthInt == now.month && _selectedYearInt == now.year) return;
    setState(() {
      _selectedMonthInt = now.month;
      _selectedYearInt = now.year;
    });
    _fetchCompanySummaryData();
    if (_selectedEmployeeCode != null) {
      _fetchEmployeeReportData();
    }
  }

  void _jumpToEmployeePerformance(String employeeCode) {
    final exists = _employeesList.any((e) => e['code'] == employeeCode);
    if (!exists) return;
    setState(() {
      _selectedEmployeeCode = employeeCode;
      _empLedgerFilter = _EmployeeLedgerFilter.all;
    });
    _tabController.animateTo(1);
    _fetchEmployeeReportData();
  }

  Future<void> _exportCompanyExcel({required bool directShare}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      if (directShare) {
        _isSharingExcel = true;
      } else {
        _isExportingExcel = true;
      }
    });
    try {
      final response = await ApiService.downloadReport(
        _selectedMonth,
        _selectedYear,
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        final directory = await getApplicationDocumentsDirectory();
        final fileName =
            'Company_Matrix_${_selectedYear}_$_selectedMonth.xlsx';
        final filePath = '${directory.path}/$fileName';
        final file = File(filePath);
        await file.writeAsBytes(response.bodyBytes);

        await _openOrShareFile(
          filePath: filePath,
          fileName: fileName,
          directShare: directShare,
        );
      } else {
        throw Exception('Failed to download Excel Matrix report');
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Excel Export Error: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isExportingExcel = false;
          _isSharingExcel = false;
        });
      }
    }
  }

  Future<void> _exportCompanyPdf({required bool directShare}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      if (directShare) {
        _isSharingCompanyPdf = true;
      } else {
        _isExportingCompanyPdf = true;
      }
    });
    try {
      final response = await ApiService.downloadPdfReport(
        _selectedMonth,
        _selectedYear,
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        final directory = await getApplicationDocumentsDirectory();
        final fileName = 'Company_Report_${_selectedYear}_$_selectedMonth.pdf';
        final filePath = '${directory.path}/$fileName';
        final file = File(filePath);
        await file.writeAsBytes(response.bodyBytes);

        await _openOrShareFile(
          filePath: filePath,
          fileName: fileName,
          directShare: directShare,
        );
      } else {
        throw Exception('Failed to download Company PDF report');
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('PDF Export Error: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isExportingCompanyPdf = false;
          _isSharingCompanyPdf = false;
        });
      }
    }
  }

  Future<void> _exportEmployeePdf({required bool directShare}) async {
    if (_selectedEmployeeCode == null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      if (directShare) {
        _isSharingEmpPdf = true;
      } else {
        _isExportingEmpPdf = true;
      }
    });
    try {
      final response = await ApiService.downloadEmployeePdf(
        _selectedEmployeeCode!,
        _selectedMonth,
        _selectedYear,
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        final directory = await getApplicationDocumentsDirectory();
        final fileName =
            'Performance_Report_${_selectedEmployeeCode}_${_selectedYear}_$_selectedMonth.pdf';
        final filePath = '${directory.path}/$fileName';
        final file = File(filePath);
        await file.writeAsBytes(response.bodyBytes);

        await _openOrShareFile(
          filePath: filePath,
          fileName: fileName,
          directShare: directShare,
        );
      } else {
        throw Exception('Failed to download Employee Performance PDF');
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('PDF Export Error: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isExportingEmpPdf = false;
          _isSharingEmpPdf = false;
        });
      }
    }
  }

  Future<void> _openOrShareFile({
    required String filePath,
    required String fileName,
    required bool directShare,
  }) async {
    if (directShare) {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(filePath)],
          subject: 'Attendance Report - $fileName',
        ),
      );
      return;
    }

    final result = await OpenFilex.open(filePath);
    if (!mounted) return;
    if (result.type != ResultType.done) {
      // Fallback to share sheet if no viewer app is installed
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(filePath)],
          subject: 'Attendance Report - $fileName',
        ),
      );
    }
  }

  Future<void> _deleteSelectedCycle() async {
    final cycleRange =
        (_companyStartStr.isNotEmpty && _companyEndStr.isNotEmpty)
        ? '${_formatDate(_companyStartStr)} – ${_formatDate(_companyEndStr)}'
        : '${_monthFullNames[_selectedMonthInt - 1]} $_selectedYearInt';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.red[50],
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.warning_amber_rounded,
                color: Colors.red[700],
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Delete Cycle Logs?',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
              ),
            ),
          ],
        ),
        content: Text(
          'This will permanently delete all attendance punch records for:\n\n$cycleRange\n\nMake sure you have exported your PDF or Excel Matrix first. This action cannot be undone.',
          style: const TextStyle(fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'CANCEL',
              style: TextStyle(
                color: Color(0xFF64748B),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red[700],
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'DELETE CYCLE',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isDeletingCycle = true);
    try {
      final response = await ApiService.deleteCycle(
        _selectedMonthInt,
        _selectedYearInt,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            response['message']?.toString() ??
                'Selected cycle records deleted successfully.',
          ),
          backgroundColor: Colors.green[700],
          behavior: SnackBarBehavior.floating,
        ),
      );

      await _fetchCompanySummaryData();
      if (_selectedEmployeeCode != null) {
        await _fetchEmployeeReportData();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error deleting cycle records: $e'),
          backgroundColor: Colors.red[800],
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isDeletingCycle = false);
      }
    }
  }

  void _showMonthYearPickerSheet() {
    int tempYear = _selectedYearInt;
    final currentYear = DateTime.now().year;
    final years = List<int>.generate(5, (i) => currentYear - 2 + i);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFCBD5E1),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Select Reporting Cycle',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _jumpToCurrentMonth();
                          },
                          child: const Text(
                            'Current Month',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Year selector pills
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: years.map((yr) {
                          final selected = yr == tempYear;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text('$yr'),
                              selected: selected,
                              onSelected: (_) {
                                setSheetState(() => tempYear = yr);
                              },
                              selectedColor: const Color(0xFF4F46E5),
                              labelStyle: TextStyle(
                                color: selected
                                    ? Colors.white
                                    : const Color(0xFF334155),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    // 12-Month Grid
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: 12,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 2.0,
                          ),
                      itemBuilder: (context, idx) {
                        final monthNum = idx + 1;
                        final isSelected =
                            monthNum == _selectedMonthInt &&
                            tempYear == _selectedYearInt;
                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            Navigator.pop(ctx);
                            setState(() {
                              _selectedMonthInt = monthNum;
                              _selectedYearInt = tempYear;
                            });
                            _fetchCompanySummaryData();
                            if (_selectedEmployeeCode != null) {
                              _fetchEmployeeReportData();
                            }
                          },
                          child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? const Color(0xFF4F46E5)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? const Color(0xFF4F46E5)
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Text(
                              _monthShortNames[idx],
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: isSelected
                                    ? Colors.white
                                    : const Color(0xFF1E293B),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showEmployeePickerSheet() {
    String search = '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final filtered = _employeesList.where((emp) {
              if (search.isEmpty) return true;
              final q = search.toLowerCase();
              final name = (emp['name']?.toString() ?? '').toLowerCase();
              final code = (emp['code']?.toString() ?? '').toLowerCase();
              return name.contains(q) || code.contains(q);
            }).toList();

            return SafeArea(
              child: DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.65,
                minChildSize: 0.45,
                maxChildSize: 0.9,
                builder: (_, scrollController) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: const Color(0xFFCBD5E1),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Select Employee',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          autofocus: _employeesList.length > 6,
                          onChanged: (val) =>
                              setSheetState(() => search = val.trim()),
                          decoration: InputDecoration(
                            hintText: 'Search by employee name or ID...',
                            prefixIcon: const Icon(Icons.search_rounded),
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: Color(0xFFE2E8F0),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                color: Color(0xFFE2E8F0),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: filtered.isEmpty
                              ? const Center(
                                  child: Text(
                                    'No matching employees found',
                                    style: TextStyle(color: Color(0xFF64748B)),
                                  ),
                                )
                              : ListView.separated(
                                  controller: scrollController,
                                  itemCount: filtered.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 6),
                                  itemBuilder: (_, i) {
                                    final emp =
                                        Map<String, dynamic>.from(filtered[i]);
                                    final code = emp['code']?.toString() ?? '';
                                    final isSelected =
                                        code == _selectedEmployeeCode;
                                    final shiftName =
                                        emp['shift'] is Map
                                            ? emp['shift']['name']?.toString()
                                            : null;

                                    return ListTile(
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      tileColor: isSelected
                                          ? const Color(0xFFEEF2FF)
                                          : Colors.transparent,
                                      leading: _buildEmployeeAvatar(
                                        photoUrl: emp['photo_url']?.toString(),
                                        name: emp['name']?.toString() ?? '',
                                        radius: 22,
                                      ),
                                      title: Text(
                                        emp['name']?.toString() ?? '',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: isSelected
                                              ? const Color(0xFF4F46E5)
                                              : const Color(0xFF0F172A),
                                        ),
                                      ),
                                      subtitle: Text(
                                        shiftName != null
                                            ? 'ID: $code • $shiftName'
                                            : 'ID: $code • Standard Shift',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      trailing: isSelected
                                          ? const Icon(
                                              Icons.check_circle_rounded,
                                              color: Color(0xFF4F46E5),
                                            )
                                          : null,
                                      onTap: () {
                                        Navigator.pop(ctx);
                                        if (code != _selectedEmployeeCode) {
                                          setState(() {
                                            _selectedEmployeeCode = code;
                                          });
                                          _fetchEmployeeReportData();
                                        }
                                      },
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  String _formatDate(String dateStr) {
    try {
      final parts = dateStr.split('-');
      if (parts.length == 3) {
        final date = DateTime(
          int.parse(parts[0]),
          int.parse(parts[1]),
          int.parse(parts[2]),
        );
        return '${date.day} ${_monthShortNames[date.month - 1]} ${date.year}';
      }
    } catch (_) {}
    return dateStr;
  }

  String _getDayName(String dateStr) {
    try {
      final parts = dateStr.split('-');
      if (parts.length == 3) {
        final date = DateTime(
          int.parse(parts[0]),
          int.parse(parts[1]),
          int.parse(parts[2]),
        );
        const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
        return days[date.weekday - 1];
      }
    } catch (_) {}
    return '';
  }

  String _formatPunchTime(String? raw) {
    if (raw == null || raw.isEmpty || raw == '---') return '--';
    return raw.length >= 5 ? raw.substring(0, 5) : raw;
  }

  String? _computeWorkedDuration(String? inStr, String? outStr) {
    if (inStr == null ||
        outStr == null ||
        inStr == '---' ||
        outStr == '---' ||
        inStr.isEmpty ||
        outStr.isEmpty) {
      return null;
    }
    try {
      final inParts = inStr.split(':');
      final outParts = outStr.split(':');
      if (inParts.length < 2 || outParts.length < 2) return null;
      final inMin = int.parse(inParts[0]) * 60 + int.parse(inParts[1]);
      final outMin = int.parse(outParts[0]) * 60 + int.parse(outParts[1]);
      final diff = outMin - inMin;
      if (diff <= 0) return null;
      final h = diff ~/ 60;
      final m = diff % 60;
      return '${h}h ${m.toString().padLeft(2, '0')}m';
    } catch (_) {
      return null;
    }
  }

  String _computeTotalEmployeeHours() {
    int totalMinutes = 0;
    for (final item in _empLedger) {
      final inStr = item['in']?.toString();
      final outStr = item['out']?.toString();
      if (inStr != null &&
          outStr != null &&
          inStr != '---' &&
          outStr != '---') {
        try {
          final inParts = inStr.split(':');
          final outParts = outStr.split(':');
          final diff =
              (int.parse(outParts[0]) * 60 + int.parse(outParts[1])) -
              (int.parse(inParts[0]) * 60 + int.parse(inParts[1]));
          if (diff > 0) totalMinutes += diff;
        } catch (_) {}
      }
    }
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    return '${h}h ${m}m';
  }

  bool _isFutureDate(String dateStr) {
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    return dateStr.compareTo(todayStr) > 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Reports & Analytics',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh Reports',
            onPressed: refreshData,
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF334155)),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Color(0xFF334155)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            onSelected: (value) {
              if (value == 'delete_cycle' && !_isDeletingCycle) {
                _deleteSelectedCycle();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                value: 'delete_cycle',
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_forever_rounded,
                      color: Colors.red[700],
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Delete Cycle Records...',
                      style: TextStyle(
                        color: Colors.red[700],
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: const Color(0xFF4F46E5),
          unselectedLabelColor: const Color(0xFF64748B),
          indicatorColor: const Color(0xFF4F46E5),
          indicatorWeight: 3,
          labelStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
          ),
          tabs: const [
            Tab(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.grid_view_rounded, size: 18),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Company Matrix',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            Tab(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.badge_outlined, size: 18),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Employee Ledger',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          _buildCycleNavigatorBar(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildCompanyMatrixTab(),
                _buildEmployeePerformanceTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --- SHARED 1-TAP CYCLE NAVIGATOR BAR ---

  Widget _buildCycleNavigatorBar() {
    final cycleStart = _tabController.index == 1 && _empStartStr.isNotEmpty
        ? _empStartStr
        : _companyStartStr;
    final cycleEnd = _tabController.index == 1 && _empEndStr.isNotEmpty
        ? _empEndStr
        : _companyEndStr;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(
          bottom: BorderSide(color: Color(0xFFE2E8F0)),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Previous Month',
                    onPressed: () => _changeCycleMonth(-1),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFF1F5F9),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(
                      Icons.chevron_left_rounded,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _showMonthYearPickerSheet,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.calendar_month_rounded,
                                  size: 16,
                                  color: Color(0xFF4F46E5),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    '${_monthFullNames[_selectedMonthInt - 1]} $_selectedYearInt',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: Color(0xFF64748B),
                                ),
                              ],
                            ),
                            if (cycleStart.isNotEmpty && cycleEnd.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  '${_formatDate(cycleStart)} – ${_formatDate(cycleEnd)}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!_isCurrentMonth) ...[
                    TextButton(
                      onPressed: _jumpToCurrentMonth,
                      style: TextButton.styleFrom(
                        backgroundColor: const Color(0xFFEEF2FF),
                        foregroundColor: const Color(0xFF4F46E5),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'Current',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Next Month',
                    onPressed: () => _changeCycleMonth(1),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFF1F5F9),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(
                      Icons.chevron_right_rounded,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- TAB 1: COMPANY MATRIX ---

  Widget _buildCompanyMatrixTab() {
    if (_isLoadingCompany) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF4F46E5)),
      );
    }

    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final int todayCount =
        _companyLogs.where((l) => l['date'] == todayStr).length;
    final int completedCount =
        _companyLogs.where((l) => l['status'] == 'Present').length;
    final int missingOutCount =
        _companyLogs.where((l) => l['status'] != 'Present').length;

    final filteredLogs = _companyLogs.where((log) {
      if (_companySearchQuery.isNotEmpty) {
        final q = _companySearchQuery.toLowerCase();
        final name = (log['name']?.toString() ?? '').toLowerCase();
        final code = (log['code']?.toString() ?? '').toLowerCase();
        if (!name.contains(q) && !code.contains(q)) return false;
      }

      switch (_companyFilter) {
        case _CompanyLogFilter.all:
          return true;
        case _CompanyLogFilter.today:
          return log['date'] == todayStr;
        case _CompanyLogFilter.completed:
          return log['status'] == 'Present';
        case _CompanyLogFilter.missingOut:
          return log['status'] != 'Present';
      }
    }).toList();

    return RefreshIndicator(
      color: const Color(0xFF4F46E5),
      onRefresh: _fetchCompanySummaryData,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isTablet = constraints.maxWidth > 680;
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Responsive KPI Grid
                    GridView.count(
                      crossAxisCount: isTablet ? 4 : 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: isTablet ? 1.7 : 1.65,
                      children: [
                        _buildKpiCard(
                          title: 'Attendance Rate',
                          value:
                              '${((_companySummary['attendance_rate'] ?? 0.0) as num).toDouble().toStringAsFixed(1)}%',
                          color: Colors.indigo,
                          icon: Icons.trending_up_rounded,
                        ),
                        _buildKpiCard(
                          title: 'Active Staff',
                          value:
                              '${_companySummary['present_employees']} / ${_companySummary['total_employees']}',
                          color: Colors.teal,
                          icon: Icons.people_alt_outlined,
                        ),
                        _buildKpiCard(
                          title: 'Total Scans',
                          value: '${_companySummary['total_punches']}',
                          color: Colors.orange,
                          icon: Icons.fingerprint_rounded,
                        ),
                        _buildKpiCard(
                          title: 'No Punches',
                          value: '${_companySummary['absent_employees']}',
                          color: Colors.red,
                          icon: Icons.person_off_outlined,
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // Export & 1-Tap Direct Share Section
                    _buildExportSectionCard(),
                    const SizedBox(height: 24),

                    // Daily Audit Ledger Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'DAILY AUDIT LEDGER',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF64748B),
                            letterSpacing: 1.1,
                          ),
                        ),
                        Text(
                          'Tap any employee to view ledger',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Colors.indigo[600],
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Search Bar
                    TextField(
                      controller: _companySearchController,
                      decoration: InputDecoration(
                        hintText: 'Search employee name or ID...',
                        hintStyle: const TextStyle(
                          fontSize: 13.5,
                          color: Color(0xFF94A3B8),
                        ),
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          size: 20,
                          color: Color(0xFF64748B),
                        ),
                        suffixIcon: _companySearchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () =>
                                    _companySearchController.clear(),
                              )
                            : null,
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: Color(0xFFE2E8F0),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: Color(0xFFE2E8F0),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: Color(0xFF4F46E5),
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Quick Filter Chips
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildFilterPill(
                            label: 'All (${_companyLogs.length})',
                            selected: _companyFilter == _CompanyLogFilter.all,
                            onTap: () => setState(
                              () => _companyFilter = _CompanyLogFilter.all,
                            ),
                          ),
                          _buildFilterPill(
                            label: 'Today ($todayCount)',
                            selected: _companyFilter == _CompanyLogFilter.today,
                            onTap: () => setState(
                              () => _companyFilter = _CompanyLogFilter.today,
                            ),
                          ),
                          _buildFilterPill(
                            label: 'Completed ($completedCount)',
                            selected:
                                _companyFilter == _CompanyLogFilter.completed,
                            activeColor: const Color(0xFF059669),
                            onTap: () => setState(
                              () =>
                                  _companyFilter = _CompanyLogFilter.completed,
                            ),
                          ),
                          _buildFilterPill(
                            label: 'Missing Out ($missingOutCount)',
                            selected:
                                _companyFilter == _CompanyLogFilter.missingOut,
                            activeColor: const Color(0xFFD97706),
                            onTap: () => setState(
                              () =>
                                  _companyFilter = _CompanyLogFilter.missingOut,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    if (filteredLogs.isEmpty)
                      _buildEmptyState(
                        isFiltered:
                            _companySearchQuery.isNotEmpty ||
                            _companyFilter != _CompanyLogFilter.all,
                        onClearFilters: () {
                          _companySearchController.clear();
                          setState(
                            () => _companyFilter = _CompanyLogFilter.all,
                          );
                        },
                      )
                    else
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: filteredLogs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final log =
                              Map<String, dynamic>.from(filteredLogs[index]);
                          return _buildCompanyLogCard(log);
                        },
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildExportSectionCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'EXPORT & QUICK SHARE',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: Color(0xFF64748B),
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              // PDF Export + Direct Share
              Expanded(
                child: _buildDualExportControl(
                  label: 'Company PDF',
                  icon: Icons.picture_as_pdf_rounded,
                  primaryColor: const Color(0xFFB91C1C),
                  isOpening: _isExportingCompanyPdf,
                  isSharing: _isSharingCompanyPdf,
                  onOpen: () => _exportCompanyPdf(directShare: false),
                  onShare: () => _exportCompanyPdf(directShare: true),
                ),
              ),
              const SizedBox(width: 10),
              // Excel Export + Direct Share
              Expanded(
                child: _buildDualExportControl(
                  label: 'Excel Matrix',
                  icon: Icons.table_chart_rounded,
                  primaryColor: const Color(0xFF15803D),
                  isOpening: _isExportingExcel,
                  isSharing: _isSharingExcel,
                  onOpen: () => _exportCompanyExcel(directShare: false),
                  onShare: () => _exportCompanyExcel(directShare: true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDualExportControl({
    required String label,
    required IconData icon,
    required Color primaryColor,
    required bool isOpening,
    required bool isSharing,
    required VoidCallback onOpen,
    required VoidCallback onShare,
  }) {
    final busy = isOpening || isSharing;
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 44,
            child: ElevatedButton.icon(
              onPressed: busy ? null : onOpen,
              icon: isOpening
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : Icon(icon, size: 17),
              label: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.horizontal(
                    left: Radius.circular(12),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        SizedBox(
          width: 40,
          height: 44,
          child: ElevatedButton(
            onPressed: busy ? null : onShare,
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryColor.withValues(alpha: 0.12),
              foregroundColor: primaryColor,
              elevation: 0,
              padding: EdgeInsets.zero,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.horizontal(
                  right: Radius.circular(12),
                ),
              ),
            ),
            child: isSharing
                ? SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      color: primaryColor,
                      strokeWidth: 2,
                    ),
                  )
                : const Tooltip(
                    message: 'Share directly',
                    child: Icon(Icons.share_rounded, size: 17),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompanyLogCard(Map<String, dynamic> log) {
    final code = log['code']?.toString() ?? '';
    final name = log['name']?.toString() ?? 'Unknown';
    final dateStr = log['date']?.toString() ?? '';
    final isCompleted = log['status'] == 'Present';
    final empMeta = _findEmployeeByCode(code);

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _jumpToEmployeePerformance(code),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              _buildEmployeeAvatar(
                photoUrl: empMeta?['photo_url']?.toString(),
                name: name,
                radius: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'ID: $code • ${_formatDate(dateStr)} (${_getDayName(dateStr)})',
                      style: const TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isCompleted
                          ? const Color(0xFFECFDF5)
                          : const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isCompleted
                            ? const Color(0xFFA7F3D0)
                            : const Color(0xFFFDE68A),
                      ),
                    ),
                    child: Text(
                      isCompleted
                          ? '${_formatPunchTime(log['in']?.toString())} → ${_formatPunchTime(log['out']?.toString())}'
                          : 'In: ${_formatPunchTime(log['in']?.toString())} • Missing Out',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                        color: isCompleted
                            ? const Color(0xFF047857)
                            : const Color(0xFFB45309),
                      ),
                    ),
                  ),
                  if (isCompleted &&
                      log['hours'] != null &&
                      log['hours'] != '---') ...[
                    const SizedBox(height: 4),
                    Text(
                      '${log['hours']} hrs',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: Color(0xFF94A3B8),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- TAB 2: EMPLOYEE PERFORMANCE & LEDGER ---

  Widget _buildEmployeePerformanceTab() {
    if (_employeesList.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _buildEmptyState(
            customTitle: 'No Employees Registered',
            customSubtitle:
                'Add employees in the Employees tab to view individual attendance performance.',
          ),
        ),
      );
    }

    final selectedEmp = _findEmployeeByCode(_selectedEmployeeCode);
    final int totalDays = (_empSummary['total_days'] as num?)?.toInt() ?? 0;
    final int presentDays =
        (_empSummary['present_days'] as num?)?.toInt() ?? 0;
    final int absentDays = (_empSummary['absent_days'] as num?)?.toInt() ?? 0;
    final num lateMinutes = (_empSummary['late_minutes'] as num?) ?? 0;
    final double totalLop =
        (_empSummary['total_lop'] as num?)?.toDouble() ?? 0.0;

    final int countableDays = (presentDays + absentDays) > 0
        ? (presentDays + absentDays)
        : (totalDays > 0 ? totalDays : 1);
    final double attendancePct =
        ((presentDays / countableDays) * 100).clamp(0.0, 100.0);

    final filteredLedger = _empLedger.where((row) {
      final status = row['status']?.toString() ?? '';
      final isFuture = _isFutureDate(row['date']?.toString() ?? '');
      final lateMin = (row['late_min'] as num?) ?? 0;
      final lop = (row['lop'] as num?) ?? 0;

      switch (_empLedgerFilter) {
        case _EmployeeLedgerFilter.all:
          return true;
        case _EmployeeLedgerFilter.present:
          return status == 'Working';
        case _EmployeeLedgerFilter.lateOrLop:
          return !isFuture && (lateMin > 0 || lop > 0);
        case _EmployeeLedgerFilter.absent:
          return status == 'Absent' && !isFuture;
        case _EmployeeLedgerFilter.offOrHoliday:
          return status == 'Weekoff' || status == 'Holiday';
      }
    }).toList();

    return RefreshIndicator(
      color: const Color(0xFF4F46E5),
      onRefresh: _fetchEmployeeReportData,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isTablet = constraints.maxWidth > 680;
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Searchable Employee Selector Card with Biometric Face Avatar
                    _buildEmployeeSelectorCard(selectedEmp),
                    const SizedBox(height: 16),

                    if (_isLoadingEmployee)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 60),
                        child: Center(
                          child: CircularProgressIndicator(
                            color: Color(0xFF4F46E5),
                          ),
                        ),
                      )
                    else if (_selectedEmployeeCode != null) ...[
                      // Visual Attendance Rate & Total Hours Banner
                      _buildEmployeeProgressCard(
                        attendancePct: attendancePct,
                        totalHours: _computeTotalEmployeeHours(),
                        presentDays: presentDays,
                        totalDays: totalDays,
                      ),
                      const SizedBox(height: 12),

                      // Clean 4-Metric Summary Grid (No fake 0 placeholders)
                      GridView.count(
                        crossAxisCount: isTablet ? 4 : 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        childAspectRatio: isTablet ? 2.1 : 2.25,
                        children: [
                          _buildCleanStatTile(
                            label: 'Present Days',
                            value: '$presentDays',
                            subtext: 'of $totalDays cycle days',
                            accent: const Color(0xFF059669),
                            bgTint: const Color(0xFFECFDF5),
                            icon: Icons.check_circle_outline_rounded,
                          ),
                          _buildCleanStatTile(
                            label: 'Absent Days',
                            value: '$absentDays',
                            subtext: 'unexcused workdays',
                            accent: const Color(0xFFDC2626),
                            bgTint: const Color(0xFFFEF2F2),
                            icon: Icons.cancel_outlined,
                          ),
                          _buildCleanStatTile(
                            label: 'Late Arrival',
                            value: '${lateMinutes.toStringAsFixed(0)}m',
                            subtext: 'total minutes late',
                            accent: const Color(0xFFD97706),
                            bgTint: const Color(0xFFFFFBEB),
                            icon: Icons.schedule_rounded,
                          ),
                          _buildCleanStatTile(
                            label: 'Total LOP',
                            value: totalLop.toStringAsFixed(2),
                            subtext: 'loss of pay days',
                            accent: const Color(0xFF4F46E5),
                            bgTint: const Color(0xFFEEF2FF),
                            icon: Icons.account_balance_wallet_outlined,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Employee Performance PDF Open + 1-Tap Direct Share
                      _buildDualExportControl(
                        label: 'Open Performance PDF',
                        icon: Icons.picture_as_pdf_rounded,
                        primaryColor: const Color(0xFF4F46E5),
                        isOpening: _isExportingEmpPdf,
                        isSharing: _isSharingEmpPdf,
                        onOpen: () => _exportEmployeePdf(directShare: false),
                        onShare: () => _exportEmployeePdf(directShare: true),
                      ),
                      const SizedBox(height: 24),

                      // Monthly Punch Ledger + Filter Chips
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'MONTHLY PUNCH LEDGER',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF64748B),
                              letterSpacing: 1.1,
                            ),
                          ),
                          Text(
                            '${filteredLedger.length} days',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF4F46E5),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _buildFilterPill(
                              label: 'All',
                              selected:
                                  _empLedgerFilter == _EmployeeLedgerFilter.all,
                              onTap: () => setState(
                                () => _empLedgerFilter =
                                    _EmployeeLedgerFilter.all,
                              ),
                            ),
                            _buildFilterPill(
                              label: 'Present',
                              selected:
                                  _empLedgerFilter ==
                                  _EmployeeLedgerFilter.present,
                              activeColor: const Color(0xFF059669),
                              onTap: () => setState(
                                () => _empLedgerFilter =
                                    _EmployeeLedgerFilter.present,
                              ),
                            ),
                            _buildFilterPill(
                              label: 'Late / LOP',
                              selected:
                                  _empLedgerFilter ==
                                  _EmployeeLedgerFilter.lateOrLop,
                              activeColor: const Color(0xFFD97706),
                              onTap: () => setState(
                                () => _empLedgerFilter =
                                    _EmployeeLedgerFilter.lateOrLop,
                              ),
                            ),
                            _buildFilterPill(
                              label: 'Absent',
                              selected:
                                  _empLedgerFilter ==
                                  _EmployeeLedgerFilter.absent,
                              activeColor: const Color(0xFFDC2626),
                              onTap: () => setState(
                                () => _empLedgerFilter =
                                    _EmployeeLedgerFilter.absent,
                              ),
                            ),
                            _buildFilterPill(
                              label: 'Off / Holiday',
                              selected:
                                  _empLedgerFilter ==
                                  _EmployeeLedgerFilter.offOrHoliday,
                              activeColor: const Color(0xFF475569),
                              onTap: () => setState(
                                () => _empLedgerFilter =
                                    _EmployeeLedgerFilter.offOrHoliday,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      if (filteredLedger.isEmpty)
                        _buildEmptyState(
                          isFiltered:
                              _empLedgerFilter != _EmployeeLedgerFilter.all,
                          onClearFilters: () => setState(
                            () => _empLedgerFilter = _EmployeeLedgerFilter.all,
                          ),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: filteredLedger.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final row = Map<String, dynamic>.from(
                              filteredLedger[index],
                            );
                            return _buildEmployeeLedgerRow(row);
                          },
                        ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmployeeSelectorCard(Map<String, dynamic>? selectedEmp) {
    final name = selectedEmp?['name']?.toString() ?? 'Select Employee';
    final code = selectedEmp?['code']?.toString() ?? '';
    final photoUrl = selectedEmp?['photo_url']?.toString();
    final shift = selectedEmp?['shift'] is Map ? selectedEmp!['shift'] : null;
    final shiftLabel = shift != null
        ? '${shift['name']} (${shift['start_time']} - ${shift['end_time']})'
        : 'Standard Shift (07:30 - 16:30)';

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: _showEmployeePickerSheet,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              _buildEmployeeAvatar(photoUrl: photoUrl, name: name, radius: 25),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'ID: $code • $shiftLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Switch',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF4F46E5),
                      ),
                    ),
                    SizedBox(width: 2),
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 16,
                      color: Color(0xFF4F46E5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmployeeProgressCard({
    required double attendancePct,
    required String totalHours,
    required int presentDays,
    required int totalDays,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'ATTENDANCE SCORE',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${attendancePct.toStringAsFixed(1)}%',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.timer_outlined,
                      size: 16,
                      color: Color(0xFF4F46E5),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Worked: $totalHours',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: attendancePct / 100.0,
              minHeight: 8,
              backgroundColor: const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(
                attendancePct >= 80
                    ? const Color(0xFF059669)
                    : (attendancePct >= 50
                          ? const Color(0xFFD97706)
                          : const Color(0xFFDC2626)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCleanStatTile({
    required String label,
    required String value,
    required String subtext,
    required Color accent,
    required Color bgTint,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: bgTint,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                  ),
                ),
                Text(
                  subtext,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmployeeLedgerRow(Map<String, dynamic> row) {
    final dateStr = row['date']?.toString() ?? '';
    final status = row['status']?.toString() ?? 'Absent';
    final inStr = row['in']?.toString() ?? '---';
    final outStr = row['out']?.toString() ?? '---';
    final num lateMin = (row['late_min'] as num?) ?? 0;
    final double lop = (row['lop'] as num?)?.toDouble() ?? 0.0;
    final bool isFuture = _isFutureDate(dateStr);

    final bool isPresent = status == 'Working';
    final bool hasOutPunch = outStr != '---' && outStr.isNotEmpty;
    final bool isWeekoff = status == 'Weekoff';
    final bool isHoliday = status == 'Holiday';

    Color badgeBg;
    Color badgeBorder;
    Color badgeText;
    String statusLabel;

    if (isPresent && hasOutPunch) {
      badgeBg = const Color(0xFFECFDF5);
      badgeBorder = const Color(0xFFA7F3D0);
      badgeText = const Color(0xFF047857);
      statusLabel = 'Present';
    } else if (isPresent && !hasOutPunch) {
      badgeBg = const Color(0xFFFFFBEB);
      badgeBorder = const Color(0xFFFDE68A);
      badgeText = const Color(0xFFB45309);
      statusLabel = 'Missing Out';
    } else if (isHoliday) {
      badgeBg = const Color(0xFFEEF2FF);
      badgeBorder = const Color(0xFFC7D2FE);
      badgeText = const Color(0xFF4338CA);
      statusLabel = 'Holiday';
    } else if (isWeekoff) {
      badgeBg = const Color(0xFFF1F5F9);
      badgeBorder = const Color(0xFFE2E8F0);
      badgeText = const Color(0xFF475569);
      statusLabel = 'Weekoff';
    } else if (isFuture) {
      badgeBg = const Color(0xFFF8FAFC);
      badgeBorder = const Color(0xFFE2E8F0);
      badgeText = const Color(0xFF94A3B8);
      statusLabel = 'Upcoming';
    } else {
      badgeBg = const Color(0xFFFEF2F2);
      badgeBorder = const Color(0xFFFECACA);
      badgeText = const Color(0xFFB91C1C);
      statusLabel = 'Absent';
    }

    final duration = _computeWorkedDuration(inStr, outStr);
    final shortDate = _formatDate(dateStr).split(' ').take(2).join(' ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          // Date & Day
          SizedBox(
            width: 64,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  shortDate,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: Color(0xFF0F172A),
                  ),
                ),
                Text(
                  _getDayName(dateStr),
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),

          // Status Pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: badgeBorder),
            ),
            child: Text(
              statusLabel,
              style: TextStyle(
                color: badgeText,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ),
          const SizedBox(width: 10),

          // Punches & Duration
          Expanded(
            child: isPresent
                ? Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _buildTimePill('In ${_formatPunchTime(inStr)}'),
                      if (hasOutPunch)
                        _buildTimePill('Out ${_formatPunchTime(outStr)}'),
                      if (duration != null)
                        Text(
                          duration,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569),
                          ),
                        ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),

          // Late / LOP tags (skip on future upcoming dates)
          if (!isFuture && (lateMin > 0 || lop > 0))
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (lateMin > 0)
                  Text(
                    'Late ${lateMin.toStringAsFixed(0)}m',
                    style: const TextStyle(
                      color: Color(0xFFD97706),
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                    ),
                  ),
                if (lop > 0)
                  Text(
                    'LOP ${lop.toStringAsFixed(2)}',
                    style: const TextStyle(
                      color: Color(0xFFDC2626),
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildTimePill(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: Color(0xFF1E293B),
        ),
      ),
    );
  }

  // --- SHARED UI HELPERS ---

  Widget _buildEmployeeAvatar({
    required String? photoUrl,
    required String name,
    required double radius,
  }) {
    final initial =
        name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : '?';
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFFEEF2FF),
      child: ClipOval(
        child: (photoUrl != null && photoUrl.isNotEmpty)
            ? CachedNetworkImage(
                imageUrl: ApiService.fixUrl(photoUrl),
                width: radius * 2,
                height: radius * 2,
                fit: BoxFit.cover,
                placeholder: (_, _) => SizedBox(
                  width: radius,
                  height: radius,
                  child: const CircularProgressIndicator(strokeWidth: 2),
                ),
                errorWidget: (_, _, _) => Text(
                  initial,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF4F46E5),
                    fontSize: radius * 0.8,
                  ),
                ),
              )
            : Text(
                initial,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF4F46E5),
                  fontSize: radius * 0.8,
                ),
              ),
      ),
    );
  }

  Widget _buildFilterPill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Color activeColor = const Color(0xFF4F46E5),
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? activeColor : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? activeColor : const Color(0xFFCBD5E1),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : const Color(0xFF475569),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    required Color color,
    required IconData icon,
  }) {
    final List<Color> gradientColors;
    if (color == Colors.indigo) {
      gradientColors = [const Color(0xFF6366F1), const Color(0xFF4F46E5)];
    } else if (color == Colors.teal) {
      gradientColors = [const Color(0xFF14B8A6), const Color(0xFF0D9488)];
    } else if (color == Colors.orange) {
      gradientColors = [const Color(0xFFF59E0B), const Color(0xFFD97706)];
    } else if (color == Colors.red) {
      gradientColors = [const Color(0xFFEF4444), const Color(0xFFDC2626)];
    } else {
      gradientColors = [color.withValues(alpha: 0.85), color];
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: gradientColors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: gradientColors[1].withValues(alpha: 0.22),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.white70,
                    letterSpacing: 0.7,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: Colors.white, size: 14),
              ),
            ],
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: -0.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    bool isFiltered = false,
    VoidCallback? onClearFilters,
    String? customTitle,
    String? customSubtitle,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Icon(
            isFiltered
                ? Icons.filter_alt_off_outlined
                : Icons.assignment_outlined,
            size: 44,
            color: const Color(0xFF94A3B8),
          ),
          const SizedBox(height: 12),
          Text(
            customTitle ??
                (isFiltered
                    ? 'No matching records'
                    : 'No records for this cycle'),
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 15.5,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            customSubtitle ??
                (isFiltered
                    ? 'Try clearing your search or status filter.'
                    : 'Switch to another month or start scanning attendance.'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF64748B),
              fontSize: 13,
            ),
          ),
          if (isFiltered && onClearFilters != null) ...[
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: onClearFilters,
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('Reset Filters'),
            ),
          ],
        ],
      ),
    );
  }
}
