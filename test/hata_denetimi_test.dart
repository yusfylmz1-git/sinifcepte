import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sinifcepte/core/firebase/crash_reporter.dart';

import '../tool/hata_denetimi.dart';

/// Hata denetimi kapısı (31 Ekim 2026).
///
/// `tool/hata_denetimi.dart` telefonda hata çıkarmış kalıpları tarar. Bu
/// test iki şey yapar:
///
///   1. **Kapı:** lib/ altında kapı kurallarında bulgu olmamalı. Yeni kod
///      sayfadan çıkınca setState, sıfıra bölme, Türkçe büyük harf hatası
///      getirirse burada kırılır. Bilerek yapılan yer satırına
///      `// denetim: <kural> — gerekçe` yazılır.
///   2. **Tarayıcının kendisi:** her kural bilinen kötü örneği yakalıyor,
///      doğru yazılmış örneği geçiriyor. Tarayıcı bozulup hiçbir şey
///      bulamaz hâle gelirse kapı boşuna yeşil yanmasın.
void main() {
  group('Kapı: lib/ temiz', () {
    final bulgular = denetle(Directory('lib'));

    for (final kural in kurallar.where((k) => k.derece == Derece.kapi)) {
      test('KRITIK: ${kural.kod} — ${kural.baslik}', () {
        final b = bulgular.where((x) => x.kural == kural.kod).toList();
        expect(
          b,
          isEmpty,
          reason: '${kural.neden}\n\n${b.join('\n')}\n\n'
              'Bilerek ise satırın üstüne: // denetim: ${kural.kod} — gerekçe',
        );
      });
    }
  });

  List<String> kurallariBul(String kaynak) =>
      denetleKaynak('ornek.dart', kaynak).map((b) => b.kural).toList();

  group('Tarayıcı: await-setstate', () {
    test('await sonrası denetimsiz setState yakalanır', () {
      expect(kurallariBul('''
class _S extends State<W> {
  Future<void> f() async {
    await yukle();
    setState(() => x = 1);
  }
}
'''), contains('await-setstate'));
    });

    test('mounted denetimi varsa geçer', () {
      expect(kurallariBul('''
class _S extends State<W> {
  Future<void> f() async {
    await yukle();
    if (!mounted) return;
    setState(() => x = 1);
  }
}
'''), isNot(contains('await-setstate')));
    });

    test('return ile biten bloktaki await sonrayı etkilemez', () {
      expect(kurallariBul('''
class _S extends State<W> {
  Future<void> f() async {
    if (!mounted) {
      await kapat();
      return;
    }
    setState(() => x = 1);
  }
}
'''), isNot(contains('await-setstate')));
    });

    test('if dalındaki await else dalını etkilemez', () {
      expect(kurallariBul('''
class _S extends State<W> {
  Future<void> f() async {
    if (a) {
      await yaz();
    } else {
      setState(() => x = 1);
      return;
    }
  }
}
'''), isNot(contains('await-setstate')));
    });

    test('then geri çağırmasında denetimsiz setState yakalanır', () {
      expect(kurallariBul('''
class _S extends State<W> {
  void f() {
    yukle().then((_) => setState(() => x = 1));
  }
}
'''), contains('await-setstate'));
    });

    test('yorum ve metin içindeki kalıp sayılmaz', () {
      expect(kurallariBul('''
class _S extends State<W> {
  Future<void> f() async {
    await yukle();
    // setState(() => x = 1);
    final s = 'setState(';
  }
}
'''), isNot(contains('await-setstate')));
    });
  });

  group('Tarayıcı: await-state', () {
    const sablon = '''
class N extends StateNotifier<int> {
  Future<void> yukle() async {
    final x = await oku();
    GOVDE
  }
}
''';
    test('denetimsiz state = yakalanır', () {
      expect(kurallariBul(sablon.replaceFirst('GOVDE', 'state = x;')),
          contains('await-state'));
    });
    test('if (mounted) state = geçer', () {
      expect(kurallariBul(sablon.replaceFirst('GOVDE', 'if (mounted) state = x;')),
          isNot(contains('await-state')));
    });
  });

  group('Tarayıcı: sifira-bolme', () {
    test('denetimsiz bölme round edilince yakalanır', () {
      expect(kurallariBul('int f(int a, int n) => (a / n * 100).round();'),
          contains('sifira-bolme'));
    });
    test('~/ değişkenle yakalanır', () {
      expect(kurallariBul('int f(int a, int n) => a ~/ n;'), contains('sifira-bolme'));
    });
    test('payda sıfıra karşı denetlenince geçer', () {
      expect(kurallariBul('''
int f(int a, int n) {
  if (n == 0) return 0;
  return (a / n * 100).round();
}
'''), isNot(contains('sifira-bolme')));
    });
    test('sabite bölme geçer', () {
      expect(kurallariBul('''
const int adim = 30;
int f(int a) => a ~/ adim + (a / 2).round();
'''), isNot(contains('sifira-bolme')));
    });
    test('max(1, …) ile atanmış payda geçer', () {
      expect(kurallariBul('''
int f(int a, int b) {
  final n = max(2, b * 2);
  return (a / n).ceil();
}
'''), isNot(contains('sifira-bolme')));
    });
  });

  group('Tarayıcı: diğer kapı kuralları', () {
    test('orElse olmadan firstWhere yakalanır, orElse ile geçer', () {
      expect(kurallariBul('final x = l.firstWhere((e) => e.id == 1);'),
          contains('orelse-yok'));
      expect(
          kurallariBul('final x = l.firstWhere((e) => e.id == 1, orElse: () => y);'),
          isNot(contains('orelse-yok')));
    });

    test('sınıf içinde Isolate.run kapanışı yakalanır, üst düzeyde geçer', () {
      expect(kurallariBul('''
class _S extends State<W> {
  Future<void> f() async { await Isolate.run(() => isle(veri)); }
}
'''), contains('isolate-kapanis'));
      expect(kurallariBul('Future<int> f(int v) => Isolate.run(() => isle(v));'),
          isNot(contains('isolate-kapanis')));
    });

    test('kapatılmayan Timer.periodic yakalanır, cancel ile geçer', () {
      const kaynak = '''
class _S extends State<W> {
  Timer? _t;
  void initState() { _t = Timer.periodic(d, (_) {}); }
  KAPAT
}
''';
      expect(kurallariBul(kaynak.replaceFirst('KAPAT', '')), contains('kapatilmayan'));
      expect(
          kurallariBul(kaynak.replaceFirst('KAPAT', 'void dispose() { _t?.cancel(); }')),
          isNot(contains('kapatilmayan')));
    });

    test('penceredeki denetleyici: kapatılmayan ve pencereden hemen sonra kapatılan yakalanır', () {
      // Hiç kapatılmıyor.
      expect(kurallariBul('''
void ac() {
  final c = TextEditingController();
  showDialog(context: context, builder: (_) => TextField(controller: c));
}
'''), contains('denetleyici-sizinti'));
      // await showDialog döner dönmez: kapanma animasyonunda hata.
      expect(kurallariBul('''
Future<void> ac() async {
  final c = TextEditingController();
  final ok = await showDialog<bool>(context: context, builder: (_) => TextField(controller: c));
  final m = c.text;
  c.dispose();
}
'''), contains('denetleyici-sizinti'));
      expect(kurallariBul('''
Future<void> ac() async {
  final f = FocusNode();
  await ResponsiveBottomSheet.show<bool>(context: context, child: TextField(focusNode: f));
  f.dispose();
}
'''), contains('denetleyici-sizinti'));
    });

    test('PencereDenetleyicileri ile sarılı denetleyici geçer; başka işlevin sarmalayıcısı örtmez', () {
      expect(kurallariBul('''
Future<void> ac() async {
  final c = TextEditingController();
  if (yok) { c.dispose(); return; }
  await showDialog(context: context, builder: (_) =>
      PencereDenetleyicileri(denetleyiciler: [c], child: TextField(controller: c)));
}
'''), isNot(contains('denetleyici-sizinti')));
      // a()'daki c sarılı değil; b()'deki aynı adlı sarmalayıcı onu örtmemeli.
      expect(kurallariBul('''
void a() {
  final c = TextEditingController();
  showDialog(context: context, builder: (_) => TextField(controller: c));
}
void b() {
  final c = TextEditingController();
  showDialog(context: context, builder: (_) =>
      PencereDenetleyicileri(denetleyiciler: [c], child: TextField(controller: c)));
}
'''), contains('denetleyici-sizinti'));
      // Sarılı AMA pencereden sonra ayrıca kapatılıyor: iki kez dispose.
      expect(kurallariBul('''
Future<void> ac() async {
  final c = TextEditingController();
  await showDialog(context: context, builder: (_) =>
      PencereDenetleyicileri(denetleyiciler: [c], child: TextField(controller: c)));
  c.dispose();
}
'''), contains('denetleyici-sizinti'));
      // await'siz pencere açılıp hemen kapatılıyor: pencere açıkken dispose.
      expect(kurallariBul('''
void ac() {
  final c = TextEditingController();
  showModalBottomSheet(context: context, builder: (_) => TextField(controller: c));
  c.dispose();
}
'''), contains('denetleyici-sizinti'));
      // Snackbar pencere değil: ardından dispose sorun değil.
      expect(kurallariBul('''
void ac() {
  final c = TextEditingController(text: 'x');
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(c.text)));
  c.dispose();
}
'''), isNot(contains('denetleyici-sizinti')));
      // Sayfa alanı: dispose() içinde kapatılır, eski denetim geçerli.
      expect(kurallariBul('''
class _S extends State<W> {
  final _c = TextEditingController();
  void dispose() { _c.dispose(); super.dispose(); }
}
'''), isNot(contains('denetleyici-sizinti')));
    });

    test('toUpperCase yakalanır, toUpperTr ve gerekçeli susturma geçer', () {
      expect(kurallariBul("final s = ad.toUpperCase();"), contains('turkce-buyuk'));
      expect(kurallariBul("final s = ad.toUpperTr();"), isNot(contains('turkce-buyuk')));
      expect(kurallariBul('''
// denetim: turkce-buyuk — ASCII kod
final s = kod.toUpperCase();
'''), isNot(contains('turkce-buyuk')));
    });

    test('toLowerCase yakalanır; trFold, toLowerTr ve gerekçeli susturma geçer', () {
      expect(kurallariBul("final s = ad.toLowerCase();"), contains('turkce-kucuk'));
      expect(kurallariBul("final s = trFold(ad);"), isNot(contains('turkce-kucuk')));
      expect(kurallariBul("final s = ad.toLowerTr();"), isNot(contains('turkce-kucuk')));
      expect(kurallariBul("final s = yol.toLowerCase(); // denetim: turkce-kucuk — uzantı ASCII"),
          isNot(contains('turkce-kucuk')));
      expect(kurallariBul("final s = yol.toLowerCase(); // denetim: turkce-buyuk — yanlış kural"),
          contains('turkce-kucuk'));
    });

    test('ekrana ham hata yakalanır; hataMetni, günlük ve alan erişimi geçer', () {
      expect(kurallariBul('''
void f() async {
  try { await g(); } catch (e) { goster('Kaydedilemedi: \$e'); }
}
'''), contains('ham-hata'));
      expect(kurallariBul('''
Widget f(AsyncValue a) => a.when(data: (_) => x, loading: () => y,
    error: (err, _) => Text('Hata: \$err'));
'''), contains('ham-hata'));
      expect(kurallariBul('''
void f() async {
  try { await g(); } catch (e) { goster(hataMetni('Kaydedilemedi', e)); }
}
'''), isNot(contains('ham-hata')));
      expect(kurallariBul('''
void f() async {
  try { await g(); } catch (e) { debugPrint('g: \$e'); }
}
'''), isNot(contains('ham-hata')));
      // Ekrana giden kendi istisnamız `throw` satırında olsa da ham metin
      // taşır; gerçek istisna sınıfı (Exception) günlüğe gider, geçer.
      expect(kurallariBul('''
void f() async {
  try { await g(); } catch (e) { throw YedekHatasi('Okunamadı: \$e'); }
}
'''), contains('ham-hata'));
      expect(kurallariBul('''
void f() async {
  try { await g(); } catch (e) { throw Exception('g: \$e'); }
}
'''), isNot(contains('ham-hata')));
      // Metin günlük çağrısından ayrı satırda olsa da günlüktür.
      expect(kurallariBul('''
void f() async {
  try { await g(); } catch (e) {
    log(
      'g: \$e',
    );
  }
}
'''), isNot(contains('ham-hata')));
      expect(kurallariBul('''
void f() async {
  try { await g(); } on YedekHatasi catch (e) { goster('\${e.mesaj}'); }
}
'''), isNot(contains('ham-hata')));
    });

    test('boş catch yakalanır; günlüğe yazan ve gerekçeyle susturulan geçer', () {
      expect(kurallariBul('void f() { try { g(); } catch (_) {} }'), contains('bos-catch'));
      expect(kurallariBul('void f() { g().catchError((_) {}); }'), contains('bos-catch'));
      // Yalnız yorum içeren gövde de boştur: iz bırakmaz.
      expect(kurallariBul('''
void f() {
  try { g(); } catch (_) {
    // yok say
  }
}
'''), contains('bos-catch'));
      expect(kurallariBul("void f() { try { g(); } catch (e) { debugPrint('g: \$e'); } }"),
          isNot(contains('bos-catch')));
      expect(kurallariBul('''
void f() {
  try { g(); } catch (_) {} // denetim: bos-catch — geçici dosya temizliği
}
'''), isNot(contains('bos-catch')));
    });

    test('değişkenle parse yakalanır; tryParse, sabit ve gerekçeli susturma geçer', () {
      expect(kurallariBul("final n = int.parse(metin);"), contains('parse'));
      expect(kurallariBul("final t = DateTime.parse(m['t'] as String);"), contains('parse'));
      expect(kurallariBul("final d = double.parse(s);"), contains('parse'));
      expect(kurallariBul("final n = int.tryParse(metin);"), isNot(contains('parse')));
      expect(kurallariBul("final n = int.parse('42');"), isNot(contains('parse')));
      expect(kurallariBul('''
// denetim: parse — doğrulayıcı denetledi
final n = int.parse(metin);
'''), isNot(contains('parse')));
    });

    test('denetimsiz substring yakalanır; kesilen değişkenin kendi denetimi geçer', () {
      // Boş ad: baş harf RangeError verir.
      expect(kurallariBul('String bas(String ad) => ad.substring(0, 1);'), contains('substring'));
      // Başka değişkenin denetimi kesileni korumaz.
      expect(kurallariBul('final s = diger.length > 3 ? ad.substring(0, 3) : ad;'),
          contains('substring'));
      // Yorumdaki "denetim" sayılmaz.
      expect(kurallariBul('''
// ad.length en az 3
final s = ad.substring(0, 3);
'''), contains('substring'));
      // Pencere dışındaki (6+ satır yukarıdaki) denetim sayılmaz.
      expect(kurallariBul('''
void f(String ad) {
  if (ad.length < 3) return;
  a();
  b();
  c();
  d();
  e();
  final s = ad.substring(0, 3);
}
'''), contains('substring'));

      expect(kurallariBul('final s = ad.length > 3 ? ad.substring(0, 3) : ad;'),
          isNot(contains('substring')));
      expect(kurallariBul('''
String kirp(String raw, int max) {
  if (raw.length <= max) return raw;
  return raw.substring(0, max);
}
'''), isNot(contains('substring')));
      expect(kurallariBul("final k = kod.startsWith('SC') ? kod.substring(2) : kod;"),
          isNot(contains('substring')));
      expect(kurallariBul('''
void f(String t) {
  final i = t.indexOf(': ');
  if (i > 0) g(t.substring(i + 2));
}
'''), isNot(contains('substring')));
      expect(kurallariBul('final g = DateTime.now().toIso8601String().substring(0, 10);'),
          isNot(contains('substring')));
      expect(kurallariBul("final s = _kod!.length == 6 ? _kod!.substring(0, 3) : '';"),
          isNot(contains('substring')));
    });

    test('denetimsiz ]! yakalanır; aynı haritanın denetimi geçer', () {
      expect(kurallariBul('final a = harita[k]!;'), contains('zorla-harita'));
      // Başka haritanın denetimi korumaz.
      expect(kurallariBul('''
void f() {
  if (diger.containsKey(k)) g(harita[k]!);
}
'''), contains('zorla-harita'));
      // Yorumdaki denetim sayılmaz.
      expect(kurallariBul('''
// harita.containsKey(k) doğru
final a = harita[k]!;
'''), contains('zorla-harita'));
      // Pencere dışındaki denetim sayılmaz.
      expect(kurallariBul('''
void f() {
  if (!harita.containsKey(k)) return;
  a();
  b();
  c();
  d();
  e();
  h();
  g(harita[k]!);
}
'''), contains('zorla-harita'));

      expect(kurallariBul('''
void f() {
  if (harita.containsKey(k)) g(harita[k]!);
}
'''), isNot(contains('zorla-harita')));
      expect(kurallariBul('''
void f() {
  for (final k in harita.keys) g(harita[k]!);
}
'''), isNot(contains('zorla-harita')));
      expect(kurallariBul("final b = fotolar[id] != null ? fotolar[id]! : bos;"),
          isNot(contains('zorla-harita')));
      expect(kurallariBul('''
void f() {
  if (!grup.containsKey(id)) sira.add(id);
  grup.putIfAbsent(id, () => []).add(k);
  g(grup[id]!.first);
}
'''), isNot(contains('zorla-harita')));
      expect(kurallariBul("final rows = excel.tables[k]!.rows; final y = excel.tables.keys;"),
          isNot(contains('zorla-harita')));
      // `]!=` karşılaştırmadır, zorlama değil.
      expect(kurallariBul('final esit = a[0]!= b;'), isNot(contains('zorla-harita')));
    });

    test('denetimsiz .first/.reduce yakalanır; alıcının kendi denetimi geçer', () {
      expect(kurallariBul('final a = liste.first;'), contains('bos-liste'));
      expect(kurallariBul('final t = sayilar.reduce((a, b) => a + b);'), contains('bos-liste'));
      // Null denetimi boşluğu denetlemez.
      expect(kurallariBul('final a = liste != null ? liste.first : 0;'), contains('bos-liste'));
      // Aynı nesnenin başka alanının denetimi korumaz.
      expect(kurallariBul('''
void f() {
  if (widget.notlar.isEmpty) return;
  g(widget.cocuklar.first);
}
'''), contains('bos-liste'));
      // where süzer, boşaltabilir: tabandaki denetim yetmez.
      expect(kurallariBul('''
void f() {
  if (liste.isEmpty) return;
  g(liste.where((x) => x > 0).first);
}
'''), contains('bos-liste'));
      // Yorumdaki denetim sayılmaz.
      expect(kurallariBul('''
// liste.isNotEmpty her zaman
final a = liste.first;
'''), contains('bos-liste'));
      // Pencere dışındaki (16+ satır yukarıdaki) denetim sayılmaz.
      expect(kurallariBul('''
void f() {
  if (liste.isEmpty) return;
${List.generate(15, (i) => '  a$i();').join('\n')}
  g(liste.first);
}
'''), contains('bos-liste'));

      expect(kurallariBul('final a = liste.isEmpty ? 0 : liste.first;'), isNot(contains('bos-liste')));
      expect(kurallariBul('''
void f() {
  if (widget.cocuklar.isEmpty) return;
  g(widget.cocuklar.first);
}
'''), isNot(contains('bos-liste')));
      // map/entries öğe sayısını korur: tabandaki denetim yeter.
      expect(kurallariBul('''
int f(List<int> l) {
  if (l.isEmpty) return 0;
  return l.map((x) => x * 2).reduce(max);
}
'''), isNot(contains('bos-liste')));
      expect(kurallariBul("final b = ad.isNotEmpty ? ad.characters.first : '?';"),
          isNot(contains('bos-liste')));
      expect(kurallariBul('final m = [1, a.length, b.length].reduce(max);'), isNot(contains('bos-liste')));
      expect(kurallariBul("final s = metin.split(',').first;"), isNot(contains('bos-liste')));
      expect(kurallariBul('final y = liste.firstOrNull;'), isNot(contains('bos-liste')));
    });

    test('zaman-bombasi: sabit yıl, metindeki yıl, elle yıl etiketi, doğrudan seçici', () {
      const z = 'zaman-bombasi';
      // Yakalanmalı
      expect(kurallariBul('final d = DateTime(2027, 1, 1);'), contains(z));
      expect(kurallariBul('final d = DateTime.utc(2099, 12, 31);'), contains(z));
      expect(kurallariBul("const y = '2025-2026';"), contains(z));
      expect(kurallariBul("final t = 'Eğitim Öğretim Yılı: 2025 - 2026';"), contains(z));
      expect(kurallariBul("final t = 'yıl 2025/2026';"), contains(z));
      expect(kurallariBul("db.insert('a', {'t': '2025-09-08'});"), contains(z));
      expect(kurallariBul("final s = {'start_date': '2026-09-14T08:00:00'};"), contains(z));
      expect(kurallariBul(r"final y = '${n.year}-${n.year + 1}';"), contains(z));
      expect(kurallariBul('''
Future<void> f(BuildContext c) async {
  await showDatePicker(context: c, initialDate: a, firstDate: b, lastDate: d);
}
'''), contains(z));
      // Geçmeli
      expect(kurallariBul('final d = DateTime(simdi.year + 1, 12, 31);'), isNot(contains(z)));
      expect(kurallariBul('final y = AppDateFormatter.academicYearLabel();'), isNot(contains(z)));
      expect(kurallariBul("const g = '21.01.2025 tarihli yönerge';"), isNot(contains(z)));
      expect(kurallariBul("const g = 'Sayı: 2025 / 12';"), isNot(contains(z)));
      expect(kurallariBul('// 2025-2026 yılında böyleydi\nfinal a = 1;'), isNot(contains(z)));
      expect(kurallariBul('''
Future<void> f(BuildContext c) async {
  await tarihSec(context: c, initialDate: a, firstDate: b, lastDate: d);
}
'''), isNot(contains(z)));
      expect(kurallariBul('''
// denetim: zaman-bombasi — MEB tebliğ tablosu
const t = {2026: '2026-09-14'};
'''), isNot(contains(z)));
    });

    test('cift-cerceve: border none tek başına; enabledBorder ya da .cercevesiz() geçer', () {
      const c = 'cift-cerceve';
      // Yakalanmalı
      expect(kurallariBul('''
final d = InputDecoration(hintText: 'Mesaj', border: InputBorder.none);
'''), contains(c));
      expect(kurallariBul('''
final d = const InputDecoration(isDense: true, border: InputBorder.none, contentPadding: EdgeInsets.zero);
'''), contains(c));
      expect(kurallariBul('''
final d = InputDecoration(
  border: InputBorder.none,
  focusedBorder: InputBorder.none,
);
'''), contains(c), reason: 'enabledBorder yoksa temanınki görünür');
      // Geçmeli
      expect(kurallariBul('''
final d = InputDecoration(hintText: 'Mesaj', border: InputBorder.none).cercevesiz();
'''), isNot(contains(c)));
      expect(kurallariBul('''
final d = InputDecoration(border: InputBorder.none, enabledBorder: InputBorder.none);
'''), isNot(contains(c)));
      expect(kurallariBul('''
final d = InputDecoration(prefixIcon: Kutu(border: InputBorder.none), hintText: 'x');
'''), isNot(contains(c)), reason: 'iç içe nesnenin border alanı alanın çerçevesi değil');
      expect(kurallariBul('''
final d = InputDecoration(border: OutlineInputBorder());
'''), isNot(contains(c)));
    });

    test('susturma yalnız adı geçen kuralı susturur', () {
      expect(kurallariBul('''
// denetim: orelse-yok — başka kural
final s = kod.toUpperCase();
'''), contains('turkce-buyuk'));
    });
  });

  group('Çalışma anı: çökme kaydı', () {
    test('yığının baş satırları telefon günlüğüne yazılıyor', () {
      final yigin = StackTrace.fromString(
        '#0      ListBase.firstWhere (dart:collection/list.dart:132:5)\n'
        '#1      _S.build (package:sinifcepte/x.dart:10:3)\n'
        '#2      StatelessElement.build (package:flutter/src/widgets/framework.dart:1:1)\n',
      );
      final ilk = CrashReporter.ilkSatirlar(yigin);
      expect(ilk, contains('package:sinifcepte/x.dart:10'));
      expect(ilk, isNot(contains('package:flutter/')));
      expect(CrashReporter.ilkSatirlar(null), isEmpty);
    });
  });
}
