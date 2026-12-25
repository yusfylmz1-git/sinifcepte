import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../../core/cloud/bulut_hatasi.dart';
import '../../../../core/cloud/firestore_client.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../core/utils/turkish_text.dart';
import '../../../../data/models/class_model.dart';
import '../../../../data/models/student_model.dart';

/// Eski sınıfta velisi bağlı bir öğrenci (önizleme).
class DevirOgrencisi {
  const DevirOgrencisi({
    required this.eskiOgrenci,
    required this.okulNo,
    required this.ad,
    required this.veliSayisi,
  });

  final String eskiOgrenci;
  final int okulNo;
  final String ad;
  final int veliSayisi;

  factory DevirOgrencisi.json(Map<String, dynamic> j) => DevirOgrencisi(
        eskiOgrenci: j['eskiOgrenci'] as String? ?? '',
        okulNo: (j['okulNo'] as num?)?.toInt() ?? 0,
        ad: j['ad'] as String? ?? '',
        veliSayisi: (j['veliSayisi'] as num?)?.toInt() ?? 0,
      );
}

class DevirOnizleme {
  const DevirOnizleme({required this.sinifAdi, required this.eskiOgretmen, required this.ogrenciler});
  final String sinifAdi;
  final String eskiOgretmen;
  final List<DevirOgrencisi> ogrenciler;
}

class DevirSonucu {
  const DevirSonucu({required this.tasinan, required this.ogrenci, required this.kapanan});

  /// Taşınan veli bağı (anne ve baba ayrı sayılır).
  final int tasinan;
  final int ogrenci;

  /// Eşleşmediği için kapanan bağ.
  final int kapanan;
}

/// Bir öğrencinin velilerini taşıma isteği (A5, `functions/bag_tasima.js`).
///
/// Yeniden eşleştirmede [eski] ile [yeni] farklıdır (öğrenci telefonda yeni
/// kimlik aldı); şube taşımada aynıdır, yalnız [sinif] değişir.
class BagTasima {
  const BagTasima({
    required this.eski,
    required this.yeni,
    required this.sinif,
    required this.sinifAdi,
    this.ogrenciAdi = '',
    this.okulNo = 0,
  });

  final String eski;
  final String yeni;
  final String sinif;
  final String sinifAdi;
  final String ogrenciAdi;
  final int okulNo;

  Map<String, dynamic> toJson() => {
        'eski': eski,
        'yeni': yeni,
        'sinif': sinif,
        'sinifAdi': sinifAdi,
        if (ogrenciAdi.isNotEmpty) 'ogrenciAdi': ogrenciAdi,
        if (okulNo > 0) 'okulNo': okulNo,
      };

  factory BagTasima.json(Map<String, dynamic> j) => BagTasima(
        eski: j['eski'] as String? ?? '',
        yeni: j['yeni'] as String? ?? '',
        sinif: j['sinif'] as String? ?? '',
        sinifAdi: j['sinifAdi'] as String? ?? '',
        ogrenciAdi: j['ogrenciAdi'] as String? ?? '',
        okulNo: (j['okulNo'] as num?)?.toInt() ?? 0,
      );
}

/// Telefonda yapılan eşleştirme: okul numarası aynı ve soyadı tutmalı.
class DevirEslesmesi {
  const DevirEslesmesi({required this.eslesen, required this.eslesmeyen});
  final List<({DevirOgrencisi eski, StudentModel yeni})> eslesen;
  final List<DevirOgrencisi> eslesmeyen;
}

