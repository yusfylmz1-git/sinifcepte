import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/cloud/cloud_ids.dart';
import '../../../../core/storage/prefs_service.dart';
import '../../../../data/repositories/class_repository.dart';
import '../../../../data/repositories/student_repository.dart';
import '../../../auth_profile/data/repositories/school_directory_repository.dart';
import '../repositories/cloud_communication_repository.dart';
import '../repositories/cloud_token_repository.dart';
import '../repositories/devir_deposu.dart';

/// İnternet yokken yarım kalan bir veli işi.
class BekleyenVeliIsi {
  const BekleyenVeliIsi({
    required this.kimlik,
    required this.tur,
    required this.uid,
    required this.veri,
    this.deneme = 0,
  });

  /// Bağları kapat + kodları düşür (silme, mezuniyet, nakil, şube, tayin).
  static const String kapat = 'kapat';

  /// Velileri taşı (şube taşıma, A5 fonksiyonu).
  static const String tasi = 'tasi';

  /// Eski okulun kadrolarından ve dizininden çık (tayin).
  static const String tayin = 'tayin';

  final String kimlik;
  final String tur;
  final String uid;
  final Map<String, dynamic> veri;
  final int deneme;

  BekleyenVeliIsi denendi() => BekleyenVeliIsi(kimlik: kimlik, tur: tur, uid: uid, veri: veri, deneme: deneme + 1);

  Map<String, dynamic> toJson() => {'kimlik': kimlik, 'tur': tur, 'uid': uid, 'veri': veri, 'deneme': deneme};

  factory BekleyenVeliIsi.json(Map<String, dynamic> j) => BekleyenVeliIsi(
        kimlik: j['kimlik'] as String? ?? '',
        tur: j['tur'] as String? ?? '',
        uid: j['uid'] as String? ?? '',
        veri: Map<String, dynamic>.from(j['veri'] as Map? ?? const {}),
        deneme: (j['deneme'] as num?)?.toInt() ?? 0,
      );
}

enum _Sonuc { tamam, tekrar, vazgec }

/// İnternet yokken yarım kalan veli işleri (A5, H9, 23 Aralık 2026).
///
/// ## Neden
/// Öğrenci silinir, mezun edilir, şubesi değişir ya da öğretmen tayin olursa
/// telefon önce kendi kaydını değiştirir, sonra bulutu. İnternet yoksa bulut
/// adımı düşüyor ve bir daha denenmiyordu: mezun ve tayinde öğrenci telefonda
/// kaldığı için hiçbir şey bunu yakalamıyor, veli bağı süresiz açık kalıyordu.
/// Ayrıca çevrimdışı önbellek yüzünden bağ sorgusu internetsizken hata
/// vermeden BOŞ dönüyor, "kapatılacak bağ yok" sanılıyordu.
///
/// ## Nasıl
/// Bulut adımı tamamlanamayınca bir iş telefona yazılır. Her iş tekrar
/// çalışınca zararsızdır: kapanmış bağ bulunmaz, silinmiş kod atlanır, taşınmış
/// bağ bir daha taşınmaz. Uygulama açılınca ve öne gelince yeniden denenir.
///
/// Kullanıcı kararı (23 Aralık 2026): bekleyen işler için ekranda satır ya da
/// sayaç yok. Öğretmen işlem anında tek sade cümle görür ("İnternet yok;
/// velilerin bağlantısı internet gelince kendiliğinden kapanacak").
class BekleyenVeliIsleri {
  BekleyenVeliIsleri({
    CloudTokenRepository? bulut,
    CloudCommunicationRepository? iletisim,
    DevirDeposu? tasima,
    SchoolDirectoryRepository? dizin,
    Future<List<int>> Function()? eskiOkulOgrencileri,
  })  : _bulut = bulut ?? CloudTokenRepository(),
        _iletisim = iletisim ?? CloudCommunicationRepository(),
        _tasima = tasima ?? DevirDeposu(),
        _dizin = dizin ?? SchoolDirectoryRepository(),
        _eskiOkulOgrencileri = eskiOkulOgrencileri ?? _eskiOkulOgrencileriniOku;

  final CloudTokenRepository _bulut;
  final CloudCommunicationRepository _iletisim;
  final DevirDeposu _tasima;
  final SchoolDirectoryRepository _dizin;
  final Future<List<int>> Function() _eskiOkulOgrencileri;

  static const String anahtar = 'bekleyen_veli_isleri_v1';
  static const String _mutabakatAnahtari = 'bekleyen_veli_mutabakat';
  static const Duration mutabakatAraligi = Duration(hours: 24);

  /// Aynı anda tek çalıştırıcı (açılış ile öne gelme çakışmasın).
  static bool _calisiyor = false;

  Future<List<BekleyenVeliIsi>> liste() async {
    final ham = (await PrefsService.instance())?.getString(anahtar);
    if (ham == null || ham.isEmpty) return [];
    try {
      return [
        for (final j in jsonDecode(ham) as List) BekleyenVeliIsi.json(Map<String, dynamic>.from(j as Map)),
      ];
    } catch (e) {
      debugPrint('Bekleyen veli işleri okunamadı: $e');
      return [];
    }
  }

