import 'package:cloud_firestore/cloud_firestore.dart' show GetOptions, Source;
import 'package:flutter/foundation.dart';
import '../../../../core/cloud/bulut_hatasi.dart';
import '../../../../core/cloud/cloud_ids.dart';
import '../../../../core/cloud/firestore_client.dart';
import '../models/parent_link_model.dart';
import '../models/parent_token_model.dart';

/// Buluttaki bir veli bağı ve dayandığı kodun özeti (öğretmen görünümü).
class BulutVeliBagi {
  const BulutVeliBagi({required this.bag, required this.codeHash});

  final ParentLinkModel bag;

  /// Bağın dayandığı kodun özeti; eski bağlarda boş olabilir.
  final String codeHash;
}

/// Bir veli bağının neden kapandığı (V9, 22 Aralık 2026).
///
/// Öğretmen bağı kapatırken `parent_link_endings` belgesine yazılır;
/// velinin ekranı genel "bağlantı kaldırılmış" yerine sebebi söyler.
enum BagKapanisSebebi {
  mezun('mezun'),
  nakil('nakil'),
  silindi('silindi'),
  kaldirildi('kaldirildi'),

  /// Okulda başka öğretmenin şubesine geçti (Ö5).
  subeDegisti('sube'),

  /// Öğretmen başka okula atandı (tayin, A4).
  tayin('tayin'),

  /// Sınıf devri (Ö10): bağ yeni öğretmene taşındı. Notu fonksiyon yazar.
  devredildi('devir'),

  /// Sınıf devri: öğrenci yeni listede eşleşmedi, bağ kapandı.
  devirKapandi('devir_kapandi'),

  /// Öğretmen kayıtları yeniledi (yeniden eşleştirme, A5): bağ aynı
  /// çocuğun yeni kaydına taşındı. Notu fonksiyon yazar. Kullanıcı kararı
  /// (23 Aralık 2026): veli hiçbir şey görmez; eski kayıt sessizce düşer.
  tasindi('tasindi');

  const BagKapanisSebebi(this.kod);
  final String kod;

  static BagKapanisSebebi? coz(String? kod) {
    for (final s in values) {
      if (s.kod == kod) return s;
    }
    return null;
  }
}

/// Velinin cihazındaki bir bağın buluttaki durumu (1 Aralık 2026).
enum BagDurumu {
  /// Bağ bulutta duruyor; yapılacak bir şey yok.
  buluttaVar,

  /// Bağ yalnız cihazdaydı; kayıtlı kodla buluta kuruldu.
  kuruldu,

  /// Bağ bulutta yok ve kurulamıyor: öğretmen kaldırmış ya da kod
  /// kapanmış. Veliye "yeni kod isteyin" denir.
  kaldirilmis,

  /// Bulut okunamadı (internet, oturum). Hiçbir şey değiştirilmez.
  okunamadi,
}

/// Bulut token doğrulama sonucu.
class CloudTokenLookup {
  final bool found;
  final String? classCloudId;
  final String? studentCloudId;
  final String? teacherUid;
  final String? schoolId;
  final String? schoolName;
  final String? className;
  final String? studentName;
  final int studentNumber;
  final String? secondFactorHash;
  final DateTime? expiresAt;
  final String status;
  final int linkedParentCount;
  final int maxLinkedParents;

  /// Kod OKUNAMADIYSA sebebi (`found` false iken anlamlı).
  ///
  /// Null ise kod bulutta yok demektir. Eskiden okuma hatası da "kod
  /// yok" sayılıyor ve veli doğru kodu girdiği hâlde "Geçersiz referans
  /// kodu" görüyordu.
  final BulutHatasi? hata;

  const CloudTokenLookup({
    required this.found,
    this.classCloudId,
    this.studentCloudId,
    this.teacherUid,
    this.schoolId,
    this.schoolName,
    this.className,
    this.studentName,
    this.studentNumber = 0,
    this.secondFactorHash,
    this.expiresAt,
    this.status = 'active',
    this.linkedParentCount = 0,
    this.maxLinkedParents = 2,
    this.hata,
  });

  static const CloudTokenLookup notFound = CloudTokenLookup(found: false);

  bool get isExpired =>
      expiresAt == null || DateTime.now().isAfter(expiresAt!);

  bool get isUsable =>
      found &&
      status == 'active' &&
      !isExpired &&
      linkedParentCount < maxLinkedParents;
}