/// Eski sınıfın öğrencilerini yeni öğretmenin sınıfıyla eşleştirir.
///
/// Anahtar okul numarası (okulda tekildir; veli bağlanırken girdiği ve
/// kodun ikinci doğrulaması olan numara). Ad ikinci denetim: numara
/// tutup soyadı tutmazsa (yanlış numara girilmiş olabilir) eşleşmez.
/// Yeni öğretmenin öğrenci listesi buluta gönderilmez.
DevirEslesmesi devirEslestir(List<DevirOgrencisi> eski, List<StudentModel> yeni) {
  String duz(String s) => trFold(s).replaceAll(RegExp(r'\s+'), ' ').trim();
  final eslesen = <({DevirOgrencisi eski, StudentModel yeni})>[];
  final eslesmeyen = <DevirOgrencisi>[];
  final kullanilan = <int>{};
  for (final e in eski) {
    StudentModel? bulunan;
    for (final y in yeni) {
      if (y.id == null || kullanilan.contains(y.id) || y.schoolNumber != e.okulNo || e.okulNo <= 0) continue;
      final ad = duz(e.ad);
      final soyad = duz(y.lastName);
      if (ad.isEmpty || soyad.isEmpty || ad.endsWith(soyad) || ad == duz('${y.firstName} ${y.lastName}')) {
        bulunan = y;
        break;
      }
    }
    if (bulunan == null) {
      eslesmeyen.add(e);
    } else {
      kullanilan.add(bulunan.id!);
      eslesen.add((eski: e, yeni: bulunan));
    }
  }
  return DevirEslesmesi(eslesen: eslesen, eslesmeyen: eslesmeyen);
}

/// Sınıf devri (Ö10, 22 Aralık 2026): sınıf öğretmeni değişince veliler
/// yeni öğretmene taşınır. Bkz. `functions/devir.js`.
///
/// Fonksiyonlar `cloud_functions` paketi olmadan, çağrılabilir fonksiyonun
/// HTTP biçimiyle çağrılır (hesap silmedeki gibi).
class DevirDeposu {
  DevirDeposu({
    FirestoreClient? client,
    http.Client? istemci,
    Future<String?> Function()? kimlikJetonu,
    String? projeKimligi,
  })  : _client = client ?? FirestoreClient.instance,
        _istemci = istemci,
        _kimlikJetonu = kimlikJetonu ?? _firebaseJetonu,
        _projeKimligi = projeKimligi;

  final FirestoreClient _client;
  final http.Client? _istemci;
  final Future<String?> Function() _kimlikJetonu;
  final String? _projeKimligi;

  static const String bolge = 'europe-west1';
  static const Duration gecerlilik = Duration(days: 7);

  /// Karışmayan harf ve rakamlar (0/O, 1/I/L yok).
  static const String _alfabe = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  static Future<String?> _firebaseJetonu() async => FirebaseAuth.instance.currentUser?.getIdToken();

  /// "K7M2-9QPX" biçiminde yeni kod.
  static String yeniKod([Random? rastgele]) {
    final r = rastgele ?? Random.secure();
    final k = List.generate(8, (_) => _alfabe[r.nextInt(_alfabe.length)]).join();
    // denetim: substring — k bir üst satırda 8 harf üretildi.
    return '${k.substring(0, 4)}-${k.substring(4)}';
  }

  /// Büyük harf, yalnız harf ve rakam.
  static String duzle(String kod) =>
      // denetim: turkce-buyuk — devir kodu ASCII alfabeden; fonksiyon da düz büyük harf kullanır
      kod.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// Tuzsuz SHA-256: `functions/devir.js` `devirKoduOzeti` ile aynı.
  static String ozet(String kod) => sha256.convert(utf8.encode(duzle(kod))).toString();

  static String _anahtar(int sinifId) => 'devir_kodu_$sinifId';

  /// Eski öğretmen: devir kodu üretir ve bulutta yazar; kod bu telefonda da
  /// saklanır (yeniden açınca gösterilsin, iptal edilebilsin).
  Future<({String? kod, BulutHatasi? hata})> olustur({
    required ClassModel sinif,
    required String classCloudId,
    required String uid,
    required String ad,
    required String okulId,
  }) async {
    final kod = yeniKod();
    final hata = await _client.yaz(
      'class_handovers/${ozet(kod)}',
      {
        'fromUid': uid,
        'fromName': ad,
        'schoolId': okulId,
        'classCloudId': classCloudId,
        'className': sinif.name,
        'createdAt': FieldValue.serverTimestamp(),
        'status': 'acik',
      },
      merge: false,
      zamanAsimi: FirestoreClient.kullaniciYazmaSuresi,
    );
    if (hata != null) return (kod: null, hata: hata);
    final prefs = await PrefsService.instance();
    await prefs?.setString(
      _anahtar(sinif.id ?? 0),
      jsonEncode({'kod': kod, 'olusma': DateTime.now().toIso8601String()}),
    );
    return (kod: kod, hata: null);
  }