  Future<void> _kaydet(List<BekleyenVeliIsi> isler) async {
    final prefs = await PrefsService.instance();
    if (isler.isEmpty) {
      await prefs?.remove(anahtar);
    } else {
      await prefs?.setString(anahtar, jsonEncode([for (final i in isler) i.toJson()]));
    }
  }

  static String _yeniKimlik() =>
      '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(1 << 32).toRadixString(36)}';

  Future<void> _ekle(String tur, String uid, Map<String, dynamic> veri) async {
    if (!CloudIds.isValidUid(uid)) return;
    final l = await liste();
    l.add(BekleyenVeliIsi(kimlik: _yeniKimlik(), tur: tur, uid: uid, veri: veri));
    await _kaydet(l);
    debugPrint('TESHIS bekleyen veli isi eklendi: $tur');
  }

  /// [ogrenciler] öğrenci bulut kimlikleri; [kodlar] kapatılacak kodların
  /// özetleri (öğrenci telefondan silinince özetler de kaybolur, burada
  /// saklanır).
  Future<void> kapatEkle({
    required String uid,
    required List<String> ogrenciler,
    BagKapanisSebebi? sebep,
    List<String> kodlar = const [],
  }) =>
      _ekle(BekleyenVeliIsi.kapat, uid, {
        'ogrenciler': ogrenciler,
        if (sebep != null) 'sebep': sebep.kod,
        'kodlar': [for (final k in kodlar) if (k.isNotEmpty) k],
      });

  /// [odalar]: taşımadan önce kurulacak sınıf odaları (classCloudId,
  /// className, teacherName, schoolId, schoolName).
  Future<void> tasiEkle({
    required String uid,
    required List<BagTasima> tasimalar,
    List<Map<String, String>> odalar = const [],
  }) =>
      _ekle(BekleyenVeliIsi.tasi, uid, {
        'tasimalar': [for (final t in tasimalar) t.toJson()],
        'odalar': odalar,
      });

  Future<void> tayinEkle({required String uid, required String eskiOkulId}) =>
      _ekle(BekleyenVeliIsi.tayin, uid, {'eskiOkulId': eskiOkulId});

  /// Bu öğretmenin bekleyen işlerini dener; kalan iş sayısını döndürür.
  ///
  /// Günde bir kez de eski okul sınıflarında açık kalmış bağları kapatır
  /// (kuyruk kaybolduysa: uygulama silinip yedekten kuruldu vb.).
  Future<int> calistir(String uid) async {
    if (!CloudIds.isValidUid(uid) || _calisiyor) return 0;
    _calisiyor = true;
    try {
      final benim = [for (final i in await liste()) if (i.uid == uid) i];

      var bagOkundu = false;
      List<BulutVeliBagi>? baglar;
      Future<List<BulutVeliBagi>?> baglariGetir() async {
        if (!bagOkundu) {
          bagOkundu = true;
          final s = await _bulut.ogretmeninBaglari(uid, sunucudan: true);
          baglar = s.hata == null ? [...s.baglar] : null;
        }
        return baglar;
      }

      final kalan = <BekleyenVeliIsi>[];
      for (final i in benim) {
        _Sonuc s;
        try {
          s = await _yurut(i, baglariGetir);
        } catch (e, st) {
          debugPrint('Bekleyen veli işi hatası (${i.tur}): $e\n$st');
          s = _Sonuc.tekrar;
        }
        if (s == _Sonuc.tekrar) kalan.add(i.denendi());
        if (s == _Sonuc.vazgec) debugPrint('Bekleyen veli işi bırakıldı (${i.tur}): sunucu reddetti');
      }

      // Çalışırken yeni iş eklenmiş olabilir: yalnız işlenenler çıkarılır.
      final islenen = {for (final i in benim) i.kimlik};
      final guncel = [
        for (final i in await liste()) if (!islenen.contains(i.kimlik)) i,
        ...kalan,
      ];
      await _kaydet(guncel);

      if (kalan.isEmpty) await _eskiOkulMutabakati(uid, baglariGetir);
      if (benim.isNotEmpty) {
        debugPrint('TESHIS bekleyen veli isleri: denenen=${benim.length} kalan=${kalan.length}');
      }
      return kalan.length;
    } finally {
      _calisiyor = false;
    }
  }

