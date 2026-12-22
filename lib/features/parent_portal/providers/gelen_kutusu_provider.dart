import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/cloud/cloud_ids.dart';
import '../../auth_profile/data/services/teacher_identity.dart';
import '../../auth_profile/providers/teacher_profile_provider.dart';
import '../../../data/models/class_model.dart';
import '../../../data/models/student_model.dart';
import '../../../data/repositories/class_repository.dart';
import '../../../data/repositories/student_repository.dart';
import '../../classes/providers/class_provider.dart';
import '../data/gelen_kutusu.dart';
import '../data/repositories/cloud_communication_repository.dart';
import '../data/repositories/cloud_token_repository.dart';
import '../data/repositories/devir_deposu.dart';
import 'cloud_communication_provider.dart';
import 'parent_token_provider.dart';

/// Gelen kutusundaki bir sınıf: rehberlik sınıfım ya da kadrosunda
/// olduğum (başka öğretmenin) sınıfı.
class GelenKutusuSinifi {
  final String classCloudId;
  final String ad;
  final bool kendi;
  final String aciklama;

  const GelenKutusuSinifi({
    required this.classCloudId,
    required this.ad,
    required this.kendi,
    required this.aciklama,
  });
}

/// Bir sınıftaki bekleyen randevu (yanıtlamak için sınıf kimliği gerekir).
typedef SinifRandevusu = ({String classCloudId, CloudAppointment randevu});

/// Bir sınıftaki "görüldü" denmemiş veli bildirimi.
typedef SinifBildirimi = ({String classCloudId, CloudStatusReport bildirim});

class GelenKutusuDurumu {
  final bool bulutVar;
  final List<GelenKutusuSinifi> siniflar;
  final List<SohbetOzeti> sohbetler;
  final List<SinifRandevusu> randevular;
  final List<SinifBildirimi> bildirimler;

  /// Telefonda artık olmayan (silinmiş) sınıf kayıtlarının yazışmaları
  /// (1 Aralık 2026). Gelen kutusunda değil, "Eski kayıtlar" ekranında
  /// görünür; veli oraya yazdıysa mesaj kaybolmasın diye okunur.
  final List<SohbetOzeti> eskiSohbetler;

  /// En az bir sınıf okunamadı (internet yok vb.).
  final bool eksik;

  const GelenKutusuDurumu({
    required this.bulutVar,
    required this.siniflar,
    required this.sohbetler,
    required this.randevular,
    required this.bildirimler,
    required this.eksik,
    this.eskiSohbetler = const [],
  });

  static const bulutsuz = GelenKutusuDurumu(
    bulutVar: false,
    siniflar: [],
    sohbetler: [],
    randevular: [],
    bildirimler: [],
    eksik: false,
  );

  int get okunmamisMesaj => sohbetler.fold(0, (t, s) => t + s.okunmamis);
  int get eskiOkunmamis => eskiSohbetler.fold(0, (t, s) => t + s.okunmamis);
  int get rozet => okunmamisMesaj + eskiOkunmamis + randevular.length + bildirimler.length;

  String sinifAdi(String classCloudId) =>
      siniflar.where((s) => s.classCloudId == classCloudId).firstOrNull?.ad ?? '';
}

/// Randevu bu öğretmene mi istenmiş?
///
/// Yeni taleplerde `teacherUid` var; eski taleplerde yalnız öğretmen adı.
/// Adı da boş eski bir talep sınıf öğretmeninindir.
bool randevuBanaMi(CloudAppointment a, {required String uid, required String ad, required bool kendiSinifim}) {
  if (a.teacherUid.isNotEmpty) return a.teacherUid == uid;
  if (a.teacherName.isNotEmpty) return a.teacherName == ad;
  return kendiSinifim;
}

/// Öğretmenin buluttaki veli bağları ve bunlardan telefonda karşılığı
/// olmayanlar.
class SahipsizBaglar {
  const SahipsizBaglar({required this.hepsi, required this.sahipsiz});

  final List<BulutVeliBagi> hepsi;

  /// Telefonda artık olmayan öğrenciye (silinmiş sınıf ya da öğrenci)
  /// bağlı olanlar.
  final List<BulutVeliBagi> sahipsiz;

  static const bos = SahipsizBaglar(hepsi: [], sahipsiz: []);
}

