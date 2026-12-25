import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/cloud/bulut_anahtarlari.dart';
import '../../core/database/database_helper.dart';

/// Silinen ve 30 gün geri alınabilen bir sınıf.
class SilinenSinif {
  const SilinenSinif({
    required this.kimlik,
    required this.sinifId,
    required this.ad,
    required this.ogrenciSayisi,
    required this.silinme,
  });

  final int kimlik;
  final int sinifId;
  final String ad;
  final int ogrenciSayisi;
  final DateTime silinme;

  DateTime get kaliciSilinme => silinme.add(SilinenSinifDeposu.saklamaSuresi);

  /// Kalıcı silinmeye kalan gün (yukarı yuvarlanır; bugün biterse 0).
  int kalanGun(DateTime simdi) => max(0, (kaliciSilinme.difference(simdi).inMinutes / 1440).ceil());
}

/// Silinen sınıfı 30 gün telefonda saklar (VELI_BAG_TASARIMI Ö2, kullanıcı
/// kararı 1 Aralık 2026: "30 gün içinde geri alınabilsin").
///
/// ## Nasıl
/// Sınıf silinince veritabanı öğrencileri, notları, BEP'leri, katılım
/// kayıtlarını… zincirleme siler (20'den fazla tablo). Silmeden hemen önce
/// bu zincirin bütün satırları kopyalanır ve tek kayıt olarak saklanır;
/// geri almada aynı kimliklerle yerine yazılır. Kimlikler hiç yeniden
/// kullanılmadığı (AUTOINCREMENT) için çakışmaz.
///
/// Hangi satırların silineceği elle listelenmez: veritabanının kendi
/// `ON DELETE CASCADE` tanımlarından bulunur. İleride eklenen bir tablo
/// sınıfa ya da öğrenciye bağlıysa kendiliğinden kapsanır; elle tutulan bir
/// liste onu unuturdu ve geri alınan sınıfın o verisi sessizce eksik kalırdı.
///
/// Öğrenci fotoğraflarının dosyaları silmede temizlik sırasına girer; burada
/// sıradan çıkarılır, 30 gün dolunca (ya da "kalıcı sil" denince) sıraya
/// geri konur.
///
/// Veli bağları geri gelmez (kullanıcı kararı): silmede kapanmışlardır,
/// öğretmen velilere yeni kod verir.
class SilinenSinifDeposu {
  SilinenSinifDeposu({DatabaseHelper? veritabani, DateTime Function()? saat})
      : _veritabani = veritabani ?? DatabaseHelper.instance,
        _saat = saat ?? DateTime.now;

  final DatabaseHelper _veritabani;
  final DateTime Function() _saat;

  static const Duration saklamaSuresi = Duration(days: 30);
  static const String tablo = 'silinen_siniflar';

  /// Kopyaya girmeyen tablolar: saklama tablosunun kendisi, sistem
  /// tabloları ve fotoğraf temizlik sırası (ayrıca işlenir).
  static const Set<String> _haric = {
    tablo,
    'photo_cleanup_queue',
    'android_metadata',
    'sqlite_sequence',
  };

  static const List<String> _fotoYolSutunlari = [
    'standard_relative_path',
    'album_relative_path',
    'original_background_relative_path',
  ];

  static const int _parca = 400;

  Future<void> _kur(DatabaseExecutor db) => db.execute('''
    CREATE TABLE IF NOT EXISTS $tablo (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      sinif_id INTEGER NOT NULL,
      ad TEXT NOT NULL,
      ogrenci_sayisi INTEGER NOT NULL DEFAULT 0,
      silinme TEXT NOT NULL,
      veri TEXT NOT NULL
    )
  ''');

  /// Sınıfı siler; kopyası 30 gün saklanır. Sınıf yoksa bir şey yapmaz.
  Future<void> sinifiSil(int sinifId) async {
    final db = await _veritabani.database;
    await _kur(db);
    await db.transaction((txn) async {
      final kopya = await _kopyala(txn, sinifId);
      if (kopya == null) return;
      final siniflar = kopya.satirlar('classes');
      await txn.insert(tablo, {
        'sinif_id': sinifId,
        'ad': siniflar.isEmpty ? '' : '${siniflar.first['name'] ?? ''}',
        'ogrenci_sayisi': kopya.satirlar('students').length,
        'silinme': _saat().toIso8601String(),
        'veri': jsonEncode(kopya.json()),
      });
      await txn.delete('classes', where: 'id = ?', whereArgs: [sinifId]);
      // Fotoğraf dosyaları 30 gün korunur.
      final yollar = _fotoYollari(kopya.satirlar('student_photos')).toList();
      if (yollar.isNotEmpty && await _tabloVar(txn, 'photo_cleanup_queue')) {
        for (var i = 0; i < yollar.length; i += _parca) {
          final p = yollar.sublist(i, min(i + _parca, yollar.length));
          await txn.delete(
            'photo_cleanup_queue',
            where: 'completed_at IS NULL AND relative_path IN (${List.filled(p.length, '?').join(',')})',
            whereArgs: p,
          );
        }
      }
    });
  }