  /// Bu telefonda üretilmiş, süresi dolmamış kod.
  Future<({String kod, DateTime sonGun})?> etkinKod(int sinifId) async {
    final prefs = await PrefsService.instance();
    final ham = prefs?.getString(_anahtar(sinifId));
    if (ham == null) return null;
    try {
      final j = jsonDecode(ham) as Map<String, dynamic>;
      // denetim: parse — try içinde; bozuk kayıt "etkin kod yok" demek.
      final olusma = DateTime.parse(j['olusma'] as String);
      final sonGun = olusma.add(gecerlilik);
      if (DateTime.now().isAfter(sonGun)) return null;
      return (kod: j['kod'] as String, sonGun: sonGun);
    } catch (_) {
      return null;
    }
  }

  /// Eski öğretmen kodu iptal eder (bulutta silinir).
  Future<bool> iptal(int sinifId) async {
    final etkin = await etkinKod(sinifId);
    var tamam = true;
    if (etkin != null) tamam = await _client.deleteDoc('class_handovers/${ozet(etkin.kod)}');
    if (tamam) {
      final prefs = await PrefsService.instance();
      await prefs?.remove(_anahtar(sinifId));
    }
    return tamam;
  }

  /// Yeni öğretmen: kodla önizleme (hiçbir şey değişmez).
  Future<({DevirOnizleme? veri, String? hata})> onizle(String kod) async {
    final s = await _cagir('devirOnizle', {'kod': duzle(kod)});
    if (s.hata != null) return (veri: null, hata: s.hata);
    final r = s.sonuc!;
    return (
      veri: DevirOnizleme(
        sinifAdi: r['sinifAdi'] as String? ?? '',
        eskiOgretmen: r['eskiOgretmen'] as String? ?? '',
        ogrenciler: [
          for (final o in (r['ogrenciler'] as List? ?? const []))
            DevirOgrencisi.json(Map<String, dynamic>.from(o as Map)),
        ],
      ),
      hata: null,
    );
  }

  /// Yeni öğretmen: eşleşen çiftlerle taşıma.
  Future<({DevirSonucu? veri, String? hata})> uygula({
    required String kod,
    required String yeniSinif,
    required String yeniSinifAdi,
    required List<({String eski, String yeni})> eslesmeler,
  }) async {
    final s = await _cagir('devirUygula', {
      'kod': duzle(kod),
      'yeniSinif': yeniSinif,
      'yeniSinifAdi': yeniSinifAdi,
      'eslesmeler': [
        for (final e in eslesmeler) {'eski': e.eski, 'yeni': e.yeni},
      ],
    });
    if (s.hata != null) return (veri: null, hata: s.hata);
    final r = s.sonuc!;
    return (
      veri: DevirSonucu(
        tasinan: (r['tasinan'] as num?)?.toInt() ?? 0,
        ogrenci: (r['ogrenci'] as num?)?.toInt() ?? 0,
        kapanan: (r['kapanan'] as num?)?.toInt() ?? 0,
      ),
      hata: null,
    );
  }

  /// Öğretmenin kendi öğrencileri arasında veli taşıma (A5): yeniden
  /// eşleştirme ve şube taşıma. Aynı çağrı yolu, ayrı fonksiyon.
  ///
  /// [kalici]: sunucu isteği reddetti; yeniden denemek işe yaramaz.
  /// Değilse (internet yok, sunucu yanıt vermedi) iş sonra yeniden denenir.
  Future<({int tasinan, String? hata, bool kalici})> baglariTasi(List<BagTasima> tasimalar) async {
    if (tasimalar.isEmpty) return (tasinan: 0, hata: null, kalici: false);
    final s = await _cagir('baglariTasi', {
      'tasimalar': [for (final t in tasimalar) t.toJson()],
    });
    if (s.hata != null) return (tasinan: 0, hata: s.hata, kalici: s.kalici);
    return (tasinan: (s.sonuc!['tasinan'] as num?)?.toInt() ?? 0, hata: null, kalici: false);
  }

