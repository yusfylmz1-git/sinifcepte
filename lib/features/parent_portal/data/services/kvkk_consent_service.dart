import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../../../core/storage/prefs_service.dart';

/// KVKK Açık Rıza ve İzin Kaydı Modeli
class ConsentLogModel {
  final String id;
  final String userId;
  final String consentVersion; // Örn: "v2.0"
  final DateTime consentedAt;
  final String deviceLocale;
  final List<String> scope; // ['veli_aydinlatma_metni', 'bildirim_izni', 'mesru_menfaat_egitim']

  const ConsentLogModel({
    required this.id,
    required this.userId,
    required this.consentVersion,
    required this.consentedAt,
    required this.deviceLocale,
    required this.scope,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'user_id': userId,
      'consent_version': consentVersion,
      'consented_at': consentedAt.toIso8601String(),
      'device_locale': deviceLocale,
      'scope': scope,
    };
  }

  factory ConsentLogModel.fromMap(Map<String, dynamic> map) {
    return ConsentLogModel(
      id: map['id']?.toString() ?? '',
      userId: map['user_id']?.toString() ?? '',
      consentVersion: map['consent_version']?.toString() ?? 'v1.0',
      consentedAt: DateTime.tryParse('${map['consented_at'] ?? ''}') ?? DateTime.now(),
      deviceLocale: map['device_locale']?.toString() ?? 'tr_TR',
      scope: (map['scope'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [],
    );
  }
}

/// Sistem Denetim Logu Modeli (Audit Log)
class AuditLogModel {
  final String id;
  final String actorId;
  final String actorRole; // 'teacher', 'parent', 'admin'
  final String action;    // 'token_generated', 'parent_linked', 'content_reported', etc.
  final String targetId;  // studentId, reportId, etc.
  final String? schoolId;
  final String? details;
  final DateTime timestamp;

  const AuditLogModel({
    required this.id,
    required this.actorId,
    required this.actorRole,
    required this.action,
    required this.targetId,
    this.schoolId,
    this.details,
    required this.timestamp,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'actor_id': actorId,
      'actor_role': actorRole,
      'action': action,
      'target_id': targetId,
      'school_id': schoolId,
      'details': details,
      'timestamp': timestamp.toIso8601String(),
    };
  }

  factory AuditLogModel.fromMap(Map<String, dynamic> map) {
    return AuditLogModel(
      id: map['id']?.toString() ?? '',
      actorId: map['actor_id']?.toString() ?? '',
      actorRole: map['actor_role']?.toString() ?? '',
      action: map['action']?.toString() ?? '',
      targetId: map['target_id']?.toString() ?? '',
      schoolId: map['school_id']?.toString(),
      details: map['details']?.toString(),
      timestamp: DateTime.tryParse('${map['timestamp'] ?? ''}') ?? DateTime.now(),
    );
  }
}

/// SınıfCepte - KVKK, Açık Rıza ve Denetim Kayıt Servisi (Audit Logging)
class KvkkConsentService {
  static const String _consentPrefKey = 'sinifcepte_kvkk_consents';
  static const String _auditPrefKey = 'sinifcepte_audit_logs';
  static const String currentConsentVersion = 'v2.0';

  /// 1. Veli Açık Rıza Onayını Kaydetme (KVKK Madde 5/2-c & 5/2-f Uyumlu)
  static Future<ConsentLogModel> recordConsent({
    required String userId,
    String consentVersion = currentConsentVersion,
    List<String> scope = const ['veli_aydinlatma_metni', 'bildirim_izni', 'mesru_menfaat_egitim'],
    String deviceLocale = 'tr_TR',
  }) async {
    try {
      final prefs = await PrefsService.instance();
      final rawList = prefs?.getStringList(_consentPrefKey) ?? [];

      final log = ConsentLogModel(
        id: 'consent_${DateTime.now().millisecondsSinceEpoch}',
        userId: userId,
        consentVersion: consentVersion,
        consentedAt: DateTime.now(),
        deviceLocale: deviceLocale,
        scope: scope,
      );

      rawList.add(jsonEncode(log.toMap()));
      if (prefs != null) {
        await prefs.setStringList(_consentPrefKey, rawList);
      }
      return log;
    } catch (e, stackTrace) {
      debugPrint('KvkkConsentService recordConsent hatası: $e\n$stackTrace');
      return ConsentLogModel(
        id: 'fallback_consent',
        userId: userId,
        consentVersion: consentVersion,
        consentedAt: DateTime.now(),
        deviceLocale: deviceLocale,
        scope: scope,
      );
    }
  }

  /// 2. Kullanıcının Güncel Rıza Verip Vermediğini Kontrol Etme
  static Future<bool> hasValidConsent(String userId) async {
    try {
      final prefs = await PrefsService.instance();
      final rawList = prefs?.getStringList(_consentPrefKey) ?? [];

      for (final raw in rawList.reversed) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final log = ConsentLogModel.fromMap(decoded);
          if (log.userId == userId && log.consentVersion == currentConsentVersion) {
            return true;
          }
        }
      }
      return false;
    } catch (e, stackTrace) {
      debugPrint('KvkkConsentService hasValidConsent hatası: $e\n$stackTrace');
      return false;
    }
  }

  /// 3. Denetim Logu (Audit Log) Yazma
  static Future<void> logAudit({
    required String actorId,
    required String actorRole,
    required String action,
    required String targetId,
    String? schoolId,
    String? details,
  }) async {
    try {
      final prefs = await PrefsService.instance();
      final rawList = prefs?.getStringList(_auditPrefKey) ?? [];

      final audit = AuditLogModel(
        id: 'audit_${DateTime.now().millisecondsSinceEpoch}',
        actorId: actorId,
        actorRole: actorRole,
        action: action,
        targetId: targetId,
        schoolId: schoolId,
        details: details,
        timestamp: DateTime.now(),
      );

      rawList.add(jsonEncode(audit.toMap()));
      if (prefs != null) {
        await prefs.setStringList(_auditPrefKey, rawList);
      }
    } catch (e, stackTrace) {
      debugPrint('KvkkConsentService logAudit hatası: $e\n$stackTrace');
    }
  }

  /// 4. Denetim Loglarını Getirme
  static Future<List<AuditLogModel>> getAuditLogs({int limit = 100}) async {
    try {
      final prefs = await PrefsService.instance();
      final rawList = prefs?.getStringList(_auditPrefKey) ?? [];
      final logs = <AuditLogModel>[];

      for (final raw in rawList.reversed) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            logs.add(AuditLogModel.fromMap(decoded));
            if (logs.length >= limit) break;
          }
        } catch (e) {
          debugPrint('KVKK günlüğü: okunamayan kayıt atlandı: $e');
        }
      }
      return logs;
    } catch (e, stackTrace) {
      debugPrint('KvkkConsentService getAuditLogs hatası: $e\n$stackTrace');
      return [];
    }
  }
}