  /// Saklanan sınıflar, en son silinen başta. Süresi dolanlar önce silinir.
  Future<List<SilinenSinif>> liste() async {
    await suresiDolanlariSil();
    final db = await _veritabani.database;
    await _kur(db);
    final satirlar = await db.query(tablo, columns: ['id', 'sinif_id', 'ad', 'ogrenci_sayisi', 'silinme'], orderBy: 'silinme DESC');
    return [
      for (final s in satirlar)
        SilinenSinif(
          kimlik: s['id'] as int,
          sinifId: s['sinif_id'] as int,
          ad: s['ad'] as String? ?? '',
          ogrenciSayisi: s['ogrenci_sayisi'] as int? ?? 0,
          silinme: DateTime.tryParse(s['silinme'] as String? ?? '') ?? _saat(),
        ),
    ];
  }

  /// Sınıfı bütün verisiyle geri yazar. Hata olursa hiçbir şey değişmez ve
  /// sebep döner.
  Future<String?> geriAl(int kimlik) async {
    final db = await _veritabani.database;
    await _kur(db);
    final kayit = await db.query(tablo, where: 'id = ?', whereArgs: [kimlik], limit: 1);
    if (kayit.isEmpty) return 'Bu sınıfın saklanan kopyası bulunamadı.';
    final kopya = _Kopya.json(jsonDecode(kayit.first['veri'] as String) as Map<String, dynamic>);
    try {
      await db.transaction((txn) async {
        for (final t in kopya.sira) {
          for (final satir in kopya.satirlar(t)) {
            final s = Map<String, Object?>.from(satir);
            // Bu arada başka sınıf rehberlik yapıldıysa ikinci rehberlik
            // sınıfı olmaz.
            if (t == 'classes' && s['is_homeroom'] == 1) {
              final rehberlik = await txn.query('classes', columns: ['id'], where: 'is_homeroom = 1', limit: 1);
              if (rehberlik.isNotEmpty) s['is_homeroom'] = 0;
            }
            await txn.insert(t, s, conflictAlgorithm: ConflictAlgorithm.abort);
          }
        }
        for (final b in kopya.boslananlar) {
          await txn.rawUpdate(
            'UPDATE "${b.tablo}" SET "${b.sutun}" = ? WHERE rowid = ? AND "${b.sutun}" IS NULL',
            [b.deger, b.rowid],
          );
        }
        await txn.delete(tablo, where: 'id = ?', whereArgs: [kimlik]);
      });
    } on DatabaseException catch (e) {
      debugPrint('Silinen sınıf geri alınamadı: $e');
      return 'Sınıf geri alınamadı; telefondaki kayıtlar değişmedi.';
    }
    // Bulut kimlikleri bellekte de yerine konur (A1): yoksa geri gelen
    // öğrencilerin kimliği numarasından üretilirdi.
    for (final s in kopya.satirlar('classes')) {
      final anahtar = '${s[BulutAnahtarlari.sutun] ?? ''}';
      if (anahtar.isNotEmpty && s['id'] is int) BulutAnahtarlari.sinifEkle(s['id'] as int, anahtar);
    }
    for (final s in kopya.satirlar('students')) {
      final anahtar = '${s[BulutAnahtarlari.sutun] ?? ''}';
      if (anahtar.isNotEmpty && s['id'] is int) BulutAnahtarlari.ogrenciEkle(s['id'] as int, anahtar);
    }
    return null;
  }

  /// Saklanan kopyayı hemen ve kalıcı olarak siler.
  Future<void> kaliciSil(int kimlik) async {
    final db = await _veritabani.database;
    await _kur(db);
    await db.transaction((txn) => _kaliciSil(txn, kimlik));
  }

  /// 30 günü dolan kopyaları siler. Açılışta ve liste okunurken çağrılır.
  Future<int> suresiDolanlariSil() async {
    try {
      final db = await _veritabani.database;
      await _kur(db);
      final sinir = _saat().subtract(saklamaSuresi).toIso8601String();
      final eskiler = await db.query(tablo, columns: ['id'], where: 'silinme < ?', whereArgs: [sinir]);
      if (eskiler.isEmpty) return 0;
      await db.transaction((txn) async {
        for (final e in eskiler) {
          await _kaliciSil(txn, e['id'] as int);
        }
      });
      return eskiler.length;
    } catch (e) {
      debugPrint('Süresi dolan silinen sınıflar temizlenemedi: $e');
      return 0;
    }
  }

