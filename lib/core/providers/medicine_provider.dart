import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../models/medicine.dart';
import '../services/firestore_service.dart';
import '../services/notification_service.dart';
import '../utils/effective_uid.dart';
import 'user_provider.dart';

class MedicineProvider extends ChangeNotifier {
  // --- Daily reset utilities ---
  Timer? _midnightTimer;

  /// Returns today's date string in 'yyyy-MM-dd' format.
  String _todayKey() {
    final now = DateTime.now();
    return "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
  }

  /// Ensure each medicine has an entry for today with all selectedTimes set to 'Pending'.
  void _ensureTodayEntries() {
    final todayKey = _todayKey();
    bool updated = false;
    for (int i = 0; i < _medicines.length; i++) {
      final med = _medicines[i];
      if (!med.adherenceLogs.containsKey(todayKey)) {
        final newLogs = Map<String, Map<String, String>>.from(med.adherenceLogs);
        newLogs[todayKey] = { for (var t in med.selectedTimes) t: 'Pending' };
        _medicines[i] = med.copyWith(adherenceLogs: newLogs);
        updated = true;
      }
    }
    if (updated) {
      // Notify listeners; UI will treat missing today entry as pending.
      notifyListeners();
    }
  }

  /// Schedule a timer that fires at the next local midnight and then every 24 h.
  void _scheduleMidnightReset() {
    final now = DateTime.now();
    final tomorrowMidnight = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final initialDelay = tomorrowMidnight.difference(now);
    _midnightTimer?.cancel();
    _midnightTimer = Timer(initialDelay, () {
      _resetToday();
      // After the first trigger, set a periodic 24 h timer.
      _midnightTimer = Timer.periodic(const Duration(days: 1), (_) => _resetToday());
    });
  }

  /// Called at midnight to refresh today’s logs.
  void _resetToday() {
    _ensureTodayEntries();
  }

  final FirestoreService _firestoreService = FirestoreService();
  final NotificationService _notificationService = NotificationService();
  StreamSubscription<User?>? _authSubscription;
  UserProvider? _userProvider;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _medicinesSubscription;

  List<Medicine> _medicines = [];
  bool _isLoading = false;
  String? _errorMessage;

  String? _cachedEffectiveUid;
  bool _cachedHasPermission = false;
  bool _cachedSharingAllowed = true;

  /// Tracks the UID the current Firestore stream is subscribed to,
  /// so we can skip redundant re-subscriptions.
  String? _activeStreamUid;

  /// Medicine IDs with pending optimistic updates.
  /// The Firestore snapshot listener will preserve local state for these
  /// instead of overwriting with potentially stale server data.
  final Set<String> _pendingOptimisticIds = {};

  MedicineProvider() {
    _init();
    // Start daily reset timer after provider is created.
    _scheduleMidnightReset();
  }

  List<Medicine> get medicines => _medicines;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  double get adherenceRate {
    int totalScheduled = 0;
    int totalTaken = 0;
    for (final med in _medicines) {
      for (final dateLogs in med.adherenceLogs.values) {
        for (final status in dateLogs.values) {
          totalScheduled++;
          if (status == 'Taken') {
            totalTaken++;
          }
        }
      }
    }
    if (totalScheduled == 0) return 1.0;
    return totalTaken / totalScheduled;
  }

  void _init() {
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen((User? user) {
      if (user == null) {
        _unsubscribe();
        _medicines = [];
        _isLoading = false;
        notifyListeners();
        // Cancel midnight timer when signed out.
        _midnightTimer?.cancel();
        _midnightTimer = null;
      }
    });
  }

