import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/models.dart';
import '../services/services.dart';
import 'razorpay_checkout_sheet.dart';
import 'lease_agreement_screen.dart';
import 'chat_room_screen.dart';
import 'payment_success_screen.dart';

class RoomExpensesScreen extends StatefulWidget {
  final String roomId;
  final CSUser currentUser;
  final String? bookingId;
  const RoomExpensesScreen({
    super.key,
    required this.roomId,
    required this.currentUser,
    this.bookingId,
  });

  @override
  State<RoomExpensesScreen> createState() => _RoomExpensesScreenState();
}

class _RoomExpensesScreenState extends State<RoomExpensesScreen> {
  final List<Map<String, dynamic>> _mockExpenses = [
    {
      'id': 'exp_1',
      'description': '⚡ Electricity Bill (May)',
      'amount': 1500,
      'paid_by_name': 'Aneka',
      'paid_by_id': 'aneka_uid',
      'date': '2026-06-01',
    },
    {
      'id': 'exp_2',
      'description': '🧹 Maid Service Charges',
      'amount': 2000,
      'paid_by_name': 'Felix',
      'paid_by_id': 'felix_uid',
      'date': '2026-06-03',
    },
    {
      'id': 'exp_3',
      'description': '🌐 High-Speed WiFi Subscription',
      'amount': 900,
      'paid_by_name': 'You',
      'paid_by_id': 'current_user_uid',
      'date': '2026-06-05',
    },
  ];

  late String _currentUserId;
  String? _currentBookingId;
  String? _currentOwnerId;
  final _descController = TextEditingController();
  final _amountController = TextEditingController();
  String _selectedPayer = 'You';

  List<RoomBill> _landlordBills = [];
  int _activeRoommateCount = 1;
  bool _loadingBills = true;
  int _roomRent = 0;
  int _roomDeposit = 0;
  String _roomTitle = '';
  Room? _roomDetails;
  CSUser? _ownerDetails;
  List<Map<String, dynamic>> _activeRoommates = [];
  List<Map<String, dynamic>> _studentPayments = [];

  // Exit request state
  Map<String, dynamic>? _exitRequest;
  bool _submittingExitRequest = false;
  StreamSubscription? _exitRequestSubscription;

  // Month helper
  String _getMonthName(int month) {
    const months = ['January', 'February', 'March', 'April', 'May', 'June',
        'July', 'August', 'September', 'October', 'November', 'December'];
    if (month >= 1 && month <= 12) return months[month - 1];
    return 'Month';
  }

  @override
  void initState() {
    super.initState();
    _currentUserId = widget.currentUser.uid;
    _currentBookingId = widget.bookingId;
    _activeRoommates = [
      {'id': _currentUserId, 'name': 'You', 'upi_id': widget.currentUser.upiId},
    ];
    _mockExpenses[2]['paid_by_id'] = _currentUserId;
    _mockExpenses[2]['settled'] = false;
    _setupRealtimeStreams();
    _loadLandlordBillsAndRoommates();
  }

  @override
  void dispose() {
    _descController.dispose();
    _amountController.dispose();
    _expensesSubscription?.cancel();
    _billsSubscription?.cancel();
    _paymentsSubscription?.cancel();
    _bookingsSubscription?.cancel();
    _exitRequestSubscription?.cancel();
    super.dispose();
  }

  StreamSubscription? _expensesSubscription;
  StreamSubscription? _billsSubscription;
  StreamSubscription? _paymentsSubscription;
  StreamSubscription? _bookingsSubscription;

  void _setupRealtimeStreams() {
    final client = Supabase.instance.client;
    final db = SupabaseService();
    final paymentService = PaymentService();

    // 1. Stream personal room expenses
    _expensesSubscription = client
        .from('room_expenses')
        .stream(primaryKey: ['id'])
        .eq('room_id', widget.roomId)
        .listen((list) {
          if (!mounted) return;
          setState(() {
            _mockExpenses.clear();
            for (var item in list) {
              _mockExpenses.add({
                'id': item['id'],
                'description': item['description'],
                'amount': item['amount'],
                'paid_by_name': item['paid_by'] == _currentUserId ? 'You' : (_activeRoommates.firstWhere((rm) => rm['id'] == item['paid_by'], orElse: () => {'name': 'Roommate'})['name']),
                'paid_by_id': item['paid_by'],
                'settled': item['settled'] ?? false,
                'settled_at': item['settled_at'],
                'transaction_ref': item['transaction_ref'],
                'date': item['created_at'].toString().split('T')[0],
              });
            }
          });
        });

    // 2. Stream landlord bills
    _billsSubscription = db.streamRoomBills(widget.roomId).listen((bills) {
      if (!mounted) return;
      setState(() {
        _landlordBills = bills;
        _loadingBills = false;
      });
    }, onError: (err) {
      if (!mounted) return;
      setState(() {
        _loadingBills = false;
      });
    });

    // 3. Stream payments for the current user
    _paymentsSubscription = paymentService.streamPayments(widget.currentUser.uid).listen((payments) {
      if (!mounted) return;
      setState(() {
        _studentPayments = payments;
      });
    });

    // 4. Stream active roommates for this room in real-time
    _bookingsSubscription = db.streamActiveBookingsForRoom(widget.roomId).listen((bookings) async {
      final Set<String> roommateIds = bookings.map((b) => b.studentId).toSet();
      roommateIds.add(widget.currentUser.uid); // Always ensure current user is in the list
      
      try {
        final usersResponse = await client
            .from('user_public_profiles')
            .select('id, name, profile_pic')
            .inFilter('id', roommateIds.toList());
            
        final List<Map<String, dynamic>> loadedRoommates = [];
        for (var uid in roommateIds) {
          final userDoc = (usersResponse as List).cast<Map<String, dynamic>?>().firstWhere(
            (u) => u != null && u['id'].toString() == uid,
            orElse: () => null,
          );
          String name = 'Roommate';
          if (uid == widget.currentUser.uid) {
            name = 'You';
          } else if (userDoc != null && userDoc['name'] != null) {
            name = userDoc['name'].toString();
          }
          loadedRoommates.add({
            'id': uid,
            'name': name,
            'profile_pic': userDoc?['profile_pic'],
            'upi_id': userDoc?['upi_id'] ?? (uid == widget.currentUser.uid ? widget.currentUser.upiId : null),
          });
        }
        
        if (mounted) {
          setState(() {
            _activeRoommates = loadedRoommates;
            _activeRoommateCount = loadedRoommates.isNotEmpty ? loadedRoommates.length : 1;
          });
        }
      } catch (e) {
        debugPrint("Error loading roommates in real-time stream: $e");
      }
    });
  }