  Future<_Sonuc> _yurut(BekleyenVeliIsi i, Future<List<BulutVeliBagi>?> Function() baglariGetir) async {
    switch (i.tur) {
      case BekleyenVeliIsi.kapat:
        final baglar = await baglariGetir();
        if (baglar == null) return _Sonuc.tekrar;
        final ogrenciler = {for (final o in (i.veri['ogrenciler'] as List? ?? const [])) '$o'};
        final hata = await _kapat(
          baglar,
          ogrenciler,
          BagKapanisSebebi.coz(i.veri['sebep'] as String?),
        );
        var kodHatasi = false;
        for (final k in (i.veri['kodlar'] as List? ?? const [])) {
          if (await _bulut.koduKapat('$k') != null) kodHatasi = true;
        }
        return hata || kodHatasi ? _Sonuc.tekrar : _Sonuc.tamam;

      case BekleyenVeliIsi.tasi:
        final uid = i.uid;
        for (final o in (i.veri['odalar'] as List? ?? const [])) {
          final oda = Map<String, dynamic>.from(o as Map);
          final ok = await _iletisim.ensureClassRoom(
            classCloudId: oda['classCloudId'] as String? ?? '',
            className: oda['className'] as String? ?? '',
            teacherUid: uid,
            teacherName: oda['teacherName'] as String? ?? '',
            schoolId: oda['schoolId'] as String? ?? '',
            schoolName: oda['schoolName'] as String? ?? '',
          );
          if (!ok) return _Sonuc.tekrar;
        }
        final tasimalar = [
          for (final t in (i.veri['tasimalar'] as List? ?? const []))
            BagTasima.json(Map<String, dynamic>.from(t as Map)),
        ];
        final r = await _tasima.baglariTasi(tasimalar);
        if (r.hata == null) return _Sonuc.tamam;
        return r.kalici ? _Sonuc.vazgec : _Sonuc.tekrar;

      case BekleyenVeliIsi.tayin:
        final okul = i.veri['eskiOkulId'] as String? ?? '';
        final kadrolar = await _iletisim.fetchMyStaffClasses(i.uid, sunucudan: true);
        var hata = false;
        for (final k in kadrolar) {
          if (k.schoolId.isNotEmpty && k.schoolId != okul) continue;
          if (!await _iletisim.kadrodanCik(classCloudId: k.classCloudId, teacherUid: i.uid)) hata = true;
        }
        if (okul.isNotEmpty && !await _dizin.dizindenCik(teacherUid: i.uid, schoolId: okul)) hata = true;
        return hata ? _Sonuc.tekrar : _Sonuc.tamam;

      default:
        return _Sonuc.vazgec;
    }
  }

  /// Öğrencilerin bağlarını kapatır; kapananlar listeden düşer (sonraki iş
  /// aynı bağı yeniden kapatmaya çalışmasın). Hata olduysa true.
  Future<bool> _kapat(List<BulutVeliBagi> baglar, Set<String> ogrenciler, BagKapanisSebebi? sebep) async {
    var hata = false;
    final kapanacak = [for (final b in baglar) if (ogrenciler.contains(b.bag.studentCloudId)) b];
    for (final b in kapanacak) {
      // Velinin aynı sınıfta kapanmayan başka çocuğu varsa duyuru erişimi kalır.
      final kardes = baglar.any((o) =>
          o.bag.parentUserId == b.bag.parentUserId &&
          o.bag.classCloudId == b.bag.classCloudId &&
          !ogrenciler.contains(o.bag.studentCloudId));
      final h = await _bulut.bagiKaldir(b, erisimKalsin: kardes, sebep: sebep);
      if (h == null) {
        baglar.remove(b);
      } else {
        hata = true;
      }
    }
    return hata;
  }

  /// Eski okul sınıflarında açık kalmış bağlar (günde bir, yalnız eski okul
  /// sınıfı varsa).
  Future<void> _eskiOkulMutabakati(String uid, Future<List<BulutVeliBagi>?> Function() baglariGetir) async {
    try {
      final prefs = await PrefsService.instance();
      final son = DateTime.tryParse(prefs?.getString(_mutabakatAnahtari) ?? '');
      if (son != null && DateTime.now().difference(son) < mutabakatAraligi) return;
      final yerel = await _eskiOkulOgrencileri();
      final ogrenciler = {
        for (final id in yerel) CloudIds.studentId(teacherUid: uid, localStudentId: id),
      };
      if (ogrenciler.isNotEmpty) {
        final baglar = await baglariGetir();
        if (baglar == null) return;
        if (await _kapat(baglar, ogrenciler, BagKapanisSebebi.tayin)) return;
      }
      await prefs?.setString(_mutabakatAnahtari, DateTime.now().toIso8601String());
    } catch (e) {
      debugPrint('Eski okul mutabakatı hatası: $e');
    }
  }

  /// Telefondaki eski okul sınıflarının öğrenci kimlikleri.
  static Future<List<int>> _eskiOkulOgrencileriniOku() async {
    final sonuc = <int>[];
    for (final c in await ClassRepository().getAllClasses()) {
      if (!c.eskiOkulda || c.id == null) continue;
      for (final o in await StudentRepository().getStudentsByClassId(c.id!)) {
        if (o.id != null) sonuc.add(o.id!);
      }
    }
    return sonuc;
  }
}

final bekleyenVeliIsleriProvider = Provider<BekleyenVeliIsleri>((ref) => BekleyenVeliIsleri());