  void update(UserProvider userProvider) {
    _userProvider = userProvider;

    final newEffectiveUid = userProvider.isPartner ? userProvider.linkedMotherUid : userProvider.uid;
    final newHasPermission = userProvider.hasMedicinesPermission;
    final newSharingAllowed = userProvider.motherNotificationSettings?['sharingSettings']?['medicineReminders'] ?? true;

    if (_cachedEffectiveUid != newEffectiveUid || _cachedHasPermission != newHasPermission) {
      _cachedEffectiveUid = newEffectiveUid;
      _cachedHasPermission = newHasPermission;

      if (newHasPermission && newEffectiveUid != null && newEffectiveUid.isNotEmpty) {
        loadMedicines();
      } else {
        _unsubscribe();
        _medicines = [];
        _isLoading = false;
        notifyListeners();
      }
    } else if (userProvider.isPartner && _cachedSharingAllowed != newSharingAllowed) {
      _cachedSharingAllowed = newSharingAllowed;
      _syncLocalNotifications();
    }
  }

  /// Helper to get the active user ID
  String get _userId {
    return EffectiveUidProvider.getEffectiveUid();
  }

  void _unsubscribe() {
    _medicinesSubscription?.cancel();
    _medicinesSubscription = null;
  }

  Future<void> _syncLocalNotifications() async {
    if (_userProvider?.isPartner != true) return;

    // 1. Cancel all current notification IDs
    final List<int> idsToCancel = [];
    for (final med in _medicines) {
      idsToCancel.addAll(med.notificationIds);
    }
    if (idsToCancel.isNotEmpty) {
      await _notificationService.cancelNotifications(idsToCancel);
    }

    // 2. Check if sharing is allowed and permissions exist
    final sharingAllowed = _userProvider?.motherNotificationSettings?['sharingSettings']?['medicineReminders'] ?? true;
    final hasPermission = _userProvider?.hasMedicinesPermission ?? false;

    if (sharingAllowed && hasPermission) {
      // 3. Re-schedule upcoming active medicine reminders
      for (final med in _medicines) {
        if (med.reminderEnabled && !med.isExpired) {
          debugPrint('MedicineProvider: Partner scheduling reminders for ${med.medicineName}');
          await _notificationService.scheduleMedicineReminders(
            id: med.id,
            name: med.medicineName,
            dosage: med.dosage,
            times: med.selectedTimes,
            startDate: med.startDate,
            endDate: med.endDate,
            durationDays: med.durationDays,
          );
        }
      }
    }
  }