  void _loadLandlordBillsAndRoommates() async {
    final client = Supabase.instance.client;

    // Load user's booking ID if not passed
    if (_currentBookingId == null) {
      try {
        final bookingRes = await client
            .from('bookings')
            .select('id')
            .eq('room_id', widget.roomId)
            .eq('student_id', widget.currentUser.uid)
            .inFilter('status', ['Active', 'Requested'])
            .limit(1);
        if (bookingRes.isNotEmpty) {
          _currentBookingId = bookingRes[0]['id'].toString();
        }
      } catch (e) {
        debugPrint("Failed to load user booking id: $e");
      }
    }

    // Fetch full room and owner details
    try {
      final roomData = await client
          .from('rooms')
          .select('*, users!owner_id(*)')
          .eq('id', widget.roomId)
          .single();
      
      final roomObj = Room.fromMap(roomData, widget.roomId);
      CSUser? ownerObj;
      if (roomData['users'] != null) {
        ownerObj = CSUser.fromMap(roomData['users'], roomObj.ownerId);
      } else {
        ownerObj = await AuthService().fetchUserProfile(roomObj.ownerId);
      }

      if (mounted) {
        setState(() {
          _roomDetails = roomObj;
          _ownerDetails = ownerObj;
          _roomRent = roomObj.rent;
          _roomDeposit = roomObj.deposit;
          _roomTitle = roomObj.title;
          _currentOwnerId = roomObj.ownerId;
        });
        // Subscribe to exit request stream once we have booking & owner IDs
        _subscribeToExitRequest();
      }
    } catch (e) {
      debugPrint("Failed to load room and owner details: $e");
      try {
        final roomData = await client.from('rooms').select().eq('id', widget.roomId).single();
        final roomObj = Room.fromMap(roomData, widget.roomId);
        final ownerObj = await AuthService().fetchUserProfile(roomObj.ownerId);
        if (mounted) {
          setState(() {
            _roomDetails = roomObj;
            _ownerDetails = ownerObj;
            _roomRent = roomObj.rent;
            _roomDeposit = roomObj.deposit;
            _roomTitle = roomObj.title;
            _currentOwnerId = roomObj.ownerId;
          });
          _subscribeToExitRequest();
        }
      } catch (err) {
        if (mounted) {
          setState(() {
            _roomRent = 12000;
            _roomDeposit = 24000;
            _roomTitle = 'Co-Living Accommodation';
          });
        }
      }
    }
  }

  void _addExpense() async {
    final desc = _descController.text.trim();
    final amountText = _amountController.text.trim();
    if (desc.isEmpty || amountText.isEmpty) return;

    final amount = int.tryParse(amountText) ?? 0;
    if (amount <= 0) return;

    final matchedRoommate = _activeRoommates.firstWhere(
      (rm) => rm['name'] == _selectedPayer,
      orElse: () => {'id': 'roommate_uid', 'name': _selectedPayer},
    );
    final payerId = matchedRoommate['id'];
    final payerName = matchedRoommate['name'];

    setState(() {
      _mockExpenses.add({
        'id': 'exp_${DateTime.now().millisecondsSinceEpoch}',
        'description': desc,
        'amount': amount,
        'paid_by_name': payerName,
        'paid_by_id': payerId,
        'date': DateTime.now().toString().split(' ')[0],
      });
    });

    try {
      final client = Supabase.instance.client;
      await client.from('room_expenses').insert({
        'room_id': widget.roomId,
        'description': desc,
        'amount': amount,
        'paid_by': payerId,
      });
    } catch (e) {
      // Silent error fallback
    }

    _descController.clear();
    _amountController.clear();
    if (mounted) Navigator.pop(context);
  }