/// Telefonda karşılığı olmayan veli bağları (1 Aralık 2026).
///
/// Sınıf silinince bağlar bulutta kalıyordu: veli silinmiş sınıfın
/// kutusuna yazıyor, öğretmen o kutuyu hiç okumadığı için mesajlar
/// kayboluyordu. Bu liste gelen kutusunda uyarı olarak görünür; eski
/// sınıfın mesajları da okunur. Oturum başına bir sorgu (bağ sayısı kadar
/// okuma); kaldırma sonrası yenilenir.
final sahipsizVeliBaglariProvider = FutureProvider<SahipsizBaglar>((ref) async {
  final uid = TeacherIdentity.resolve(ref.watch(teacherProfileProvider));
  if (!CloudIds.isValidUid(uid)) return SahipsizBaglar.bos;
  final sonuc = await ref.watch(cloudTokenRepositoryProvider).ogretmeninBaglari(uid);
  if (sonuc.hata != null) return SahipsizBaglar.bos;
  final kimlikler = await StudentRepository().tumOgrenciKimlikleri();
  final mevcut = {
    for (final id in kimlikler) CloudIds.studentId(teacherUid: uid, localStudentId: id),
  };
  final sahipsiz = [
    for (final b in sonuc.baglar)
      if (!mevcut.contains(b.bag.studentCloudId)) b,
  ];
  debugPrint('TESHIS sahipsiz baglar: toplam=${sonuc.baglar.length} '
      'sahipsiz=${[for (final b in sahipsiz) b.bag.studentCloudId]}');
  return SahipsizBaglar(hepsi: sonuc.baglar, sahipsiz: sahipsiz);
});

/// Eski kayıtlardan telefonda yeni kaydı bulunan öğrenciler (A5).
class YenidenEslestirme {
  const YenidenEslestirme({required this.eslesen, required this.eslesmeyenBaglar});

  /// Eski öğrenci kimliği (bulut) → telefondaki yeni kayıt ve sınıfı.
  final List<({DevirOgrencisi eski, StudentModel yeni, ClassModel sinif})> eslesen;

  /// Eşleşmeyen öğrencilere bağlı veliler (kaldırılır, yeni kod verilir).
  final List<BulutVeliBagi> eslesmeyenBaglar;

  static const bos = YenidenEslestirme(eslesen: [], eslesmeyenBaglar: []);
}

/// Yeniden eşleştirme önerisi (Ö3, H2; A5, 23 Aralık 2026).
///
/// Telefon yedeksiz değişince ya da sınıf silinip Excel'den yeniden
/// yüklenince öğrenciler yeni kimlik alır; veliler eski kimliğe bağlı kalır
/// ("Eski kayıtlar"). Telefondaki öğrenciler arasında okul numarası ve adla
/// eşleşen bulunur (devirdeki kural, `devirEslestir`). Öğrenci listesi
/// buluta gitmez; buluta yalnız kimlik çiftleri gider.
final yenidenEslestirmeProvider = FutureProvider<YenidenEslestirme>((ref) async {
  final baglar = await ref.watch(sahipsizVeliBaglariProvider.future);
  if (baglar.sahipsiz.isEmpty) return YenidenEslestirme.bos;

  final eskiler = <String, DevirOgrencisi>{};
  for (final b in baglar.sahipsiz) {
    final o = eskiler[b.bag.studentCloudId];
    eskiler[b.bag.studentCloudId] = DevirOgrencisi(
      eskiOgrenci: b.bag.studentCloudId,
      okulNo: b.bag.studentNumber,
      ad: b.bag.studentName,
      veliSayisi: (o?.veliSayisi ?? 0) + 1,
    );
  }

  // Eski okul sınıfları aday değildir (veli bölümü kapalı).
  final siniflar = <int, ClassModel>{};
  final ogrenciler = <StudentModel>[];
  try {
    for (final c in await ClassRepository().getAllClasses()) {
      if (c.id == null || c.eskiOkulda) continue;
      siniflar[c.id!] = c;
      ogrenciler.addAll(await StudentRepository().getStudentsByClassId(c.id!));
    }
  } catch (e) {
    debugPrint('Yeniden eşleştirme: telefon kayıtları okunamadı ($e)');
    return YenidenEslestirme(eslesen: const [], eslesmeyenBaglar: baglar.sahipsiz);
  }

  final sonuc = devirEslestir(eskiler.values.toList(), ogrenciler);
  final eslesen = [
    for (final e in sonuc.eslesen)
      if (siniflar[e.yeni.classId] case final sinif?) (eski: e.eski, yeni: e.yeni, sinif: sinif),
  ];
  final tasinacak = {for (final e in eslesen) e.eski.eskiOgrenci};
  return YenidenEslestirme(
    eslesen: eslesen,
    eslesmeyenBaglar: [
      for (final b in baglar.sahipsiz)
        if (!tasinacak.contains(b.bag.studentCloudId)) b,
    ],
  );
});

