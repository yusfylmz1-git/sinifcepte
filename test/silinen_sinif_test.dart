import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sinifcepte/core/cloud/bulut_anahtarlari.dart';
import 'package:sinifcepte/core/config/app_config.dart';
import 'package:sinifcepte/core/database/database_helper.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/data/models/class_model.dart';
import 'package:sinifcepte/data/models/student_model.dart';
import 'package:sinifcepte/data/repositories/class_repository.dart';
import 'package:sinifcepte/data/repositories/silinen_sinif_deposu.dart';
import 'package:sinifcepte/data/repositories/student_repository.dart';

/// Silinen sınıf 30 gün geri alınabilir (VELI_BAG_TASARIMI Ö2, kullanıcı
/// kararı 1 Aralık 2026).
///
/// Sınıf silinince veritabanı 20'den fazla tabloyu zincirleme siler. Geri
/// alınan sınıfın bütün verisi (öğrenciler, katılım, oturma planı, kulüp
/// üyeliği, fotoğraf) birebir dönmeli; öteki sınıflara dokunulmamalı.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'silinen_sinif_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const fotoYolu = 'ogrenci_fotolari/ali/standart.jpg';

  late int a;
  late int b;
  late int ali;
  late int ece;
  late int can;
  late int kulup;

  Future<Database> vt() => DatabaseHelper.instance.database;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetCache();
    await DatabaseHelper.instance.resetForTests();
    a = await ClassRepository().insertClass(
        const ClassModel(name: '5-A', subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));
    b = await ClassRepository()
        .insertClass(const ClassModel(name: '6-B', subject: 'Türkçe', academicYear: '2026-2027'));
    ali = await StudentRepository()
        .insertStudent(StudentModel(classId: a, schoolNumber: 1, firstName: 'Ali', lastName: 'KAYA'));
    ece = await StudentRepository()
        .insertStudent(StudentModel(classId: a, schoolNumber: 2, firstName: 'Ece', lastName: 'TUNA'));
    can = await StudentRepository()
        .insertStudent(StudentModel(classId: b, schoolNumber: 3, firstName: 'Can', lastName: 'KARA'));

    final db = await vt();
    // Katılım: kayıt hem oturuma hem öğrenciye bağlı (geri yazma sırası).
    for (final sinif in [a, b]) {
      final oturum = await db.insert('participation_sessions', {
        'class_id': sinif,
        'date': '2026-12-01',
        'lesson_hour': 1,
      });
      for (final o in sinif == a ? [ali, ece] : [can]) {
        await db.insert('participation_records', {'session_id': oturum, 'student_id': o, 'stars_count': 2});
      }
    }
    await db.insert('seating_plans', {'class_id': a, 'assignments': '[$ali,$ece]'});
    // Kulüp öğrenci silinince kalır, öğrenci alanı boşalır (SET NULL).
    kulup = await db.insert('clubs', {
      'ad': 'Satranç',
      'ogretim_yili': '2026-2027',
      'olusturma_tarihi': '2026-09-15',
    });
    await db.insert('club_members', {'club_id': kulup, 'student_id': ali, 'ad_soyad': 'Ali KAYA', 'okul_no': 1});
    await db.insert('club_members', {'club_id': kulup, 'student_id': can, 'ad_soyad': 'Can KARA', 'okul_no': 3});
    await db.insert('student_photos', {
      'id': 'foto-ali-1',
      'student_id': ali,
      'revision': 1,
      'standard_relative_path': fotoYolu,
      'width': 600,
      'height': 800,
      'byte_size': 1000,
      'checksum': 'abc',
      'source_type': 'kamera',
      'captured_school_number': 1,
      'captured_full_name': 'Ali KAYA',
      'identity_confirmed_at': '2026-10-01',
      'captured_at': '2026-10-01',
      'approved_at': '2026-10-01',
      'created_at': '2026-10-01',
      'updated_at': '2026-10-01',
    });
  });

  /// Bütün tabloların içeriği (saklama tablosu ve temizlik sırası hariç).
  Future<Map<String, List<String>>> dokum() async {
    final db = await vt();
    final tablolar = [
      for (final r in await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"))
        if (!{'silinen_siniflar', 'photo_cleanup_queue', 'android_metadata'}.contains(r['name']))
          r['name'] as String,
    ];
    return {
      for (final t in tablolar)
        t: [
          for (final s in await db.rawQuery('SELECT * FROM "$t"'))
            jsonEncode({for (final k in (s.keys.toList()..sort())) k: s[k]}),
        ]..sort(),
    };
  }

  Future<List<String>> bekleyenFotoTemizligi() async => [
        for (final r in await (await vt())
            .query('photo_cleanup_queue', where: 'completed_at IS NULL'))
          '${r['relative_path']}|${r['reason']}',
      ];

  test('KRITIK: silinen sınıf bütün verisiyle birebir geri gelir; öteki sınıfa dokunulmaz', () async {
    final once = await dokum();
    final depo = SilinenSinifDeposu();

    await depo.sinifiSil(a);

    final db = await vt();
    expect(await db.query('classes', where: 'id = ?', whereArgs: [a]), isEmpty);
    expect(await db.query('students', where: 'class_id = ?', whereArgs: [a]), isEmpty);
    expect(await db.query('participation_records', where: 'student_id = ?', whereArgs: [ali]), isEmpty);
    expect((await db.query('club_members', where: 'ad_soyad = ?', whereArgs: ['Ali KAYA'])).single['student_id'],
        isNull, reason: 'kulüp üyeliği kalır, öğrenci alanı boşalır');
    expect(await db.query('students', where: 'id = ?', whereArgs: [can]), hasLength(1), reason: '6-B etkilenmez');
    expect(await bekleyenFotoTemizligi(), isEmpty, reason: 'fotoğraf dosyası 30 gün korunur');

    final liste = await depo.liste();
    expect(liste, hasLength(1));
    expect(liste.single.ad, '5-A');
    expect(liste.single.ogrenciSayisi, 2);

    expect(await depo.geriAl(liste.single.kimlik), isNull);

    expect(await dokum(), once, reason: 'her tablo silmeden önceki hâline dönmeli');
    expect(await depo.liste(), isEmpty);
  });

  test('KRITIK: ileride eklenen tablo ters sırada kurulmuş olsa da kapsanır ve geri yazılır', () async {
    // Tablolar "üst önce" kurulmak zorunda değil: alt tablo üstünden önce
    // kurulursa tek turluk tarama onu kaçırır; iki üste bağlı tablo da
    // bulunuş sırasıyla geri yazılırsa üstünden önce yazılıp reddedilir.
    final db = await vt();
    await db.execute('CREATE TABLE IF NOT EXISTS t_cift (id INTEGER PRIMARY KEY, '
        'ogrenci_id INTEGER REFERENCES students(id) ON DELETE CASCADE, '
        'ebeveyn_id INTEGER REFERENCES t_ebeveyn(id) ON DELETE CASCADE)');
    await db.execute('CREATE TABLE IF NOT EXISTS t_torun (id INTEGER PRIMARY KEY, '
        'ebeveyn_id INTEGER REFERENCES t_ebeveyn(id) ON DELETE CASCADE)');
    await db.execute('CREATE TABLE IF NOT EXISTS t_ebeveyn (id INTEGER PRIMARY KEY, '
        'class_id INTEGER REFERENCES classes(id) ON DELETE CASCADE)');
    final ebeveyn = await db.insert('t_ebeveyn', {'class_id': a});
    await db.insert('t_torun', {'ebeveyn_id': ebeveyn});
    await db.insert('t_cift', {'ogrenci_id': ali, 'ebeveyn_id': ebeveyn});
    final once = await dokum();

    final depo = SilinenSinifDeposu();
    await depo.sinifiSil(a);
    expect(await db.query('t_torun'), isEmpty);
    expect(await depo.geriAl((await depo.liste()).single.kimlik), isNull);

    expect(await dokum(), once);
  });

  test('KRITIK (A1): geri gelen öğrencilerin bulut kimliği aynı (uygulama arada yeniden açılsa da)', () async {
    final db = await vt();
    final anahtar = (await db.query('students', columns: ['bulut_anahtari'], where: 'id = ?', whereArgs: [ali]))
        .single['bulut_anahtari'] as String;
    expect(anahtar, startsWith('r'));
    final depo = SilinenSinifDeposu();
    await depo.sinifiSil(a);
    BulutAnahtarlari.temizle(); // uygulama kapandı, bellek boşaldı

    await depo.geriAl((await depo.liste()).single.kimlik);

    expect(BulutAnahtarlari.ogrenci('ogretmenUid', ali), anahtar,
        reason: 'yoksa kimlik numaradan üretilir, veli bağları başka öğrenciye düşerdi');
  });

  test('bu arada başka sınıf rehberlik yapıldıysa geri gelen sınıf rehberlik olmaz', () async {
    final depo = SilinenSinifDeposu();
    await depo.sinifiSil(a);
    await ClassRepository().setHomeroomClass(b);

    await depo.geriAl((await depo.liste()).single.kimlik);

    final siniflar = await ClassRepository().getAllClasses();
    expect([for (final c in siniflar) if (c.isHomeroom) c.name], ['6-B']);
  });

  test('30 gün dolunca kopya silinir, fotoğraf dosyası temizlik sırasına girer', () async {
    final t0 = DateTime(2026, 12, 1, 10);
    await SilinenSinifDeposu(saat: () => t0).sinifiSil(a);

    final gun29 = await SilinenSinifDeposu(saat: () => t0.add(const Duration(days: 29))).liste();
    expect(gun29.single.kalanGun(t0.add(const Duration(days: 29))), 1);
    expect(await bekleyenFotoTemizligi(), isEmpty);

    expect(await SilinenSinifDeposu(saat: () => t0.add(const Duration(days: 31))).liste(), isEmpty);
    expect(await bekleyenFotoTemizligi(), ['$fotoYolu|silinen_sinif']);
  });

  test('kalıcı sil: kopya hemen gider, fotoğraf temizliğe girer', () async {
    final depo = SilinenSinifDeposu();
    await depo.sinifiSil(a);
    await depo.kaliciSil((await depo.liste()).single.kimlik);
    expect(await depo.liste(), isEmpty);
    expect(await bekleyenFotoTemizligi(), ['$fotoYolu|silinen_sinif']);
  });

  test('geri alma yarıda kalırsa hiçbir şey değişmez, kopya saklı kalır', () async {
    final depo = SilinenSinifDeposu();
    await depo.sinifiSil(a);
    // Çakışma: Ali'nin numarası başka bir kayıtta (olmamalı ama olursa).
    await (await vt()).insert('students', {
      'id': ali,
      'class_id': b,
      'school_number': 9,
      'first_name': 'Çakışan',
      'last_name': 'KAYIT',
    });

    expect(await depo.geriAl((await depo.liste()).single.kimlik), isNotNull);

    expect(await (await vt()).query('classes', where: 'id = ?', whereArgs: [a]), isEmpty,
        reason: 'yarım sınıf geri gelmemeli');
    expect(await depo.liste(), hasLength(1));
  });

  test('olmayan sınıf: bir şey saklanmaz', () async {
    final depo = SilinenSinifDeposu();
    await depo.sinifiSil(9999);
    expect(await depo.liste(), isEmpty);
  });
}