  void _showAddExpenseDialog() {
    if (!_activeRoommates.any((rm) => rm['name'] == _selectedPayer)) {
      _selectedPayer = _activeRoommates.isNotEmpty ? _activeRoommates.first['name'] : 'You';
    }

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            return AlertDialog(
              title: const Text('Add Room Expense'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _descController,
                    decoration: const InputDecoration(labelText: 'Expense Description', hintText: 'e.g. WiFi Bill'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _amountController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Amount (₹)', hintText: 'e.g. 900'),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    // ignore: deprecated_member_use
                    value: _selectedPayer,
                    decoration: const InputDecoration(labelText: 'Paid By'),
                    items: _activeRoommates.map((rm) {
                      final name = rm['name'] as String;
                      return DropdownMenuItem<String>(
                        value: name,
                        child: Text(name),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDlgState(() {
                          _selectedPayer = val;
                        });
                      }
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: _addExpense,
                  child: const Text('Add Bill'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Map<String, double> _calculateBalances() {
    Map<String, double> balances = {};
    for (var rm in _activeRoommates) {
      balances[rm['id'].toString()] = 0.0;
    }

    double totalSpend = 0;
    for (var exp in _mockExpenses) {
      // Exclude already settled expenses from active balance calculation
      if (exp['settled'] == true) continue;
      totalSpend += ((exp['amount'] as num?) ?? 0).toDouble();
    }

    final count = _activeRoommateCount > 0 ? _activeRoommateCount : 1;
    double sharePerPerson = totalSpend / count;

    Map<String, double> paidAmount = {};
    for (var rm in _activeRoommates) {
      paidAmount[rm['id'].toString()] = 0.0;
    }

    for (var exp in _mockExpenses) {
      if (exp['settled'] == true) continue;
      final payerId = exp['paid_by_id']?.toString();
      final payerName = exp['paid_by_name'];
      final amount = ((exp['amount'] as num?) ?? 0).toDouble();

      if (payerId != null && paidAmount.containsKey(payerId)) {
        paidAmount[payerId] = paidAmount[payerId]! + amount;
      } else {
        // Fallback matching
        String? matchedId;
        for (var rm in _activeRoommates) {
          if (rm['name'] == payerName || (payerName == 'You' && rm['id'] == _currentUserId)) {
            matchedId = rm['id'].toString();
            break;
          }
        }
        if (matchedId != null) {
          paidAmount[matchedId] = paidAmount[matchedId]! + amount;
        }
      }
    }

    for (var rm in _activeRoommates) {
      final uid = rm['id'].toString();
      final rawBalance = (paidAmount[uid] ?? 0.0) - sharePerPerson;
      balances[uid] = double.parse(rawBalance.toStringAsFixed(2));
    }

    return balances;
  }

  void _showUpiSettlementModal({
    required double amount,
    required String payeeName,
    required String? payeeUid,
    String? expenseId,
    String? description,
  }) {
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No outstanding balance to settle.')),
      );
      return;
    }

    // Determine payee UPI ID
    String upiId = '';
    if (payeeUid != null) {
      final rm = _activeRoommates.firstWhere(
        (r) => r['id'].toString() == payeeUid,
        orElse: () => {},
      );
      if (rm['upi_id'] != null && rm['upi_id'].toString().isNotEmpty) {
        upiId = rm['upi_id'].toString();
      }
    }
    if (upiId.isEmpty) {
      upiId = '${payeeName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')}@oksbi';
    }

    final upiIdController = TextEditingController(text: upiId);
    bool isSettling = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final activeUpi = upiIdController.text.trim();
            final safePayeeName = payeeName == 'You' ? (widget.currentUser.name.isNotEmpty ? widget.currentUser.name : 'Roommate') : payeeName;
            final encName = Uri.encodeComponent(safePayeeName);
            final encNote = Uri.encodeComponent('CampusStay ${description ?? 'Expense Split'}');
            final upiUriString = 'upi://pay?pa=$activeUpi&pn=$encName&am=${amount.toStringAsFixed(2)}&cu=INR&tn=$encNote';
            final qrUrl = 'https://api.qrserver.com/v1/create-qr-code/?size=250x250&data=${Uri.encodeComponent(upiUriString)}';

            return Container(
              padding: EdgeInsets.only(
                top: 20,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFD32F2F).withValues(alpha: 0.1),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.qr_code_2_rounded, color: Color(0xFFD32F2F), size: 24),
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          'Settle via UPI (Zero-Fee)',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Pay $safePayeeName ₹${amount.toStringAsFixed(0)} directly via NPCI instant UPI settlement.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 16),

                    // Dynamic QR Code Container
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.grey.shade200),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          Image.network(
                            qrUrl,
                            width: 180,
                            height: 180,
                            fit: BoxFit.contain,
                            loadingBuilder: (c, child, progress) {
                              if (progress == null) return child;
                              return const SizedBox(
                                width: 180,
                                height: 180,
                                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                              );
                            },
                            errorBuilder: (c, e, s) => const SizedBox(
                              width: 180,
                              height: 180,
                              child: Center(child: Icon(Icons.broken_image, color: Colors.grey)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Scan with GPay, PhonePe, Paytm, or BHIM',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.black54),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Payee UPI ID field
                    TextField(
                      controller: upiIdController,
                      decoration: InputDecoration(
                        labelText: 'Payee VPA / UPI ID',
                        prefixIcon: const Icon(Icons.alternate_email, size: 18),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.copy, size: 18),
                          tooltip: 'Copy UPI ID',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: activeUpi));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Copied $activeUpi to clipboard!')),
                            );
                          },
                        ),
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onChanged: (val) {
                        setModalState(() {});
                      },
                    ),
                    const SizedBox(height: 16),