  Future<void> _kaliciSil(Transaction txn, int kimlik) async {
    final kayit = await txn.query(tablo, columns: ['veri'], where: 'id = ?', whereArgs: [kimlik], limit: 1);
    if (kayit.isEmpty) return;
    final kopya = _Kopya.json(jsonDecode(kayit.first['veri'] as String) as Map<String, dynamic>);
    final yollar = _fotoYollari(kopya.satirlar('student_photos'));
    if (yollar.isNotEmpty && await _tabloVar(txn, 'photo_cleanup_queue')) {
      final simdi = _saat().toUtc().toIso8601String();
      for (final y in yollar) {
        await txn.insert('photo_cleanup_queue', {
          'relative_path': y,
          'reason': 'silinen_sinif',
          'created_at': simdi,
        });
      }
    }
    await txn.delete(tablo, where: 'id = ?', whereArgs: [kimlik]);
  }

  static Iterable<String> _fotoYollari(List<Map<String, Object?>> fotolar) sync* {
    for (final f in fotolar) {
      for (final s in _fotoYolSutunlari) {
        final y = f[s];
        if (y is String && y.isNotEmpty) yield y;
      }
    }
  }

  static Future<bool> _tabloVar(DatabaseExecutor db, String ad) async =>
      (await db.rawQuery("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", [ad])).isNotEmpty;

  /// Sınıfın silinince zincirleme gidecek bütün satırları.
  Future<_Kopya?> _kopyala(DatabaseExecutor db, int sinifId) async {
    final tablolar = [
      for (final r in await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
      ))
        if (!_haric.contains(r['name'])) r['name'] as String,
    ];

    // Tek sütunlu yabancı anahtarlar: tablo → [(sütun, üst tablo, üst sütun, silmede)].
    final anahtarlar = <String, List<_Bag>>{};
    final birincil = <String, String>{};
    for (final t in tablolar) {
      final fk = await db.rawQuery('PRAGMA foreign_key_list("$t")');
      final gruplar = <int, List<Map<String, Object?>>>{};
      for (final r in fk) {
        (gruplar[r['id'] as int] ??= []).add(r);
      }
      anahtarlar[t] = [
        for (final g in gruplar.values)
          if (g.length == 1)
            _Bag(
              sutun: g.first['from'] as String,
              ust: g.first['table'] as String,
              ustSutun: g.first['to'] as String?,
              // denetim: turkce-buyuk — SQL anahtar sözcüğü (CASCADE), Türkçe metin değil
              silmede:(g.first['on_delete'] as String? ?? '').toUpperCase(),
            ),
      ];
      final bilgi = await db.rawQuery('PRAGMA table_info("$t")');
      final pk = bilgi.where((s) => (s['pk'] as int? ?? 0) > 0).toList();
      if (pk.length == 1) birincil[t] = pk.first['name'] as String;
    }

    final yakalanan = <String, Map<int, Map<String, Object?>>>{};
    final kesif = <String>[]; // tabloların ilk yakalanış sırası
    void ekle(String t, Map<String, Object?> satir) {
      final rowid = satir['__rowid'] as int;
      final s = Map<String, Object?>.from(satir)..remove('__rowid');
      final m = yakalanan.putIfAbsent(t, () {
        kesif.add(t);
        return {};
      });
      m[rowid] = s;
    }

    final kok = await db.rawQuery('SELECT rowid AS __rowid, * FROM classes WHERE id = ?', [sinifId]);
    if (kok.isEmpty) return null;
    for (final s in kok) {
      ekle('classes', s);
    }

    final sorgulanan = <String, Set<Object>>{}; // "tablo|sütun" → sorgulanmış üst değerler
    final boslanan = <String, _Boslanan>{};
    var degisti = true;
    while (degisti) {
      degisti = false;
      for (final t in tablolar) {
        for (final b in anahtarlar[t] ?? const <_Bag>[]) {
          if (b.silmede != 'CASCADE' && b.silmede != 'SET NULL') continue;
          final ustSatirlar = yakalanan[b.ust];
          if (ustSatirlar == null) continue;
          final ustSutun = b.ustSutun ?? birincil[b.ust];
          if (ustSutun == null) continue;
          final anahtar = '$t|${b.sutun}';
          final onceki = sorgulanan.putIfAbsent(anahtar, () => <Object>{});
          final yeni = <Object>[
            for (final s in ustSatirlar.values)
              if (s[ustSutun] case final Object v when !onceki.contains(v)) v,
          ];
          if (yeni.isEmpty) continue;
          onceki.addAll(yeni);
          for (var i = 0; i < yeni.length; i += _parca) {
            final p = yeni.sublist(i, min(i + _parca, yeni.length));
            final satirlar = await db.rawQuery(
              'SELECT rowid AS __rowid, * FROM "$t" WHERE "${b.sutun}" IN (${List.filled(p.length, '?').join(',')})',
              p,
            );
            for (final s in satirlar) {
              final rowid = s['__rowid'] as int;
              if (b.silmede == 'CASCADE') {
                if (yakalanan[t]?.containsKey(rowid) ?? false) continue;
                ekle(t, s);
                degisti = true;
              } else {
                boslanan['$t|$rowid|${b.sutun}'] =
                    _Boslanan(tablo: t, rowid: rowid, sutun: b.sutun, deger: s[b.sutun]);
              }
            }
          }
        }
      }
    }