/// Öğretmen ↔ veli arasındaki bulut köprüsü.
///
/// ## Zincirin kopuk halkası buradaydı
/// Token yalnızca öğretmenin cihazındaki `SharedPreferences`'ta tutulduğu
/// için veli başka bir telefondan kodu doğrulayamıyordu. Bu depo, kodu
/// iki cihazın da erişebildiği tek yere taşır.
///
/// ## Güvenlik: buluta düz kod yazılmaz
/// Doküman kimliği `SHA-256(kod)` değerinin kendisidir. Bunun iki faydası:
/// 1. Firestore'u ele geçiren biri bile kodları geri üretemez.
/// 2. Doğrulama sorgu (`where`) değil doğrudan `get()` olur — indeks
///    gerekmez ve **tek doküman okuması** eder (maliyet kararı).
///
/// Düz kod yalnızca öğretmenin cihazında ve paylaştığı kartta bulunur.
///
/// ## Öğrenci adı neden bulutta
/// Veli kodu girdiğinde "hangi çocuğu bağlıyorum?" onayını görmelidir.
/// Yalnızca ad ve sınıf yazılır; not, katılım, telefon gibi veriler
/// buluta **hiç çıkmaz** — onlar öğretmenin yerel SQLite'ında kalır.
class CloudTokenRepository {
  CloudTokenRepository({FirestoreClient? client})
      : _client = client ?? FirestoreClient.instance;

  final FirestoreClient _client;

  static const String _tokensCollection = 'parent_tokens';
  static const String _linksCollection = 'parent_links';
  static const String _classAccessCollection = 'parent_class_access';

  /// Kapanan bağın sebep notu (V9): `{parentUid}_{studentCloudId}`.
  static const String _endingsCollection = 'parent_link_endings';
  static const String _classRoomsCollection = 'class_rooms';

  String _tokenPath(String codeHash) => '$_tokensCollection/$codeHash';

  /// Öğretmen kod ürettiğinde bulut kaydını yazar.
  ///
  /// Yerel token zaten üretilmiştir; bu metot onu buluta yansıtır. Ağ yoksa
  /// `false` döner ve öğretmen uyarılır — kod yerelde durur ama veli
  /// bağlanamaz, bu yüzden sessizce geçilmemelidir.
  Future<bool> publishToken({
    required ParentTokenModel token,
    required String teacherUid,
    required String teacherName,
  }) async {
    await _client.ensureConfigured();
    if (!_client.isReady) return false;

    try {
      final classCloudId = CloudIds.classId(
        teacherUid: teacherUid,
        localClassId: token.classId,
      );
      final studentCloudId = CloudIds.studentId(
        teacherUid: teacherUid,
        localStudentId: token.studentId,
      );

      // Sınıf odası kaydı (veli duyuru/mesaj erişimi için gerekli).
      // Öğrenci listesi içermez — yalnızca sınıfın kimliği ve öğretmeni.
      final classRoomPath = '$_classRoomsCollection/$classCloudId';
      final tokenPath = _tokenPath(token.codeHash);

      // Sınıf öğretmeninin kadro satırı.
      //
      // Bu satır yazılmadığı için veli, sınıf öğretmenini kadroda
      // göremiyordu: kadro yalnızca `ensureClassRoom` çağrıldığında
      // (duyuru yayımlama veya branş öğretmeni ekleme) oluşuyordu.
      // Referans kodu üretmek tek başına yeterli olmalı — veli
      // bağlandığı anda en azından sınıf öğretmeniyle yazışabilmeli.
      final homeroomPath = '$classRoomPath/staff/$teacherUid';

      // Tek batch: sınıf odası + kadro + token birlikte yazılır
      // (maliyet kararı #7).
      return await _client.commitBatch({
        classRoomPath: {
          'classCloudId': classCloudId,
          'className': token.className,
          'schoolId': token.schoolId,
          'schoolName': token.schoolName,
          'teacherUid': teacherUid,
          'teacherName': teacherName,
          'updatedAt': DateTime.now().toIso8601String(),
        },
        homeroomPath: {
          'teacherUid': teacherUid,
          'teacherName': teacherName,
          'branch': 'Sınıf Öğretmeni',
          'isHomeroom': true,
          'updatedAt': DateTime.now().toIso8601String(),
        },
        tokenPath: {
          // DİKKAT: düz kod (token.code) buraya asla yazılmaz.
          'classCloudId': classCloudId,
          'studentCloudId': studentCloudId,
          'teacherUid': teacherUid,
          'schoolId': token.schoolId,
          'schoolName': token.schoolName,
          'className': token.className,
          'studentName': token.studentName,
          // `studentNumber` BİLEREK YAZILMIYOR.
          //
          // Bu belge `allow get: if request.auth != null` ile okunuyor
          // ve kimliği kodun hash'i. Kod uzayı küçük (sınıf etiketi
          // başına 10.000) ve tuz kaynak kodda açık; yani oturum açmış
          // biri hash'leri üretip belgeyi okuyabiliyor.
          //
          // Numara burada düz dursaydı İKİNCİ FAKTÖR aynı yanıttan
          // öğrenilirdi ve koruma tamamen işlevsiz olurdu (bağımsız
          // incelemede bildirildi, 19 Eylül 2026'da ölçüldü: tek
          // sınıfın kod uzayı 13 ms'de üretiliyor).
          //
          // `secondFactorHash` kalıyor: doğrulama onunla yapılıyor ve
          // hash'ten numara geri elde edilemez.
          'secondFactorHash': token.secondFactorHash,
          'expiresAt': token.expiresAt.toIso8601String(),
          'status': token.status,
          'linkedParentCount': token.linkedParentCount,
          'maxLinkedParents': token.maxLinkedParents,
          'createdAt': token.createdAt.toIso8601String(),
        },
      });
    } catch (e, stackTrace) {
      debugPrint('---------------- HATA DETAYI (CloudTokenRepository.publishToken) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $stackTrace');
      debugPrint('--------------------------------------------------------------------------------');
      return false;
    }
  }