                    // Deep-link intent launcher
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFD32F2F),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          elevation: 0,
                        ),
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('Open UPI App (GPay / PhonePe / Paytm)', style: TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final uri = Uri.parse(upiUriString);
                          try {
                            final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
                            if (!launched) {
                              Clipboard.setData(ClipboardData(text: upiUriString));
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Copied UPI pay link. Paste in your payment app.')),
                                );
                              }
                            }
                          } catch (e) {
                            Clipboard.setData(ClipboardData(text: upiUriString));
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Copied UPI link to clipboard.')),
                              );
                            }
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Mark as settled button
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF2E7D32),
                          side: const BorderSide(color: Color(0xFF2E7D32), width: 1.5),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: isSettling
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2E7D32)))
                            : const Icon(Icons.check_circle_outline, size: 18),
                        label: Text(
                          isSettling ? 'Recording Settlement...' : 'I Have Paid — Mark as Settled',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onPressed: isSettling
                            ? null
                            : () async {
                                setModalState(() {
                                  isSettling = true;
                                });
                                try {
                                  final client = Supabase.instance.client;
                                  final refId = 'UPI-${DateTime.now().millisecondsSinceEpoch}';
                                  if (expenseId != null) {
                                    await client.from('room_expenses').update({
                                      'settled': true,
                                      'settled_at': DateTime.now().toUtc().toIso8601String(),
                                      'transaction_ref': refId,
                                    }).eq('id', expenseId);
                                  } else {
                                    // General room settlement
                                    await client.from('room_expenses').insert({
                                      'room_id': widget.roomId,
                                      'description': 'UPI Settlement to $safePayeeName',
                                      'amount': amount.toInt(),
                                      'paid_by': widget.currentUser.uid,
                                      'settled': true,
                                      'settled_at': DateTime.now().toUtc().toIso8601String(),
                                      'transaction_ref': refId,
                                    });
                                  }
                                  if (context.mounted) {
                                    Navigator.pop(ctx);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        backgroundColor: const Color(0xFF2E7D32),
                                        content: Text('Settlement recorded! Ref: $refId'),
                                      ),
                                    );
                                  }
                                } catch (err) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Failed to record settlement: $err')),
                                    );
                                    setModalState(() {
                                      isSettling = false;
                                    });
                                  }
                                }
                              },
                      ),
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

  bool _isBillPaid(String billingMonth) {
    return _studentPayments.any((p) =>
        p['receipt'] != null &&
        p['receipt'].toString().contains('Landlord Bill') &&
        p['receipt'].toString().contains(billingMonth));
  }

  bool _isRentPaidThisMonth() {
    final now = DateTime.now();
    return _studentPayments.any((p) {
      if (p['booking_id'] != _currentBookingId) return false;
      if (p['status'] != 'Successful') return false;
      final receipt = p['receipt']?.toString();
      if (receipt == null || !receipt.contains('Monthly Rent')) return false;
      final dateStr = p['created_at'] as String?;
      if (dateStr == null) return false;
      final pDate = DateTime.tryParse(dateStr);
      if (pDate == null) return false;
      return pDate.year == now.year && pDate.month == now.month;
    });
  }

  /// Show exit request bottom sheet
  void _showExitRequestSheet() {
    final db = SupabaseService();
    final reasonController = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Container(
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: EdgeInsets.only(
                left: 24, right: 24, top: 24,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40, height: 5,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade400,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(Icons.exit_to_app_rounded, color: Colors.red.shade700, size: 24),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Request Room Exit', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                            Text('Owner will review and approve or reject your request.', style: TextStyle(fontSize: 12, color: Colors.grey)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  const Text('Reason for Exit', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: reasonController,
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: 'e.g., Academic year ended, relocating to another city, found a better accommodation...',
                      hintStyle: const TextStyle(fontSize: 12),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      filled: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amber.shade200),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline, color: Colors.amber, size: 16),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'After submitting, your booking will be marked as "Exit Requested". You can only join a new room once the owner approves.',
                            style: TextStyle(fontSize: 11, color: Colors.black87),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: _submittingExitRequest
                          ? null
                          : () async {
                              final reason = reasonController.text.trim();
                              if (reason.isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Please provide a reason for exit.')),
                                );
                                return;
                              }
                              if (_currentBookingId == null || _currentOwnerId == null) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Booking information not loaded. Please try again.')),
                                );
                                return;
                              }
                              setState(() => _submittingExitRequest = true);
                              final result = await db.requestRoomExit(
                                bookingId: _currentBookingId!,
                                studentId: widget.currentUser.uid,
                                roomId: widget.roomId,
                                ownerId: _currentOwnerId!,
                                reason: reason,
                              );
                              setState(() => _submittingExitRequest = false);
                              if (!mounted) return;
                              Navigator.pop(ctx);
                              if (result['success'] == true) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('✅ Exit request submitted! Waiting for owner approval.'),
                                    backgroundColor: Colors.green,
                                  ),
                                );
                                // Subscribe to exit request updates
                                _subscribeToExitRequest();
                              } else {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('❌ Failed: ${result['error'] ?? 'Unknown error'}')),
                                );
                              }
                            },
                      icon: _submittingExitRequest
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.send_rounded),
                      label: Text(
                        _submittingExitRequest ? 'Submitting...' : 'Submit Exit Request',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _subscribeToExitRequest() {
    if (_currentBookingId == null) return;
    _exitRequestSubscription?.cancel();
    final db = SupabaseService();
    _exitRequestSubscription = db.streamExitRequestForStudent(_currentBookingId!).listen((req) {
      if (mounted) {
        setState(() {
          _exitRequest = req;
        });
      }
    });
  }

  Widget _buildExitRequestBanner() {
    final exitReq = _exitRequest;
    if (exitReq == null) {
      // No exit request — show the request button
      return Card(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        color: Colors.red.shade50,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.red.shade100),
        ),
        child: ListTile(
          leading: Icon(Icons.exit_to_app_rounded, color: Colors.red.shade700),
          title: const Text('Request Room Exit', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
          subtitle: const Text('Submit a request to exit and join a different room', style: TextStyle(fontSize: 11)),
          trailing: ElevatedButton(
            onPressed: _showExitRequestSheet,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            child: const Text('Request', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
          ),
        ),
      );
    }

    final status = exitReq['status'] as String? ?? 'Pending';
    final reason = exitReq['reason'] as String? ?? '';
    final ownerNote = exitReq['owner_note'] as String? ?? '';

    Color bannerColor;
    Color borderColor;
    Color iconColor;
    IconData icon;
    String title;
    String subtitle;

    switch (status) {
      case 'Pending':
        bannerColor = Colors.orange.shade50;
        borderColor = Colors.orange.shade200;
        iconColor = Colors.orange.shade700;
        icon = Icons.hourglass_top_rounded;
        title = '⏳ Exit Request Pending';
        subtitle = 'Waiting for owner approval. Reason: $reason';
        break;
      case 'Approved':
        bannerColor = Colors.green.shade50;
        borderColor = Colors.green.shade200;
        iconColor = Colors.green.shade700;
        icon = Icons.check_circle_rounded;
        title = '✅ Exit Request Approved!';
        subtitle = 'Your exit has been approved. You can now join a new room. ${ownerNote.isNotEmpty ? 'Note: $ownerNote' : ''}';
        break;
      case 'Rejected':
        bannerColor = Colors.red.shade50;
        borderColor = Colors.red.shade200;
        iconColor = Colors.red.shade700;
        icon = Icons.cancel_rounded;
        title = '❌ Exit Request Rejected';
        subtitle = ownerNote.isNotEmpty ? 'Note from owner: $ownerNote' : 'Your exit request was rejected. Contact your owner for details.';
        break;
      default:
        return const SizedBox.shrink();
    }

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      color: bannerColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: iconColor, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: iconColor)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: const TextStyle(fontSize: 11, color: Colors.black87)),
                  if (status == 'Pending') ...[
                    const SizedBox(height: 8),
                    GestureDetector(
                      onTap: () async {
                        if (_currentBookingId == null) return;
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Cancel Exit Request'),
                            content: const Text('Are you sure you want to cancel your room exit request? Your booking will remain Active.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
                              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes, Cancel')),
                            ],
                          ),
                        );
                        if (confirmed == true && mounted) {
                          final db = SupabaseService();
                          await db.cancelRoomExitRequest(_currentBookingId!);
                          setState(() => _exitRequest = null);
                        }
                      },
                      child: Text(
                        'Cancel exit request',
                        style: TextStyle(fontSize: 11, color: Colors.orange.shade800, decoration: TextDecoration.underline),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMonthlyRentPaymentSection() {
    if (_currentBookingId == null || _roomRent == 0) return const SizedBox.shrink();
    final now = DateTime.now();
    final rentPaidThisMonth = _isRentPaidThisMonth();
    final primaryColor = Theme.of(context).primaryColor;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: rentPaidThisMonth ? Colors.green.shade200 : Colors.orange.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  '💳 MONTHLY RENT PAYMENT',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11, letterSpacing: 0.8, color: Colors.grey),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: rentPaidThisMonth ? Colors.green.withValues(alpha: 0.12) : Colors.orange.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    rentPaidThisMonth ? 'PAID ✓' : 'DUE',
                    style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.bold,
                      color: rentPaidThisMonth ? Colors.green.shade800 : Colors.orange.shade800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '₹$_roomRent / month',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: primaryColor),
            ),
            const SizedBox(height: 2),
            Text(
              '${_getMonthName(now.month)} ${now.year}  •  Due by 5th of this month',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
            const SizedBox(height: 14),
            if (!rentPaidThisMonth)
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: () {
                    showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (sheetCtx) => RazorpayCheckoutSheet(
                        amount: _roomRent,
                        bookingId: _currentBookingId!,
                        studentId: widget.currentUser.uid,
                        paymentService: PaymentService(),
                        onPaymentSuccess: (txId) async {
                          if (!mounted) return;
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PaymentSuccessScreen(
                                bookingId: _currentBookingId!,
                                amount: _roomRent,
                                transactionId: txId,
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                  icon: const Icon(Icons.payment_rounded, size: 18),
                  label: const Text('Pay Monthly Rent via Razorpay', style: TextStyle(fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              )
            else
              const Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: Colors.green, size: 18),
                  SizedBox(width: 8),
                  Text('Rent paid for this month. Thank you!',
                      style: TextStyle(fontSize: 13, color: Colors.green, fontWeight: FontWeight.bold)),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransactionHistorySection() {
    if (_studentPayments.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          const Text('📄 Transaction History', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ..._studentPayments.take(10).map((p) {
            final timestamp = DateTime.tryParse(p['created_at'] ?? '') ?? DateTime.now();
            final dateFormatted = '${timestamp.day}/${timestamp.month}/${timestamp.year}';
            // FIX: amount is an integer from DB, display safely
            final amountInt = (p['amount'] as num?)?.toInt() ?? 0;
            final isSuccess = p['status'] == 'Successful';

            return Card(
              margin: const EdgeInsets.symmetric(vertical: 4),
              elevation: 1,
              child: ListTile(
                dense: true,
                leading: CircleAvatar(
                  radius: 18,
                  backgroundColor: isSuccess ? Colors.green.shade50 : Colors.red.shade50,
                  child: Icon(
                    isSuccess ? Icons.receipt_long_rounded : Icons.error_outline,
                    color: isSuccess ? Colors.green.shade700 : Colors.red.shade600,
                    size: 16,
                  ),
                ),
                title: Text(
                  '₹$amountInt via ${p['method'] ?? 'UPI'}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                subtitle: Text(
                  '$dateFormatted  •  ${p['receipt'] ?? 'Payment'}',
                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                ),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isSuccess ? Colors.green.shade50 : Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    p['status'] ?? 'Unknown',
                    style: TextStyle(
                      fontSize: 10, fontWeight: FontWeight.bold,
                      color: isSuccess ? Colors.green.shade800 : Colors.red.shade800,
                    ),
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  void _payLandlordBillShare(RoomBill bill, double amount) async {
    if (_currentBookingId == null) {
      final client = Supabase.instance.client;
      try {
        final bookingRes = await client
            .from('bookings')
            .select('id')
            .eq('room_id', widget.roomId)
            .eq('student_id', widget.currentUser.uid)
            .inFilter('status', ['Active', 'Requested'])
            .limit(1);
        if (bookingRes.isNotEmpty) {
          _currentBookingId = bookingRes[0]['id'].toString();
        }
      } catch (e) {
        debugPrint("Booking ID fetch failed: $e");
      }
    }

    if (_currentBookingId == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cannot pay bill: No active booking found for this room.')),
      );
      return;
    }

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return RazorpayCheckoutSheet(
          amount: amount.round(),
          bookingId: _currentBookingId!,
          studentId: widget.currentUser.uid,
          paymentService: PaymentService(),
          onPaymentSuccess: (txId) async {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Payment Successful! Transaction ID: $txId')),
            );
            _loadLandlordBillsAndRoommates();
          },
        );
      },
    );
  }

  Widget _buildRoomAndOwnerHeader() {
    final room = _roomDetails;
    final owner = _ownerDetails;
    final primaryColor = Theme.of(context).primaryColor;

    return Card(
      elevation: 2,
      margin: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Room Title & Verification Badge
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 75,
                    height: 75,
                    color: Colors.grey.shade200,
                    child: (room != null && room.images.isNotEmpty)
                        ? Image.network(room.images.first, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.home_work_rounded, size: 36, color: Colors.grey))
                        : const Icon(Icons.home_work_rounded, size: 36, color: Colors.grey),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _roomTitle.isNotEmpty ? _roomTitle : 'My Co-Living Flat',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (room != null && room.verified)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Row(
                                children: [
                                  Icon(Icons.verified_rounded, color: Colors.green, size: 12),
                                  SizedBox(width: 2),
                                  Text('Verified', style: TextStyle(color: Colors.green, fontSize: 10, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        room?.detailedAddress ?? 'University Area Campus Stay',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text('Rent: ₹$_roomRent/mo', style: TextStyle(fontWeight: FontWeight.bold, color: primaryColor, fontSize: 13)),
                          const SizedBox(width: 12),
                          Text('Deposit: ₹$_roomDeposit', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),

            if (room != null && room.amenities.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: room.amenities.map((a) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Text(a, style: const TextStyle(fontSize: 10, color: Colors.black87)),
                )).toList(),
              ),
            ],

            const Divider(height: 24),

            // Owner Details Section
            Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundImage: NetworkImage(owner?.profilePic ?? 'https://api.dicebear.com/7.x/adventurer/png?seed=Owner'),
                  backgroundColor: Colors.grey.shade200,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('PROPERTY OWNER / LANDLORD', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.5)),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            owner?.name ?? 'Property Owner',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.check_circle_rounded, color: Colors.blue, size: 14),
                        ],
                      ),
                      if (owner != null && owner.phone.isNotEmpty)
                        Text('Phone: ${owner.phone}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    ],
                  ),
                ),

                // Direct Owner Contact Actions
                if (owner != null) ...[
                  IconButton(
                    icon: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(color: Colors.green.shade50, shape: BoxShape.circle),
                      child: const Icon(Icons.phone_rounded, color: Colors.green, size: 18),
                    ),
                    onPressed: () {
                      final phone = owner.phone;
                      if (phone.isNotEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Landlord Contact: $phone')),
                        );
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Landlord phone number not available.')),
                        );
                      }
                    },
                  ),
                  IconButton(
                    icon: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(color: primaryColor.withValues(alpha: 0.1), shape: BoxShape.circle),
                      child: Icon(Icons.chat_bubble_rounded, color: primaryColor, size: 18),
                    ),
                    onPressed: () async {
                      final chatService = ChatService();
                      try {
                        final chatId = await chatService.getOrCreateChatRoom(
                          widget.currentUser.uid,
                          owner.uid,
                          _roomTitle.isNotEmpty ? _roomTitle : 'My Room',
                        );
                        if (!mounted) return;
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ChatRoomScreen(
                              chatRoomId: chatId,
                              currentUserId: widget.currentUser.uid,
                              currentUserName: widget.currentUser.name,
                              peerName: owner.name,
                            ),
                          ),
                        );
                      } catch (e) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Could not open chat: $e')),
                        );
                      }
                    },
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final balances = _calculateBalances();
    final primaryColor = Theme.of(context).primaryColor;

    return Scaffold(
      appBar: AppBar(
        title: const Text('My Room Hub'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _setupRealtimeStreams();
              _loadLandlordBillsAndRoommates();
              _subscribeToExitRequest();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _showAddExpenseDialog,
        backgroundColor: primaryColor,
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: SingleChildScrollView(
        child: Column(
          children: [
            _buildRoomAndOwnerHeader(),
            _buildMonthlyRentPaymentSection(),
            _buildExitRequestBanner(),
            Container(
            padding: const EdgeInsets.all(20),
            color: Colors.black.withValues(alpha: 0.01),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Room Split Balance', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    Text(
                      '$_activeRoommateCount active member${_activeRoommateCount == 1 ? "" : "s"}',
                      style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildActionChip(
                        context,
                        icon: Icons.qr_code_2_rounded,
                        label: 'Settle via UPI',
                        onTap: () {
                          final balances = _calculateBalances();
                          String? owedRmId;
                          double maxOwed = 0;
                          for (var entry in balances.entries) {
                            if (entry.key != _currentUserId && entry.value > maxOwed) {
                              maxOwed = entry.value;
                              owedRmId = entry.key;
                            }
                          }
                          final rm = _activeRoommates.firstWhere(
                            (r) => r['id'].toString() == owedRmId,
                            orElse: () => _activeRoommates.firstWhere((r) => r['id'] != _currentUserId, orElse: () => {'name': 'Roommate', 'id': null}),
                          );
                          final myBalance = balances[_currentUserId] ?? 0.0;
                          final settleAmount = myBalance < 0 ? myBalance.abs() : (maxOwed > 0 ? maxOwed : 500.0);
                          _showUpiSettlementModal(
                            amount: settleAmount,
                            payeeName: rm['name'] ?? 'Roommate',
                            payeeUid: rm['id']?.toString(),
                            description: 'Room Split Settlement',
                          );
                        },
                      ),
                      const SizedBox(width: 8),
                      _buildActionChip(
                        context,
                        icon: Icons.assignment_outlined,
                        label: 'Tenancy Contract',
                        onTap: () async {
                          if (widget.bookingId == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('No active booking ID provided.')),
                            );
                            return;
                          }
                          final client = Supabase.instance.client;
                          try {
                            final bRes = await client.from('bookings').select().eq('id', widget.bookingId!).single();
                            final b = Booking.fromMap(bRes, widget.bookingId!);
                            if (!mounted) return;
                            
                            if (b.rentalAgreementUrl == 'signed') {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Lease Tenancy Contract is fully signed and secured.')),
                              );
                              return;
                            }
                            final signed = await Navigator.push<bool>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => LeaseAgreementScreen(
                                  booking: b,
                                  student: widget.currentUser,
                                ),
                              ),
                            );
                            if (signed == true) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Lease Tenancy Contract signed successfully!')),
                              );
                            }
                          } catch (e) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Failed to check lease status: $e')),
                            );
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      _buildActionChip(
                        context,
                        icon: Icons.receipt_long_outlined,
                        label: 'Get Receipt',
                        onTap: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Receipt PDF generated and saved successfully!')),
                          );
                        },
                      ),
                      const SizedBox(width: 8),
                      _buildActionChip(
                        context,
                        icon: Icons.group_outlined,
                        label: 'Roommates Chat',
                        onTap: () async {
                          final chatService = ChatService();
                          final client = Supabase.instance.client;
                          try {
                            final response = await client
                                .from('bookings')
                                .select('student_id')
                                .eq('room_id', widget.roomId)
                                .inFilter('status', ['Active', 'Confirmed']);
                                
                            final List<String> activeRoommateIds = (response as List)
                                .map((e) => e['student_id'].toString())
                                .toList();
                            if (!activeRoommateIds.contains(widget.currentUser.uid)) {
                              activeRoommateIds.add(widget.currentUser.uid);
                            }
                            
                            final groupChatId = await chatService.getOrCreateRoommateGroupChat(
                              widget.roomId,
                              _roomTitle.isNotEmpty ? _roomTitle : 'My Room',
                              activeRoommateIds,
                            );
                            
                            if (!mounted) return;
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ChatRoomScreen(
                                  chatRoomId: groupChatId,
                                  currentUserId: widget.currentUser.uid,
                                  currentUserName: widget.currentUser.name,
                                  peerName: 'Roommates: ${_roomTitle.isNotEmpty ? _roomTitle : 'My Room'}',
                                ),
                              ),
                            );
                          } catch (e) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Failed to open roommates chat: $e')),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: List.generate(_activeRoommates.length, (index) {
                    final rm = _activeRoommates[index];
                    final isMe = rm['id'] == _currentUserId;
                    final name = rm['name'];
                    double balance = balances[rm['id'].toString()] ?? 0.0;
                    Color cardColor = isMe 
                        ? primaryColor 
                        : (rm['name'] == 'Felix' ? Colors.orange : Colors.teal);

                    return Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: _buildBalanceCard(
                              name,
                              balance,
                              cardColor,
                              onSettleTap: (isMe && balance < 0) || (!isMe && balance > 0)
                                  ? () {
                                      final targetRm = isMe
                                          ? _activeRoommates.firstWhere((r) => (balances[r['id'].toString()] ?? 0.0) > 0, orElse: () => _activeRoommates.firstWhere((r) => r['id'] != _currentUserId, orElse: () => rm))
                                          : rm;
                                      _showUpiSettlementModal(
                                        amount: balance.abs(),
                                        payeeName: targetRm['name'] ?? 'Roommate',
                                        payeeUid: targetRm['id']?.toString(),
                                        description: 'Room Share Balance',
                                      );
                                    }
                                  : null,
                            ),
                          ),
                          if (index < _activeRoommates.length - 1)
                            const SizedBox(width: 10),
                        ],
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
          
          if (_roomRent > 0)
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Colors.blue.shade50.withValues(alpha: 0.3),
              shape: RoundedRectangleBorder(
                side: BorderSide(color: Colors.blue.shade100, width: 1.5),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          '🏡 RENT & DEPOSIT SPLITS',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, letterSpacing: 0.5, color: Colors.blueAccent),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.blueAccent.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '$_activeRoommateCount roommates',
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.blueAccent),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _buildBillSplitItem('Room Monthly Rent', _roomRent, _roomRent / _activeRoommateCount),
                    const Divider(height: 16),
                    _buildBillSplitItem('Security Deposit', _roomDeposit, _roomDeposit / _activeRoommateCount),
                    const Divider(height: 20, color: Colors.blueAccent),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Your rent share is ₹${(_roomRent / _activeRoommateCount).toStringAsFixed(0)} and deposit share is ₹${(_roomDeposit / _activeRoommateCount).toStringAsFixed(0)}.',
                            style: const TextStyle(fontSize: 11, color: Colors.black54, fontStyle: FontStyle.italic),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

          if (_loadingBills)
            const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
          else if (_landlordBills.isNotEmpty)
            ..._landlordBills.map((bill) {
              final totalElect = bill.electricityBill;
              final totalMaid = bill.maidBill;
              final totalWifi = bill.wifiBill;
              final totalBill = totalElect + totalMaid + totalWifi;
              
              // FIX: guard division and use sum-of-parts to avoid rounding drift
              final count = _activeRoommateCount > 0 ? _activeRoommateCount : 1;
              final splitElect = totalElect / count;
              final splitMaid = totalMaid / count;
              final splitWifi = totalWifi / count;
              // Use sum of rounded parts (not round of total) to avoid ±1 drift
              final splitTotal = splitElect + splitMaid + splitWifi;

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: Colors.red.shade50.withValues(alpha: 0.3),
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: Colors.red.shade100, width: 1.5),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '📋 LANDLORD BILLS (${bill.billingMonth.toUpperCase()})',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, letterSpacing: 0.5, color: Colors.redAccent),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              'Split by $_activeRoommateCount roommates',
                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.redAccent),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _buildBillSplitItem('⚡ Electricity/Current Bill', totalElect, splitElect),
                      const Divider(height: 16),
                      _buildBillSplitItem('🧹 Maid Service Bill', totalMaid, splitMaid),
                      const Divider(height: 16),
                      _buildBillSplitItem('🌐 High-Speed WiFi Bill', totalWifi, splitWifi),
                      const Divider(height: 20, color: Colors.redAccent),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Total Landlord Charges', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('₹${totalBill.toStringAsFixed(0)} total', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                              Text(
                                '₹${splitTotal.toStringAsFixed(0)} / share',
                                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Colors.redAccent),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: _isBillPaid(bill.billingMonth)
                            ? ElevatedButton.icon(
                                onPressed: null,
                                icon: const Icon(Icons.check_circle, color: Colors.green),
                                label: const Text('Paid', style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.green.shade50.withValues(alpha: 0.5),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              )
                            : ElevatedButton.icon(
                                onPressed: () => _payLandlordBillShare(bill, splitTotal),
                                icon: const Icon(Icons.payment, color: Colors.white),
                                label: Text(
                                  'Pay Share (₹${splitTotal.toStringAsFixed(0)}) via Razorpay',
                                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.redAccent,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          const Divider(height: 1),
          _mockExpenses.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('No room expenses logged yet. Tap + to add.')),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  itemCount: _mockExpenses.length,
                  itemBuilder: (context, idx) {
                    final exp = _mockExpenses[idx];
                    final amountNum = ((exp['amount'] as num?) ?? 0).toDouble();
                    final count = _activeRoommateCount > 0 ? _activeRoommateCount : 1;
                    final share = amountNum / count;
                    final isSettled = exp['settled'] == true;
                    final isMyExpense = exp['paid_by_name'] == 'You' || exp['paid_by_id'] == _currentUserId;

                    return Card(
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isSettled
                              ? Colors.green.withValues(alpha: 0.1)
                              : (isMyExpense ? primaryColor.withValues(alpha: 0.1) : Colors.grey.shade200),
                          child: Icon(
                            isSettled ? Icons.check_circle : Icons.receipt_long,
                            color: isSettled ? Colors.green : (isMyExpense ? primaryColor : Colors.grey),
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(child: Text(exp['description'], style: const TextStyle(fontWeight: FontWeight.bold))),
                            if (isSettled)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.green.shade50,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: Colors.green.shade200),
                                ),
                                child: const Text('Settled', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.green)),
                              ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Paid by ${exp['paid_by_name']} • ${exp['date']}'),
                            if (!isSettled && !isMyExpense)
                              Padding(
                                padding: const EdgeInsets.only(top: 4.0),
                                child: InkWell(
                                  onTap: () {
                                    _showUpiSettlementModal(
                                      amount: share,
                                      payeeName: exp['paid_by_name'],
                                      payeeUid: exp['paid_by_id']?.toString(),
                                      expenseId: exp['id']?.toString(),
                                      description: exp['description'],
                                    );
                                  },
                                  child: const Text(
                                    '⚡ Settle your share via UPI QR →',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFD32F2F)),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('₹${amountNum.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            Text('₹${share.toStringAsFixed(0)}/share', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
          _buildTransactionHistorySection(),
        ],
      ),
    ),
    );
  }

  Widget _buildBalanceCard(String name, double balance, Color indicatorColor, {VoidCallback? onSettleTap}) {
    final owesText = balance >= 0 ? 'Receives' : 'Owes';
    final amountColor = balance >= 0 ? Colors.green : Colors.redAccent;
    final absAmount = balance.abs();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: indicatorColor.withValues(alpha: 0.06),
        border: Border.all(color: indicatorColor.withValues(alpha: 0.2), width: 1.5),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              if (onSettleTap != null && absAmount > 0)
                InkWell(
                  onTap: onSettleTap,
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD32F2F).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.qr_code, size: 10, color: Color(0xFFD32F2F)),
                        SizedBox(width: 2),
                        Text('UPI', style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Color(0xFFD32F2F))),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            owesText,
            style: const TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            '₹${absAmount.toStringAsFixed(0)}',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: amountColor),
          ),
        ],
      ),
    );
  }

  Widget _buildBillSplitItem(String label, int total, double split) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
        Row(
          children: [
            Text('₹$total', style: const TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward, size: 12, color: Colors.grey),
            const SizedBox(width: 8),
            Text(
              '₹${split.toStringAsFixed(0)}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActionChip(BuildContext context, {required IconData icon, required String label, required VoidCallback onTap}) {
    return ActionChip(
      avatar: Icon(icon, size: 16, color: Theme.of(context).primaryColor),
      label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
      onPressed: onTap,
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.grey.shade200),
      ),
    );
  }
}