/// Telefonda karşılığı olmayan bağları kaldırır (kodlarıyla birlikte).
///
/// Velinin aynı sınıfta başka (geçerli) çocuğu varsa duyuru erişimi kalır.
/// Kaldırılan sayısını ve hata olup olmadığını döndürür.
Future<({int kaldirilan, bool hataVar})> sahipsizBaglariKaldir(
  WidgetRef ref,
  SahipsizBaglar baglar,
) async {
  final bulut = ref.read(cloudTokenRepositoryProvider);
  var kaldirilan = 0;
  var hataVar = false;
  for (final b in baglar.sahipsiz) {
    final kardesVar = baglar.hepsi.any((o) =>
        o.bag.parentUserId == b.bag.parentUserId &&
        o.bag.classCloudId == b.bag.classCloudId &&
        !baglar.sahipsiz.contains(o));
    // Silinmiş sınıf/öğrenci kaydı: veliye "kaydı silindi" söylenir (V9).
    final hata = await bulut.bagiKaldir(b, erisimKalsin: kardesVar, sebep: BagKapanisSebebi.silindi);
    if (hata == null) {
      kaldirilan++;
    } else {
      hataVar = true;
    }
  }
  ref.invalidate(sahipsizVeliBaglariProvider);
  ref.invalidate(gelenKutusuProvider);
  return (kaldirilan: kaldirilan, hataVar: hataVar);
}