  /// Veli tarafı: kod hash'inden token kaydını okur (tek doküman okuması).
  Future<CloudTokenLookup> lookupByCodeHash(String codeHash) async {
    try {
      final okuma = await _client.belgeOku(
        _tokenPath(codeHash),
        zamanAsimi: FirestoreClient.kullaniciYazmaSuresi,
      );
      if (okuma.hata != null) {
        return CloudTokenLookup(found: false, hata: okuma.hata);
      }
      final data = okuma.veri;
      if (data == null) return CloudTokenLookup.notFound;

      return CloudTokenLookup(
        found: true,
        classCloudId: data['classCloudId'] as String?,
        studentCloudId: data['studentCloudId'] as String?,
        teacherUid: data['teacherUid'] as String?,
        schoolId: data['schoolId'] as String?,
        schoolName: data['schoolName'] as String?,
        className: data['className'] as String?,
        studentName: data['studentName'] as String?,
        studentNumber: (data['studentNumber'] as num?)?.toInt() ?? 0,
        secondFactorHash: data['secondFactorHash'] as String?,
        expiresAt: DateTime.tryParse(data['expiresAt'] as String? ?? ''),
        status: data['status'] as String? ?? 'active',
        linkedParentCount: (data['linkedParentCount'] as num?)?.toInt() ?? 0,
        maxLinkedParents: (data['maxLinkedParents'] as num?)?.toInt() ?? 2,
      );
    } catch (e, stackTrace) {
      debugPrint('CloudTokenRepository.lookupByCodeHash hatası: $e\n$stackTrace');
      return CloudTokenLookup(found: false, hata: BulutHatasi.siniflandir(e));
    }
  }

  /// Doğrulama başarılı olduğunda veli–öğrenci bağını buluta yazar.
  ///
  /// Başarıda `null`, değilse sebebini döndürür. Üç yazma tek batch'te:
  /// 1. `parent_links/{uid}_{studentCloudId}` — bağın kendisi
  /// 2. `parent_class_access/{uid}_{classCloudId}` — duyuru okuma izni
  /// 3. token sayacı +1
  ///
  /// Token artık SİLİNMİYOR (eskiden son veli bağlanınca siliniyordu,
  /// maliyet kararı #6). Kural motoru veliye token üzerinde yalnız
  /// sayacı bir artırma izni veriyor; silme izni öğretmende. Belge
  /// birkaç yüz bayt, maliyeti yok denecek kadar az.
  Future<BulutHatasi?> commitParentLink({
    required String parentUid,
    required String parentName,
    required String relation,
    required CloudTokenLookup token,
    required String codeHash,
    // Veli bu numarayı bağlanırken ZATEN giriyor (ikinci faktör).
    //
    // Token belgesinden okunmuyor: orası kod tahminiyle okunabilen bir
    // yol ve numara düz dursaydı ikinci faktör aynı yanıttan
    // öğrenilirdi. Bağ belgesine yazmak meşru — o belge yalnızca
    // velinin kendisine ve öğretmene açık.
    required int studentNumber,
  }) async {
    if (token.studentCloudId == null || token.classCloudId == null) {
      return BulutHatasi.bilinmiyor;
    }

    try {
      // Velinin bu sınıfa erişim kaydı zaten var mı? (Aynı sınıfta ikinci
      // çocuk, 1 Aralık 2026.) Varsa yeniden yazılmaz: kural veliye yalnız
      // OLUŞTURMA izni veriyor, var olanı yazmak güncelleme sayılıp bütün
      // bağ batch'ini düşürüyordu ("Bağlantı kaydedilemedi, Kod: IZIN").
      final erisim = await _client.belgeOku(
        '$_classAccessCollection/${CloudIds.parentClassAccessId(parentUid: parentUid, classCloudId: token.classCloudId!)}',
        zamanAsimi: FirestoreClient.kullaniciYazmaSuresi,
      );
      if (erisim.hata != null) return erisim.hata;

      final writes = veliBagYazimlari(
        parentUid: parentUid,
        parentName: parentName,
        relation: relation,
        token: token,
        codeHash: codeHash,
        studentNumber: studentNumber,
        simdi: DateTime.now(),
        erisimVar: erisim.veri != null,
      );

      return await _client.topluYaz(
        writes,
        zamanAsimi: FirestoreClient.kullaniciYazmaSuresi,
      );
    } catch (e, stackTrace) {
      debugPrint('---------------- HATA DETAYI (CloudTokenRepository.commitParentLink) ----------------');
      debugPrint('Hata Mesajı : $e');
      debugPrint('Kod Satırı   : $stackTrace');
      debugPrint('------------------------------------------------------------------------------------');
      return BulutHatasi.siniflandir(e);
    }
  }