  /// Load medicines from Firestore in real-time.
  /// Guarded: will skip re-subscribing if a stream is already active for the same UID.
  Future<void> loadMedicines({bool forceReload = false}) async {
    final hasPermission = _userProvider?.hasMedicinesPermission ?? true;
    final uid = _userId;
    if (!hasPermission || uid.isEmpty) {
      _unsubscribe();
      _activeStreamUid = null;
      _medicines = [];
      _isLoading = false;
      notifyListeners();
      return;
    }

    // Skip if stream is already active for this UID (prevents redundant teardown)
    if (!forceReload && _medicinesSubscription != null && _activeStreamUid == uid) {
      return;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    _unsubscribe();
    _activeStreamUid = uid;

    final bool isPartner = _userProvider?.isPartner ?? false;
    // After establishing the stream, make sure today entries exist.
    // This will also trigger a UI refresh for the new day.
    _ensureTodayEntries();
    final String? connectionId = _userProvider?.linkedConnectionId;
    Query<Map<String, dynamic>> medicinesCollection;
    if (isPartner && connectionId != null && connectionId.isNotEmpty) {
      medicinesCollection = FirebaseFirestore.instance
          .collection('pregnancy_connections')
          .doc(connectionId)
          .collection('shared_medicines')
          .orderBy('createdAt', descending: true);
    } else {
      medicinesCollection = FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('medicines')
          .orderBy('createdAt', descending: true);
    }

    _medicinesSubscription = medicinesCollection.snapshots().listen((snapshot) {
      final serverMedicines = snapshot.docs.map((doc) {
        final data = doc.data();
        data['id'] = doc.id;
        return Medicine.fromJson(data);
      }).toList();

      // Merge: preserve local optimistic state for medicines with pending writes.
      // For all other medicines, accept the server version.
      final mergedMedicines = serverMedicines.map((serverMed) {
        if (_pendingOptimisticIds.contains(serverMed.id)) {
          // Keep the local optimistic version instead of the (possibly stale) server version
          final localIndex = _medicines.indexWhere((m) => m.id == serverMed.id);
          if (localIndex != -1) {
            return _medicines[localIndex];
          }
        }
        return serverMed;
      }).toList();

      // If this is the mother, defensively replicate to shared collection
      if (!(_userProvider?.isPartner ?? false) && connectionId != null && connectionId.isNotEmpty) {
        final batch = FirebaseFirestore.instance.batch();
        for (final med in mergedMedicines) {
          final docRef = FirebaseFirestore.instance
              .collection('pregnancy_connections')
              .doc(connectionId)
              .collection('shared_medicines')
              .doc(med.id);
          batch.set(docRef, med.toJson(), SetOptions(merge: true));
        }
        batch.commit().catchError((e) => debugPrint('MedicineProvider: Replication error $e'));
      }

      _medicines = mergedMedicines.where((m) => !m.id.contains('mock')).toList();
      _isLoading = false;
      _errorMessage = null;

      // Sync local notifications for Partner
      _syncLocalNotifications();

      notifyListeners();
    }, onError: (e) {
      _errorMessage = e.toString();
      _isLoading = false;
      notifyListeners();
      debugPrint('MedicineProvider stream error: $e');
    });
  }

  /// Add or update a medicine and coordinate reminders
  Future<void> saveMedicine(Medicine medicine) async {
    if (_userProvider?.role == 'partner') {
      throw Exception('Only Mother accounts can modify medicines.');
    }
    final hasPermission = _userProvider?.hasMedicinesPermission ?? true;
    final uid = _userId;
    if (!hasPermission || uid.isEmpty) return;

    _isLoading = true;
    notifyListeners();

    try {
      // 1. Manage notifications first (Cancel existing)
      final existingIndex = _medicines.indexWhere((m) => m.id == medicine.id);
      if (existingIndex != -1) {
        await _notificationService.cancelNotifications(_medicines[existingIndex].notificationIds);
      }

      // 2. Schedule new ones if enabled and not expired
      List<int> notificationIds = [];
      if (medicine.reminderEnabled && !medicine.isExpired) {
        notificationIds = await _notificationService.scheduleMedicineReminders(
          id: medicine.id,
          name: medicine.medicineName,
          dosage: medicine.dosage,
          times: medicine.selectedTimes,
          startDate: medicine.startDate,
          endDate: medicine.endDate,
          durationDays: medicine.durationDays,
        );
      }

      final updatedMedicine = medicine.copyWith(notificationIds: notificationIds);

      // 3. Save to mother collection
      await _firestoreService.saveMedicine(uid, updatedMedicine);

      // 4. Replicate to shared collection if mother has a connection
      if (!(_userProvider?.isPartner ?? false)) {
        final connectionId = _userProvider?.linkedConnectionId;
        if (connectionId != null && connectionId.isNotEmpty) {
          await FirebaseFirestore.instance
              .collection('pregnancy_connections')
              .doc(connectionId)
              .collection('shared_medicines')
              .doc(updatedMedicine.id)
              .set(updatedMedicine.toJson(), SetOptions(merge: true));
        }
      }
      
      _errorMessage = null;
    } catch (e) {
      _errorMessage = e.toString();
      debugPrint('MedicineProvider saveMedicine error: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Delete a medicine and cancel scheduled reminders
  Future<void> deleteMedicine(String id) async {
    if (_userProvider?.role == 'partner') {
      throw Exception('Only Mother accounts can modify medicines.');
    }
    final hasPermission = _userProvider?.hasMedicinesPermission ?? true;
    final uid = _userId;
    if (!hasPermission || uid.isEmpty) return;

    _isLoading = true;
    notifyListeners();

    try {
      final index = _medicines.indexWhere((m) => m.id == id);
      if (index != -1) {
        // 1. Cancel notifications
        await _notificationService.cancelNotifications(_medicines[index].notificationIds);
        
        // 2. Delete from mother collection
        await _firestoreService.deleteMedicine(uid, id);
        // 3. Delete from shared collection if mother
        if (!(_userProvider?.isPartner ?? false)) {
          final connectionId = _userProvider?.linkedConnectionId;
          if (connectionId != null && connectionId.isNotEmpty) {
            await FirebaseFirestore.instance
                .collection('pregnancy_connections')
                .doc(connectionId)
                .collection('shared_medicines')
                .doc(id)
                .delete();
          }
        }
      }
      _errorMessage = null;
    } catch (e) {
      _errorMessage = e.toString();
      debugPrint('MedicineProvider deleteMedicine error: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Update adherence logs and handle daily reminder dismissals if marked taken.
  /// Uses optimistic UI with rollback on Firestore failure.
  Future<void> updateAdherence(
    String medicineId,
    String dateStr,
    String timeLabel,
    String status,
  ) async {
    if (_userProvider?.role == 'partner') {
      throw Exception('Only Mother accounts can modify medicines.');
    }
    final hasPermission = _userProvider?.hasMedicinesPermission ?? true;
    final uid = _userId;
    if (!hasPermission || uid.isEmpty) return;

    final index = _medicines.indexWhere((m) => m.id == medicineId);
    if (index == -1) return;

    final medicine = _medicines[index];
    // Save original state for rollback
    final Medicine originalMedicine = medicine;

    final updatedLogs = Map<String, Map<String, String>>.from(medicine.adherenceLogs);
    if (!updatedLogs.containsKey(dateStr)) {
      updatedLogs[dateStr] = {};
    }
    
    final dayLogs = Map<String, String>.from(updatedLogs[dateStr]!);
    dayLogs[timeLabel] = status;
    updatedLogs[dateStr] = dayLogs;

    // If marked taken, cancel today's specific daily notification to dismiss it
    if (status == 'Taken') {
      try {
        final uniqueId = (medicine.id.hashCode + timeLabel.hashCode).abs() % 100000;
        final now = DateTime.now();
        final todayZero = DateTime(now.year, now.month, now.day);
        final startZero = DateTime(medicine.startDate.year, medicine.startDate.month, medicine.startDate.day);
        final dayOffset = todayZero.difference(startZero).inDays;

        if (dayOffset >= 0 && dayOffset < medicine.durationDays) {
          final todayNotificationId = uniqueId + dayOffset;
          await _notificationService.cancelNotifications([todayNotificationId]);
        }
      } catch (e) {
        debugPrint('MedicineProvider failed to cancel today\'s notification: $e');
      }
    }

    final updatedMedicine = medicine.copyWith(adherenceLogs: updatedLogs);
    
    // Mark this medicine as having a pending optimistic update.
    // This prevents the Firestore stream listener from overwriting it
    // with stale server data before the write is confirmed.
    _pendingOptimisticIds.add(medicineId);

    // Optimistic local state update for snappy UI feel
    _medicines[index] = updatedMedicine;
    notifyListeners();

    try {
      // Save changes to mother collection
      await _firestoreService.updateAdherence(uid, medicineId, updatedLogs);
      
      // Replicate adherence updates to shared collection if mother
      if (!(_userProvider?.isPartner ?? false)) {
        final connectionId = _userProvider?.linkedConnectionId;
        if (connectionId != null && connectionId.isNotEmpty) {
          await FirebaseFirestore.instance
              .collection('pregnancy_connections')
              .doc(connectionId)
              .collection('shared_medicines')
              .doc(medicineId)
              .update({'adherenceLogs': updatedLogs});
        }
      }
      _errorMessage = null;
    } catch (e) {
      // Rollback optimistic update on failure
      debugPrint('MedicineProvider updateAdherence remote save error: $e');
      final rollbackIndex = _medicines.indexWhere((m) => m.id == medicineId);
      if (rollbackIndex != -1) {
        _medicines[rollbackIndex] = originalMedicine;
      }
      _errorMessage = 'Failed to save medication status. Please try again.';
      notifyListeners();
    } finally {
      // Clear the pending flag so the next stream update can overwrite normally
      _pendingOptimisticIds.remove(medicineId);
      // After any adherence change, ensure today's entry exists (covers edge cases).
      _ensureTodayEntries();
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _unsubscribe();
    _midnightTimer?.cancel();
    super.dispose();
  }
}