/// Öğretmenin veli gelen kutusu: rehberlik sınıfı + kadrosunda olduğu
/// sınıflar (18 Ekim 2026). Ekran açılınca ya da tazelenince delta okur.
final gelenKutusuProvider = FutureProvider<GelenKutusuDurumu>((ref) async {
  final teacher = ref.watch(teacherProfileProvider);
  final uid = TeacherIdentity.resolve(teacher);
  if (!CloudIds.isValidUid(uid)) return GelenKutusuDurumu.bulutsuz;

  final bulut = ref.watch(cloudCommunicationRepositoryProvider);
  final depo = GelenKutusuDeposu(uid);
  await depo.yukle();
  var eksik = false;

  final siniflar = <GelenKutusuSinifi>[];
  final rehberlik = ref.watch(homeroomClassProvider);
  String? rehberlikCls;
  if (rehberlik?.id != null) {
    rehberlikCls = CloudIds.classId(teacherUid: uid, localClassId: rehberlik!.id!);
    siniflar.add(GelenKutusuSinifi(
      classCloudId: rehberlikCls,
      ad: rehberlik.name,
      kendi: true,
      aciklama: 'Rehberlik sınıfım',
    ));
  }

  // Kadrosunda olduğum sınıflar: collection group sorgusu her açılışta
  // değil, en çok 6 saatte bir (kadro nadiren değişir).
  final simdi = DateTime.now();
  final kadroEski = depo.kadroZamani == null ||
      simdi.difference(depo.kadroZamani!) > const Duration(hours: 6);
  if (kadroEski) {
    try {
      depo.kadroSiniflari = await bulut.fetchMyStaffClasses(uid);
      depo.kadroZamani = simdi;
    } catch (e) {
      eksik = true;
      debugPrint('Kadro sınıfları okunamadı ($e)');
    }
  }
  for (final k in depo.kadroSiniflari) {
    if (k.classCloudId == rehberlikCls) continue;
    siniflar.add(GelenKutusuSinifi(
      classCloudId: k.classCloudId,
      ad: k.className.isEmpty ? 'Sınıf' : k.className,
      kendi: false,
      aciklama: [
        if (k.branch.isNotEmpty) k.branch,
        if (k.homeroomTeacherName.isNotEmpty) 'sınıf öğretmeni ${k.homeroomTeacherName}',
      ].join(' · '),
    ));
  }

  // Silinmiş sınıfların kutuları da okunur: veli oraya yazdıysa mesaj
  // kaybolmasın. Bu yazışmalar gelen kutusunda değil "Eski kayıtlar"
  // ekranında durur; randevu ve bildirim okunmaz.
  final eskiSiniflar = <String>{};
  try {
    final baglar = await ref.watch(sahipsizVeliBaglariProvider.future);
    final sahipsiz = baglar.sahipsiz;
    // Velisi bağlı öteki sınıflarım (Ö9, 1 Aralık 2026): rehberlik başka
    // sınıfa çevrilince eski sınıfın velilerinin yazdıkları hiçbir yere
    // düşmüyordu. Bağı olan her oda okunur; ad telefondaki sınıftan
    // (sınıf atlatınca bağdaki ad eskide kalır).
    for (final b in baglar.hepsi) {
      if (sahipsiz.contains(b)) continue;
      final cls = b.bag.classCloudId;
      if (cls.isEmpty || siniflar.any((s) => s.classCloudId == cls)) continue;
      final yerel = CloudIds.localIdOf(cls);
      String? ad;
      try {
        ad = yerel == null ? null : (await ClassRepository().getClassById(yerel))?.name;
      } catch (e) {
        debugPrint('Gelen kutusu: sınıf adı okunamadı ($e)');
      }
      siniflar.add(GelenKutusuSinifi(
        classCloudId: cls,
        ad: ad ?? (b.bag.className.isEmpty ? 'Sınıf' : b.bag.className),
        kendi: true,
        aciklama: 'Velisi bağlı sınıfım',
      ));
    }
    for (final b in sahipsiz) {
      final cls = b.bag.classCloudId;
      if (cls.isEmpty || siniflar.any((s) => s.classCloudId == cls)) continue;
      eskiSiniflar.add(cls);
    }
  } catch (e) {
    debugPrint('Sahipsiz veli bağları okunamadı ($e)');
  }

  debugPrint('TESHIS gelen kutusu: ogretmen=$uid '
      'siniflar=${[for (final s in siniflar) s.classCloudId]} eski=$eskiSiniflar');
  if (await gelenKutusunuEsitle(
    depo: depo,
    bulut: bulut,
    siniflar: [for (final s in siniflar) s.classCloudId, ...eskiSiniflar],
  )) {
    eksik = true;
  }

  // Rehberlik sınıfında adlar veli bağından tamamlanır (eski mesajlarda
  // öğrenci adı yok).
  if (rehberlik != null) {
    try {
      final baglar = await ref.watch(classLinkedParentsProvider(rehberlik).future);
      for (final b in baglar) {
        if (!b.hasCloudBinding) continue;
        final anahtar = sohbetAnahtari(b.classCloudId, b.studentCloudId, b.parentUserId);
        final o = depo.sohbetler[anahtar];
        if (o == null) continue;
        depo.sohbetler[anahtar] = o.copyWith(
          studentName: o.studentName.isEmpty ? b.studentName : null,
          parentName: o.parentName.isEmpty ? '${b.relation}: ${b.parentName}' : null,
        );
      }
    } catch (e) {
      debugPrint('Veli bağları okunamadı ($e)');
    }
  }

  final randevular = <SinifRandevusu>[];
  final bildirimler = <SinifBildirimi>[];
  for (final s in siniflar) {
    try {
      // Rehberlik sınıfında süresi dolanlar da temizlenir (sağlayıcı);
      // kadro sınıfında temizlik sınıf öğretmeninin işi. Kadro sınıfında
      // kural yalnız bana istenenlerin sorgusunu açar.
      final liste = s.kendi
          ? await ref.watch(classAppointmentsCloudProvider(s.classCloudId).future)
          : await bulut.fetchAppointments(classCloudId: s.classCloudId, teacherUid: uid);
      for (final a in liste) {
        if (a.isPending && randevuBanaMi(a, uid: uid, ad: teacher.fullName, kendiSinifim: s.kendi)) {
          randevular.add((classCloudId: s.classCloudId, randevu: a));
        }
      }
      // Durum bildirimleri (geç gelme, erken çıkış) sınıf öğretmeninin işi.
      if (s.kendi) {
        final raporlar = await ref.watch(classStatusReportsCloudProvider(s.classCloudId).future);
        for (final r in raporlar) {
          if (!r.isAcknowledged) bildirimler.add((classCloudId: s.classCloudId, bildirim: r));
        }
      }
    } catch (e) {
      eksik = true;
      debugPrint('Gelen kutusu: ${s.classCloudId} randevu/bildirim okunamadı ($e)');
    }
  }

  final hepsi = depo.sohbetler.values.toList()
    ..sort((a, b) => b.sonZaman.compareTo(a.sonZaman));

  return GelenKutusuDurumu(
    bulutVar: true,
    siniflar: siniflar,
    sohbetler: [for (final o in hepsi) if (!eskiSiniflar.contains(o.classCloudId)) o],
    eskiSohbetler: [for (final o in hepsi) if (eskiSiniflar.contains(o.classCloudId)) o],
    randevular: randevular,
    bildirimler: bildirimler,
    eksik: eksik,
  );
});

/// Gelen kutusunu yeniden okur. [kadroDahil]: kadro sınıfları da hemen
/// tazelenir (aşağı çekip yenileme).
Future<void> gelenKutusunuTazele(WidgetRef ref, {bool kadroDahil = false}) async {
  if (kadroDahil) {
    final uid = TeacherIdentity.resolve(ref.read(teacherProfileProvider));
    if (CloudIds.isValidUid(uid)) {
      final depo = GelenKutusuDeposu(uid);
      await depo.yukle();
      depo.kadroZamani = null;
      await depo.kaydet();
    }
  }
  ref.invalidate(gelenKutusuProvider);
}