  /// Veli bağlanırken buluta tek batch'te gidecek yazımlar.
  ///
  /// Saf fonksiyon: kural testleri (`test_rules`) bu çıktının aynısını
  /// kural motoruna verir. Uygulamanın gönderdiği ile kuralın beklediği
  /// arasındaki uyumsuzluk böylece testte yakalanır.
  @visibleForTesting
  static Map<String, Map<String, dynamic>?> veliBagYazimlari({
    required String parentUid,
    required String parentName,
    required String relation,
    required CloudTokenLookup token,
    required String codeHash,
    required int studentNumber,
    required DateTime simdi,
    // Velinin bu sınıfa erişim kaydı zaten varsa (aynı sınıfta başka
    // çocuğu) erişim yazılmaz.
    bool erisimVar = false,
  }) {
    final studentCloudId = token.studentCloudId!;
    final classCloudId = token.classCloudId!;
    final linkId = CloudIds.parentLinkId(
      parentUid: parentUid,
      studentCloudId: studentCloudId,
    );
    final accessId = CloudIds.parentClassAccessId(
      parentUid: parentUid,
      classCloudId: classCloudId,
    );

    final now = simdi.toIso8601String();

    return <String, Map<String, dynamic>?>{
      '$_linksCollection/$linkId': {
        'parentUid': parentUid,
        'parentName': parentName,
        'relation': relation,
        'studentCloudId': studentCloudId,
        'studentName': token.studentName,
        'studentNumber': studentNumber,
        'classCloudId': classCloudId,
        'className': token.className,
        'schoolId': token.schoolId,
        'schoolName': token.schoolName,
        'teacherUid': token.teacherUid,
        'status': 'active',
        'linkedAt': now,
        // Kural motoru bağı bu kodla doğrular (`tokenGecerli`); yoksa
        // bağ reddedilir. 23 Kasım 2026'ya kadar yazılmıyordu.
        'codeHash': codeHash,
      },
      if (!erisimVar)
        '$_classAccessCollection/$accessId': {
          'parentUid': parentUid,
          'classCloudId': classCloudId,
          'studentCloudId': studentCloudId,
          'grantedAt': now,
        },
      // Sayaç yalnız bir artar; sınır kuralda da denetlenir.
      '$_tokensCollection/$codeHash': {
        'linkedParentCount': token.linkedParentCount + 1,
        'updatedAt': now,
      },
    };
  }

  /// Bekleyen işler için kod kapatma (A5): kod zaten yoksa iş tamamdır.
  ///
  /// Olmayan belgeyi silmeyi kural reddeder (`resource` boş); düz
  /// [revokeToken] bu yüzden her denemede "başarısız" derdi ve iş hiç
  /// bitmezdi. Önce okunur (1 okuma).
  Future<BulutHatasi?> koduKapat(String codeHash) async {
    if (codeHash.isEmpty) return null;
    final okunan = await _client.belgeOku(_tokenPath(codeHash));
    if (okunan.hata != null) return okunan.hata;
    if (okunan.veri == null) return null;
    return await revokeToken(codeHash) ? null : BulutHatasi.bilinmiyor;
  }