  /// Fonksiyonun hata kodunun öğretmene söylenen karşılığı.
  static String hataMetni(String? kod) => switch (kod) {
        'gecersiz-kod' => 'Devir kodu 8 harf ve rakamdan oluşur (ör. K7M2-9QPX).',
        'kod-yok' => 'Bu devir kodu bulunamadı. Kodu eski öğretmenden kontrol edin.',
        'kullanilmis' => 'Bu devir kodu kullanılmış ya da iptal edilmiş. Eski öğretmenden yeni kod isteyin.',
        'suresi-doldu' => 'Devir kodunun süresi dolmuş (7 gün). Eski öğretmenden yeni kod isteyin.',
        'kendi-kodu' => 'Kendi ürettiğiniz devir kodunu kullanamazsınız.',
        'farkli-okul' => 'Devir yalnız aynı okulun öğretmenleri arasında yapılır. Okul kaydınızı kontrol edin.',
        'gecersiz-sinif' || 'gecersiz-eslesme' || 'gecersiz-tasima' =>
          'Eşleşme listesi geçersiz. Sayfayı kapatıp yeniden deneyin.',
        'oda-yok' => 'Sınıfınızın bulut kaydı hazırlanamadı. İnternet bağlantınızı kontrol edip yeniden deneyin.',
        _ => 'Devir yapılamadı. Biraz sonra yeniden deneyin.',
      };

  Future<({Map<String, dynamic>? sonuc, String? hata, bool kalici})> _cagir(
    String ad,
    Map<String, dynamic> veri,
  ) async {
    final String? jeton;
    try {
      jeton = await _kimlikJetonu();
    } catch (e) {
      debugPrint('Devir: kimlik jetonu alınamadı: $e');
      return (
        sonuc: null,
        hata: 'Oturum doğrulanamadı. İnternet bağlantınızı kontrol edip yeniden deneyin.',
        kalici: false,
      );
    }
    if (jeton == null || jeton.isEmpty) {
      return (sonuc: null, hata: 'Google ile giriş yapmadan devir yapılamaz.', kalici: false);
    }
    final proje = _projeKimligi ?? Firebase.app().options.projectId;
    final istemci = _istemci ?? http.Client();
    try {
      final yanit = await istemci
          .post(
            Uri.parse('https://$bolge-$proje.cloudfunctions.net/$ad'),
            headers: {'Authorization': 'Bearer $jeton', 'Content-Type': 'application/json'},
            body: jsonEncode({'data': veri}),
          )
          .timeout(const Duration(seconds: 60));
      final govde = _json(yanit.body);
      if (yanit.statusCode == 200 && govde?['result'] is Map) {
        return (sonuc: Map<String, dynamic>.from(govde!['result'] as Map), hata: null, kalici: false);
      }
      final kod = (govde?['error']?['details'] as Map?)?['kod'] as String?;
      debugPrint('Devir $ad reddedildi (${yanit.statusCode}): ${yanit.body}');
      // 4xx: sunucu isteği reddetti (oturum hariç); 5xx: geçici.
      final kalici = yanit.statusCode >= 400 && yanit.statusCode < 500 && yanit.statusCode != 401;
      return (sonuc: null, hata: hataMetni(kod), kalici: kalici);
    } on TimeoutException {
      return (sonuc: null, hata: 'Sunucu zamanında yanıt vermedi. Yeniden deneyin.', kalici: false);
    } on SocketException {
      return (sonuc: null, hata: 'İnternet bağlantısı yok. Bağlanınca yeniden deneyin.', kalici: false);
    } catch (e) {
      debugPrint('Devir $ad hatası: $e');
      return (sonuc: null, hata: hataMetni(null), kalici: false);
    } finally {
      if (_istemci == null) istemci.close();
    }
  }

  static Map<String, dynamic>? _json(String metin) {
    try {
      final v = jsonDecode(metin);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }
}