    // Zincirle silinen satır ayrıca "boşaltılan" sayılmaz (zaten geri yazılır).
    boslanan.removeWhere((_, b) => yakalanan[b.tablo]?.containsKey(b.rowid) ?? false);

    // Geri yazma sırası: üst tablo alttakinden önce.
    final sira = <String>[];
    final kalan = [...kesif];
    while (kalan.isNotEmpty) {
      final hazir = kalan.firstWhere(
        (t) => (anahtarlar[t] ?? const <_Bag>[])
            .every((b) => b.ust == t || !kalan.contains(b.ust)),
        orElse: () => kalan.first, // döngü varsa keşif sırası
      );
      sira.add(hazir);
      kalan.remove(hazir);
    }

    return _Kopya(
      sira: sira,
      // denetim: zorla-harita — sira ⊂ kesif; kesif yalnız putIfAbsent'te dolar.
      tablolar: {for (final t in sira) t: yakalanan[t]!.values.toList()},
      boslananlar: boslanan.values.toList(),
    );
  }
}

class _Bag {
  const _Bag({required this.sutun, required this.ust, required this.ustSutun, required this.silmede});
  final String sutun;
  final String ust;
  final String? ustSutun;
  final String silmede;
}

class _Boslanan {
  const _Boslanan({required this.tablo, required this.rowid, required this.sutun, required this.deger});
  final String tablo;
  final int rowid;
  final String sutun;
  final Object? deger;

  Map<String, Object?> json() => {'tablo': tablo, 'rowid': rowid, 'sutun': sutun, 'deger': _Kopya._kodla(deger)};

  factory _Boslanan.json(Map<String, dynamic> j) => _Boslanan(
        tablo: j['tablo'] as String,
        rowid: j['rowid'] as int,
        sutun: j['sutun'] as String,
        deger: _Kopya._coz(j['deger']),
      );
}

class _Kopya {
  _Kopya({required this.sira, required this.tablolar, required this.boslananlar});

  final List<String> sira;
  final Map<String, List<Map<String, Object?>>> tablolar;
  final List<_Boslanan> boslananlar;

  List<Map<String, Object?>> satirlar(String t) => tablolar[t] ?? const [];

  static Object? _kodla(Object? v) => v is Uint8List ? {'__b64': base64Encode(v)} : v;

  static Object? _coz(Object? v) => v is Map && v['__b64'] is String ? base64Decode(v['__b64'] as String) : v;

  Map<String, Object?> json() => {
        'surum': 1,
        'tablolar': [
          for (final t in sira)
            {
              'ad': t,
              'satirlar': [
                // denetim: zorla-harita — sira ve tablolar birlikte kurulur.
                for (final s in tablolar[t]!) {for (final e in s.entries) e.key: _kodla(e.value)},
              ],
            },
        ],
        'boslananlar': [for (final b in boslananlar) b.json()],
      };

  factory _Kopya.json(Map<String, dynamic> j) {
    final sira = <String>[];
    final tablolar = <String, List<Map<String, Object?>>>{};
    for (final t in (j['tablolar'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(t as Map);
      final ad = m['ad'] as String;
      sira.add(ad);
      tablolar[ad] = [
        for (final s in (m['satirlar'] as List? ?? const []))
          {for (final e in Map<String, dynamic>.from(s as Map).entries) e.key: _coz(e.value)},
      ];
    }
    return _Kopya(
      sira: sira,
      tablolar: tablolar,
      boslananlar: [
        for (final b in (j['boslananlar'] as List? ?? const []))
          _Boslanan.json(Map<String, dynamic>.from(b as Map)),
      ],
    );
  }
}

final silinenSinifDeposuProvider = Provider<SilinenSinifDeposu>((ref) => SilinenSinifDeposu());

/// Sınıflar menüsündeki "Silinen sınıflar" satırı ve ekranı için.
final silinenSiniflarProvider = FutureProvider<List<SilinenSinif>>(
  (ref) => ref.watch(silinenSinifDeposuProvider).liste(),
);