  /// Öğretmen kodu iptal ettiğinde bulut kaydını siler.
  Future<bool> revokeToken(String codeHash) async {
    await _client.ensureConfigured();
    if (!_client.isReady) return false;
    return _client.deleteDoc(_tokenPath(codeHash));
  }

  /// Bir sınıfa bağlı velileri BULUTTAN getirir.
  ///
  /// Öğretmenin mesaj kutusu bunu kullanır. Yerel `parent_links` deposu
  /// yalnızca velinin kendi cihazında dolu olduğu için öğretmen kimin
  /// bağlandığını oradan göremez — veli mesaj gönderiyor ama öğretmende
  /// hiçbir yerde görünmüyordu.
  Future<List<ParentLinkModel>> fetchClassParentLinks({
    required String classCloudId,
    required String teacherUid,
  }) async {
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null || classCloudId.isEmpty) return const [];

    try {
      final snap = await db
          .collection(_linksCollection)
          .where('classCloudId', isEqualTo: classCloudId)
          .where('teacherUid', isEqualTo: teacherUid)
          .limit(200)
          .get()
          .timeout(const Duration(seconds: 8));

      await _client.recordQueryReads(snap.docs.length);

      final result = snap.docs
          .map((d) => _bagModeli(d.id, d.data()))
.where((l) => l.status == 'active').toList();

      result.sort((a, b) => a.studentName.compareTo(b.studentName));
      return result;
    } catch (e, stackTrace) {
      debugPrint('fetchClassParentLinks hatası: $e\n$stackTrace');
      return const [];
    }
  }

  /// Buluttaki bağ belgesini modele çevirir.
  static ParentLinkModel _bagModeli(String id, Map<String, dynamic> data) {
    final studentCloudId = data['studentCloudId'] as String? ?? '';
    final classCloudId = data['classCloudId'] as String? ?? '';
    return ParentLinkModel(
      id: id,
      parentUserId: data['parentUid'] as String? ?? '',
      parentName: data['parentName'] as String? ?? '',
      studentId: CloudIds.localIdOf(studentCloudId) ?? 0,
      studentName: data['studentName'] as String? ?? '',
      studentNumber: (data['studentNumber'] as num?)?.toInt() ?? 0,
      schoolId: data['schoolId'] as String? ?? '',
      schoolName: data['schoolName'] as String? ?? '',
      classId: CloudIds.localIdOf(classCloudId) ?? 0,
      className: data['className'] as String? ?? '',
      relation: data['relation'] as String? ?? 'Veli',
      linkedAt:
          DateTime.tryParse(data['linkedAt'] as String? ?? '') ?? DateTime.now(),
      linkedViaTokenCode: '',
      status: data['status'] as String? ?? 'active',
      classCloudId: classCloudId,
      studentCloudId: studentCloudId,
      teacherUid: data['teacherUid'] as String? ?? '',
    );
  }

  /// Öğretmenin BÜTÜN veli bağları, silinmiş sınıflardakiler dahil.
  ///
  /// ## Neden (1 Aralık 2026)
  /// Sınıf silinince bağlar bulutta kalıyordu; öğretmen yalnız bugünkü
  /// sınıflarını sorguladığı için onları hiç göremiyor, veli o eski
  /// sınıfın kutusuna yazdıkça mesajlar kayboluyordu. Ayrıca öğrenci
  /// silinirken bağlar öğretmenin CİHAZINDA aranıyordu; bağ velinin
  /// cihazında tutulduğu için bulutta hiçbiri kaldırılmıyordu.
  ///
  /// Kural öğretmene yalnız `teacherUid == kendisi` sorgusunu açar.
  ///
  /// [sunucudan]: yalnız sunucudan oku (A5, 23 Aralık 2026). Çevrimdışı
  /// önbellek açık; internet yokken sorgu hata vermeden önbellekten (çoğu
  /// zaman BOŞ) dönüyordu. Öğrenci silinirken "kapatılacak bağ yok" sanılıp
  /// bağlar bulutta açık kalıyordu. Yaşam olayları bunu kullanır; okunamazsa
  /// iş bekleyen işlere yazılır.
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> ogretmeninBaglari(
    String teacherUid, {
    bool sunucudan = false,
  }) async {
    if (!CloudIds.isValidUid(teacherUid)) {
      return (baglar: const <BulutVeliBagi>[], hata: null);
    }
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) {
      return (baglar: const <BulutVeliBagi>[], hata: BulutHatasi.hazirDegil);
    }
    try {
      final snap = await db
          .collection(_linksCollection)
          .where('teacherUid', isEqualTo: teacherUid)
          .limit(500)
          .get(sunucudan ? const GetOptions(source: Source.server) : null)
          .timeout(const Duration(seconds: 8));
      await _client.recordQueryReads(snap.docs.length);
      return (
        baglar: [
          for (final d in snap.docs)
            if ((d.data()['status'] as String? ?? 'active') == 'active')
              BulutVeliBagi(
                bag: _bagModeli(d.id, d.data()),
                codeHash: d.data()['codeHash'] as String? ?? '',
              ),
        ],
        hata: null,
      );
    } catch (e, stackTrace) {
      debugPrint('ogretmeninBaglari hatası: $e\n$stackTrace');
      return (baglar: const <BulutVeliBagi>[], hata: BulutHatasi.siniflandir(e));
    }
  }

  /// Veli yönü: kapanan bağın sebep notu (V9). Not yoksa `sebep` boş.
  Future<({BagKapanisSebebi? sebep, BulutHatasi? hata})> bagKapanisi(String linkId) async {
    final okunan = await _client.belgeOku('$_endingsCollection/$linkId');
    if (okunan.hata != null) return (sebep: null, hata: okunan.hata);
    return (sebep: BagKapanisSebebi.coz(okunan.veri?['reason'] as String?), hata: null);
  }

  /// Veli yönü: sebep veliye söylendikten sonra not silinir (öğrenci adı
  /// bulutta gereksiz kalmasın).
  Future<bool> bagKapanisiniSil(String linkId) => _client.deleteDoc('$_endingsCollection/$linkId');

  /// Velinin buluttaki etkin bağları (A2, 1 Aralık 2026).
  ///
  /// Çocuk listesi yalnız telefondan okunuyordu: veli telefon değiştirince
  /// ya da uygulamayı silip kurunca bağlar bulutta durduğu hâlde çocukları
  /// görünmüyordu (VELI_BAG_TASARIMI V2). Kural velinin yalnız
  /// `parentUid == kendisi` sorgusunu açar; kural yayında değilken sorgu
  /// reddedilir ve hata döner, telefondaki liste aynen kullanılır.
  Future<({List<BulutVeliBagi> baglar, BulutHatasi? hata})> velininBaglari(
    String parentUid,
  ) async {
    if (!CloudIds.isValidUid(parentUid)) {
      return (baglar: const <BulutVeliBagi>[], hata: null);
    }
    await _client.ensureConfigured();
    final db = _client.db;
    if (db == null) {
      return (baglar: const <BulutVeliBagi>[], hata: BulutHatasi.hazirDegil);
    }
    try {
      final snap = await db
          .collection(_linksCollection)
          .where('parentUid', isEqualTo: parentUid)
          .limit(50)
          .get()
          .timeout(const Duration(seconds: 8));
      await _client.recordQueryReads(snap.docs.length);
      return (
        baglar: [
          for (final d in snap.docs)
            if ((d.data()['status'] as String? ?? 'active') == 'active')
              BulutVeliBagi(
                bag: _bagModeli(d.id, d.data()),
                codeHash: d.data()['codeHash'] as String? ?? '',
              ),
        ],
        hata: null,
      );
    } catch (e, stackTrace) {
      debugPrint('velininBaglari hatası: $e\n$stackTrace');
      return (baglar: const <BulutVeliBagi>[], hata: BulutHatasi.siniflandir(e));
    }
  }

  /// Öğretmen tek bir veliyi kaldırır (V6, 1 Aralık 2026).
  ///
  /// Kodun özeti bağ belgesinden okunur (1 okuma) ve kod da kapatılır:
  /// kod yanlış kişiye geçtiyse aynı kodla yeniden bağlanılmasın. Aynı
  /// kodla bağlı öteki velinin (anne/baba) bağı sürer.
  Future<BulutHatasi?> ogretmenBagiKaldir(
    ParentLinkModel bag, {
    required bool erisimKalsin,
  }) async {
    final okunan = await _client.belgeOku('$_linksCollection/${bag.id}');
    if (okunan.hata != null) return okunan.hata;
    final codeHash = okunan.veri?['codeHash'] as String? ?? '';
    return bagiKaldir(
      BulutVeliBagi(bag: bag, codeHash: codeHash),
      erisimKalsin: erisimKalsin,
      sebep: BagKapanisSebebi.kaldirildi,
    );
  }

  /// Öğretmen yönü: bir veli bağını buluttan kaldırır, kodunu kapatır.
  ///
  /// [erisimKalsin]: velinin aynı sınıfta başka çocuğu varsa sınıf
  /// erişimi (duyurular) silinmez; erişim belgesi veli+sınıf başına tek.
  ///
  /// Yazmalar AYRI gönderilir: silinecek belge yoksa kural `resource`
  /// boş olduğu için reddeder ve tek batch'te bağın silinmesini de
  /// düşürürdü. Bağın silinmesi esastır; öteki ikisi en iyi çabadır.
  /// Kod kapanmazsa velinin cihazı bağı aynı kodla yeniden kurardı.
  ///
  /// [sebep]: öğretmen kapatıyorsa veliye söylenecek sebep (V9). Not, bağ
  /// silindikten sonra en iyi çabayla yazılır; yazılamazsa veli genel
  /// uyarıyı görür. Veli kendi bağını kaldırırken sebep verilmez.
  Future<BulutHatasi?> bagiKaldir(
    BulutVeliBagi b, {
    required bool erisimKalsin,
    BagKapanisSebebi? sebep,
  }) async {
    final bag = b.bag;
    final hata = await _client.topluYaz({'$_linksCollection/${bag.id}': null});
    if (hata != null) return hata;
    final ogretmen = CloudIds.ownerUidOfStudent(bag.studentCloudId) ?? '';
    if (sebep != null && CloudIds.isValidUid(bag.parentUserId) && CloudIds.isValidUid(ogretmen)) {
      await _client.yaz(
        '$_endingsCollection/${bag.id}',
        {
          'parentUid': bag.parentUserId,
          'studentCloudId': bag.studentCloudId,
          'teacherUid': ogretmen,
          'studentName': bag.studentName,
          'reason': sebep.kod,
          'at': DateTime.now().toUtc().toIso8601String(),
        },
        merge: false,
      );
    }
    if (!erisimKalsin && bag.classCloudId.isNotEmpty) {
      await _client.deleteDoc(
        '$_classAccessCollection/${CloudIds.parentClassAccessId(parentUid: bag.parentUserId, classCloudId: bag.classCloudId)}',
      );
    }
    if (b.codeHash.isNotEmpty) await revokeToken(b.codeHash);
    return null;
  }

  /// Velinin cihazındaki bağı bulutla karşılaştırır.
  ///
  /// * Bulutta varsa: hiçbir şey yazılmaz (1 okuma).
  /// * Yalnız cihazdaysa ve kod saklıysa: eski sürümlerin sahte başarısı
  ///   (23 Kasım 2026); bağ kuralın kabul ettiği biçimde buluta kurulur.
  /// * Bulutta yoksa ve kurulamıyorsa: öğretmen kaldırmış ya da kod
  ///   kapanmış (1 Aralık 2026). Eskiden veli bu çocuğu görmeye devam
  ///   ediyor, yazdığı mesajlar kimseye ulaşmıyordu.
  /// * Bulut okunamazsa: hiçbir şey değiştirilmez.
  Future<BagDurumu> veliBaginiDenetle({
    required String parentUid,
    required String parentName,
    required String relation,
    required String studentCloudId,
    required int studentNumber,
    required String kod,
  }) async {
    if (!CloudIds.isValidUid(parentUid) || studentCloudId.isEmpty) {
      return BagDurumu.okunamadi;
    }

    final linkId = CloudIds.parentLinkId(
      parentUid: parentUid,
      studentCloudId: studentCloudId,
    );
    final bag = await _client.belgeOku('$_linksCollection/$linkId');
    if (bag.hata != null) return BagDurumu.okunamadi;
    if (bag.veri != null) return BagDurumu.buluttaVar;
    if (kod.isEmpty) return BagDurumu.kaldirilmis;

    final codeHash = ParentTokenModel.generateSha256(kod);
    final token = await lookupByCodeHash(codeHash);
    if (token.hata != null) return BagDurumu.okunamadi;
    // Kod kapanmış ya da başka öğrenciye ait: bağ kurulamaz.
    if (!token.found || token.studentCloudId != studentCloudId) {
      return BagDurumu.kaldirilmis;
    }

    final hata = await commitParentLink(
      parentUid: parentUid,
      parentName: parentName,
      relation: relation,
      token: token,
      codeHash: codeHash,
      studentNumber: studentNumber,
    );
    if (hata == null) return BagDurumu.kuruldu;
    // Kural reddi: kod iptal edilmiş ya da veli sınırı dolmuş.
    return hata == BulutHatasi.izin ? BagDurumu.kaldirilmis : BagDurumu.okunamadi;
  }

  /// Öğretmen yönü: veli bağını ve sınıf erişimini buluttan kaldırır.
  ///
  /// Öğrenci okuldan ayrıldığında (mezuniyet, başka okula nakil, kayıt
  /// silme) çağrılır. Yerel temizlik tek başına yetmez: bağ ve erişim
  /// kayıtları bulutta durduğu sürece veli duyuruları görmeye ve
  /// öğretmene yazmaya devam edebilirdi.
  ///
  /// İkisi tek batch'te silinir; yarım kalırsa veli sınıf duyurularını
  /// görmeye devam ederdi.
  Future<bool> unlinkParent({
    required String parentUid,
    required String studentCloudId,
    required String classCloudId,
  }) async {
    await _client.ensureConfigured();
    if (!_client.isReady) return false;

    try {
      final linkId = CloudIds.parentLinkId(
        parentUid: parentUid,
        studentCloudId: studentCloudId,
      );
      final accessId = CloudIds.parentClassAccessId(
        parentUid: parentUid,
        classCloudId: classCloudId,
      );

      return await _client.commitBatch(<String, Map<String, dynamic>?>{
        '$_linksCollection/$linkId': null,
        '$_classAccessCollection/$accessId': null,
      });
    } catch (e, stackTrace) {
      debugPrint('unlinkParent hatası: $e\n$stackTrace');
      return false;
    }
  }

  /// Velinin yalnızca sınıf erişimini değiştirir (şube değişikliği).
  ///
  /// Bağ korunur — çocuk aynı çocuktur — ama eski şubenin duyuruları
  /// kapanıp yenisi açılır. Aksi hâlde her şube değişikliğinde veliye
  /// yeniden kod dağıtmak gerekirdi.
  Future<bool> moveClassAccess({
    required String parentUid,
    required String studentCloudId,
    required String oldClassCloudId,
    required String newClassCloudId,
    required String newClassName,
  }) async {
    await _client.ensureConfigured();
    if (!_client.isReady) return false;
    if (oldClassCloudId == newClassCloudId) return true;

    try {
      final linkId = CloudIds.parentLinkId(
        parentUid: parentUid,
        studentCloudId: studentCloudId,
      );
      final oldAccessId = CloudIds.parentClassAccessId(
        parentUid: parentUid,
        classCloudId: oldClassCloudId,
      );
      final newAccessId = CloudIds.parentClassAccessId(
        parentUid: parentUid,
        classCloudId: newClassCloudId,
      );

      // commitBatch her yazmayı merge:true ile yapar; bu yüzden bağ
      // dokümanının yalnızca sınıf alanı güncellenir, diğerleri korunur.
      final writes = <String, Map<String, dynamic>?>{
        '$_classAccessCollection/$newAccessId': {
          'parentUid': parentUid,
          'classCloudId': newClassCloudId,
          'studentCloudId': studentCloudId,
          'grantedAt': DateTime.now().toIso8601String(),
        },
        '$_linksCollection/$linkId': <String, dynamic>{
          'classCloudId': newClassCloudId,
          'className': newClassName,
        },
      };
      if (oldAccessId != newAccessId) {
        writes['$_classAccessCollection/$oldAccessId'] = null;
      }
      return await _client.commitBatch(writes);
    } catch (e, stackTrace) {
      debugPrint('moveClassAccess hatası: $e\n$stackTrace');
      return false;
    }
  }

  /// Velinin bağlı olduğu çocuğun bulut kaydını okur (tek doküman).
  Future<ParentLinkModel?> readLink({
    required String parentUid,
    required String studentCloudId,
  }) async {
    await _client.ensureConfigured();
    if (!_client.isReady) return null;

    final linkId = CloudIds.parentLinkId(
      parentUid: parentUid,
      studentCloudId: studentCloudId,
    );
    final data = await _client.getDoc('$_linksCollection/$linkId');
    if (data == null) return null;

    return ParentLinkModel(
      id: linkId,
      parentUserId: parentUid,
      parentName: data['parentName'] as String? ?? '',
      studentId: CloudIds.localIdOf(studentCloudId) ?? 0,
      studentName: data['studentName'] as String? ?? '',
      studentNumber: (data['studentNumber'] as num?)?.toInt() ?? 0,
      schoolId: data['schoolId'] as String? ?? '',
      schoolName: data['schoolName'] as String? ?? '',
      classId: CloudIds.localIdOf(data['classCloudId'] as String? ?? '') ?? 0,
      className: data['className'] as String? ?? '',
      relation: data['relation'] as String? ?? 'Anne',
      linkedAt: DateTime.tryParse(data['linkedAt'] as String? ?? '') ?? DateTime.now(),
      linkedViaTokenCode: '',
      status: data['status'] as String? ?? 'active',
      classCloudId: data['classCloudId'] as String? ?? '',
      studentCloudId: studentCloudId,
      teacherUid: data['teacherUid'] as String? ?? '',
    );
  }
}
