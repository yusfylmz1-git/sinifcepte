import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:sinifcepte/core/cloud/bulut_anahtarlari.dart';
import 'package:sinifcepte/core/cloud/cloud_ids.dart';
import 'package:sinifcepte/core/config/app_config.dart';
import 'package:sinifcepte/core/database/database_helper.dart';
import 'package:sinifcepte/core/storage/prefs_service.dart';
import 'package:sinifcepte/data/models/class_model.dart';
import 'package:sinifcepte/data/models/student_model.dart';
import 'package:sinifcepte/data/repositories/class_repository.dart';
import 'package:sinifcepte/data/repositories/student_repository.dart';

/// Kalıcı bulut kimliği (A1, 1 Aralık 2026).
///
/// ## Neden bu testler var
/// Bulut kimliği yerel sıra numarasından türüyordu (`stu_{uid}_43`).
/// Öğretmen uygulamayı yedeksiz yeniden kurunca numaralar 1'den başlıyor,
/// buluttaki eski veli bağları YENİ ve BAŞKA öğrencilere denk geliyordu
/// (VELI_BAG_TASARIMI.md, H2). Kullanıcı kararı: Play'den önce kalıcı,
/// rastgele kimlik; bugünkü bağların hiçbiri kopmamalı.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AppConfig.testDbNameOverride = 'bulut_anahtari_test.db';
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const uid = 'ogretmenA';
  final rastgeleDeseni = RegExp(r'^r[a-z0-9]{12}$');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrefsService.resetCache();
    await DatabaseHelper.instance.resetForTests();
  });

  Future<int> sinifEkle([String ad = '5-A']) => ClassRepository()
      .insertClass(ClassModel(name: ad, subject: 'Türkçe', academicYear: '2026-2027', isHomeroom: true));

  Future<int> ogrenciEkle(int sinif, int no) => StudentRepository()
      .insertStudent(StudentModel(classId: sinif, schoolNumber: no, firstName: 'Ali$no', lastName: 'YILMAZ'));

  Future<String?> sutun(String tablo, int id) async {
    final db = await DatabaseHelper.instance.database;
    final s = await db.query(tablo, columns: [BulutAnahtarlari.sutun], where: 'id = ?', whereArgs: [id]);
    return s.single[BulutAnahtarlari.sutun] as String?;
  }

  /// Uygulamayı kapatıp açmak: bağlantı kapanır, dosya yeniden açılır.
  Future<void> yenidenAc() async {
    await DatabaseHelper.instance.closeConnection();
    await DatabaseHelper.instance.database;
  }

  test('yeni anahtar harfle başlar, 12 harf/rakam, alt çizgisiz, tekrar etmez', () {
    final r = Random(7);
    final hepsi = {for (var i = 0; i < 2000; i++) BulutAnahtarlari.yeniAnahtar(r)};
    expect(hepsi, hasLength(2000));
    expect(hepsi.every(rastgeleDeseni.hasMatch), isTrue);
  });

  test('KRITIK: yeni sınıf ve öğrenci rastgele anahtar alır; kimlik numaradan türemez', () async {
    final s = await sinifEkle();
    final o = await ogrenciEkle(s, 1);

    final sa = await sutun('classes', s);
    final oa = await sutun('students', o);
    expect(sa, matches(rastgeleDeseni));
    expect(oa, matches(rastgeleDeseni));

    expect(CloudIds.classId(teacherUid: uid, localClassId: s), 'cls_${uid}_$sa');
    expect(CloudIds.studentId(teacherUid: uid, localStudentId: o), 'stu_${uid}_$oa');
    expect(CloudIds.classId(teacherUid: uid, localClassId: s), isNot('cls_${uid}_$s'));

    // Geri çevirme ve sahip ayrıştırma rastgele anahtarı da tanır.
    expect(CloudIds.localIdOf('stu_${uid}_$oa'), o);
    expect(CloudIds.localIdOf('cls_${uid}_$sa'), s);
    expect(CloudIds.teacherOwnsClass(teacherUid: uid, classCloudId: 'cls_${uid}_$sa'), isTrue);
  });

  test('KRITIK: göç — anahtarsız eski satır açılışta numarasını alır, kimlik bugünküyle aynı', () async {
    // Eski sürümün satırı: depo dışından, anahtarsız.
    final db = await DatabaseHelper.instance.database;
    final s = await db.insert('classes', {'name': '5-A', 'subject': 'Türkçe', 'academic_year': '2026-2027'});
    final o = await db.insert('students', {
      'class_id': s,
      'school_number': 7,
      'first_name': 'Ayşe',
      'last_name': 'KAYA',
    });
    // Aynı oturumda bile numarayla kimliklenir (eski davranış).
    expect(CloudIds.studentId(teacherUid: uid, localStudentId: o), 'stu_${uid}_$o');

    await yenidenAc();
    expect(await sutun('classes', s), '$s', reason: 'sütuna numarası yazıldı');
    expect(await sutun('students', o), '$o');
    expect(CloudIds.classId(teacherUid: uid, localClassId: s), 'cls_${uid}_$s',
        reason: 'buluttaki bağlar ve oda aynı kimlikte kalır; veli yeniden kod girmez');
    expect(CloudIds.studentId(teacherUid: uid, localStudentId: o), 'stu_${uid}_$o');
    expect(CloudIds.localIdOf('stu_${uid}_$o'), o);
  });

  test('KRITIK: sütunu olmayan eski tabloya sütun eklenir, satırlar numarasını alır', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute('CREATE TABLE classes (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT)');
    await db.execute('CREATE TABLE students (id INTEGER PRIMARY KEY AUTOINCREMENT, class_id INTEGER)');
    await db.insert('classes', {'name': '5-A'});
    await db.insert('classes', {'name': '6-B'});
    await db.insert('students', {'class_id': 2});

    await BulutAnahtarlari.kurVeYukle(db);
    addTearDown(BulutAnahtarlari.temizle);
    final siniflar = await db.query('classes', orderBy: 'id');
    expect([for (final s in siniflar) s[BulutAnahtarlari.sutun]], ['1', '2']);
    expect((await db.query('students')).single[BulutAnahtarlari.sutun], '1');
  });

  test('KRITIK (H2): yedeksiz yeniden kurulumda eski bağ yeni öğrenciye denk gelmez', () async {
    // Eski kurulumda 1 numaralı öğrencinin buluttaki bağı:
    const eskiBag = 'stu_${uid}_1';
    // Uygulama silinip kuruldu: boş veritabanı, numaralar 1'den başlar.
    final s = await sinifEkle();
    final o = await ogrenciEkle(s, 1);
    expect(o, 1, reason: 'aynı yerel numara');

    expect(CloudIds.studentId(teacherUid: uid, localStudentId: o), isNot(eskiBag));
    expect(CloudIds.localIdOf(eskiBag), isNull, reason: 'eski bağ bu öğrenciye eşlenmez, sahipsiz sayılır');
    expect(CloudIds.localIdOf('cls_${uid}_1'), isNull);
  });

  test('KRITIK: anahtar kalıcı — güncelleme, şube değişikliği ve yeniden açılış değiştirmez', () async {
    final s1 = await sinifEkle('5-A');
    final s2 = await sinifEkle('5-B');
    final o = await ogrenciEkle(s1, 3);
    final ilk = CloudIds.studentId(teacherUid: uid, localStudentId: o);
    final sinifIlk = CloudIds.classId(teacherUid: uid, localClassId: s1);

    final ogr = (await StudentRepository().getStudentsByClassId(s1)).single;
    await StudentRepository().updateStudent(ogr.copyWith(firstName: 'Veli'));
    await StudentRepository().moveStudentsBatch([o], s2);
    await ClassRepository().updateClass(ClassModel(
        id: s1, name: '6-A', subject: 'Türkçe', academicYear: '2027-2028', isHomeroom: true));
    await yenidenAc();

    expect(CloudIds.studentId(teacherUid: uid, localStudentId: o), ilk);
    expect(CloudIds.classId(teacherUid: uid, localClassId: s1), sinifIlk, reason: 'sınıf atlatma adı değiştirir, kimliği değil');
  });

  test('toplu öğrenci ekleme: her öğrenci ayrı anahtar, bellek veritabanıyla aynı', () async {
    final s = await sinifEkle();
    await StudentRepository().insertStudentsBatch([
      for (var i = 1; i <= 5; i++) StudentModel(classId: s, schoolNumber: i, firstName: 'Ö$i', lastName: 'X'),
    ]);
    final ogrenciler = await StudentRepository().getStudentsByClassId(s);
    final anahtarlar = <String>{};
    for (final o in ogrenciler) {
      final a = await sutun('students', o.id!);
      expect(a, matches(rastgeleDeseni));
      anahtarlar.add(a!);
      expect(CloudIds.studentId(teacherUid: uid, localStudentId: o.id!), 'stu_${uid}_$a');
    }
    expect(anahtarlar, hasLength(5));
  });

  test('bağlantı kapanınca bellek boşalır, açılınca dosyadan geri gelir (yedekten geri yükleme)', () async {
    final s = await sinifEkle();
    final kimlik = CloudIds.classId(teacherUid: uid, localClassId: s);
    await DatabaseHelper.instance.closeConnection();
    expect(CloudIds.classId(teacherUid: uid, localClassId: s), 'cls_${uid}_$s',
        reason: 'önceki dosyanın anahtarı başka dosyaya sızmaz');
    await DatabaseHelper.instance.database;
    expect(CloudIds.classId(teacherUid: uid, localClassId: s), kimlik);
  });

  test('anahtarlar yalnız dosyanın sahibine: başka öğretmenin numarası eski biçimde kalır', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    addTearDown(BulutAnahtarlari.temizle);
    await db.execute('CREATE TABLE classes (id INTEGER PRIMARY KEY, bulut_anahtari TEXT)');
    await db.execute('CREATE TABLE students (id INTEGER PRIMARY KEY, bulut_anahtari TEXT)');
    await db.insert('students', {'id': 5, 'bulut_anahtari': 'rabcdefghijkl'});
    await BulutAnahtarlari.kurVeYukle(db, sahip: 'ben');

    expect(CloudIds.studentId(teacherUid: 'ben', localStudentId: 5), 'stu_ben_rabcdefghijkl');
    expect(CloudIds.studentId(teacherUid: 'baskasi', localStudentId: 5), 'stu_baskasi_5',
        reason: 'veli tarafındaki eski yerel kod yolu başka öğretmenin numarasını taşır');
    expect(CloudIds.localIdOf('stu_baskasi_5'), 5);
    expect(CloudIds.localIdOf('stu_ben_5'), isNull, reason: 'kendi 5 numaramın anahtarı rastgele');
  });

  test('sahip ayrıştırma: rastgele anahtar kabul, bozuk desen ret', () {
    expect(CloudIds.ownerUidOfClass('cls_u1_rabc123def456'), 'u1');
    expect(CloudIds.ownerUidOfClass('cls_u1_43'), 'u1');
    expect(CloudIds.ownerUidOfClass('cls_u1_'), isNull);
    expect(CloudIds.ownerUidOfClass('cls_u1_a-b'), isNull);
    expect(CloudIds.ownerUidOfClass('cls_u1_a_b'), isNull);
    expect(CloudIds.ownerUidOfStudent('cls_u1_43'), isNull);
  });
}
