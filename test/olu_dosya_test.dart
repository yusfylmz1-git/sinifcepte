import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// lib/ altındaki her dosya main.dart'tan ulaşılabilir olmalı (27 Aralık 2026).
///
/// Hiç açılmayan AddClassDialog'un testleri geçiyordu: "ders alanı branşla
/// açılır" ve "uzunluk sınırı" yalnız o ölü dosyadaydı, öğretmenin
/// kullandığı formda ikisi de yoktu. Aynı gün 13 ölü dosya daha çıktı
/// (ilk iskeletten kalan modeller, bağlanmamış pencereler). Ölü dosya testi
/// de hata denetimini de yanıltır: düzeltme yanlış yere yapılır.
///
/// Bilerek duran dosya `// denetim-dosya: olu-dosya — gerekçe` taşır; o
/// dosya ve çağırdıkları ulaşılabilir sayılır.
void main() {
  final desen = RegExp(
    r'''(?:^|\s)(?:import|export|part)\s+['"]([^'"]+)['"]|\bif\s*\([^)]*\)\s*['"]([^'"]+\.dart)['"]''',
    multiLine: true,
  );
  final susturma = RegExp(r'//\s*denetim-dosya:[^\n]*\bolu-dosya\b');

  /// Dosyanın içe aktardığı lib/ dosyaları (normalleştirilmiş yol).
  Set<String> hedefler(String yol, String kaynak) => {
        for (final m in desen.allMatches(kaynak))
          if ((m.group(1) ?? m.group(2))! case final h)
            if (h.startsWith('package:sinifcepte/'))
              p.normalize(p.join('lib', h.substring('package:sinifcepte/'.length)))
            else if (!h.startsWith('package:') && !h.startsWith('dart:'))
              p.normalize(p.join(p.dirname(yol), h)),
      };

  /// main.dart'tan (ve susturulmuş dosyalardan) ulaşılamayan dosyalar.
  List<String> ulasilmayanlar(Map<String, String> kaynaklar) {
    final kenar = {for (final e in kaynaklar.entries) e.key: hedefler(e.key, e.value)};
    final baslar = {
      p.normalize(p.join('lib', 'main.dart')),
      for (final e in kaynaklar.entries)
        if (susturma.hasMatch(e.value)) e.key,
    };
    final gorulen = <String>{...baslar};
    final yigin = [...baslar];
    while (yigin.isNotEmpty) {
      for (final t in kenar[yigin.removeLast()] ?? const <String>{}) {
        if (gorulen.add(t)) yigin.add(t);
      }
    }
    return [for (final y in kaynaklar.keys) if (!gorulen.contains(y)) y]..sort();
  }

  test('KRITIK: lib/ altında main.dart\'tan ulaşılamayan dosya yok', () {
    final kaynaklar = {
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart')) p.normalize(f.path): f.readAsStringSync(),
    };
    expect(kaynaklar.length, greaterThan(300), reason: 'lib/ taranamadı');
    expect(
      ulasilmayanlar(kaynaklar),
      isEmpty,
      reason: 'Hiçbir yerden çağrılmayan dosya: sil ya da bağla. Bilerek '
          'duruyorsa dosyaya `// denetim-dosya: olu-dosya — gerekçe` yaz.',
    );
  });

  test('tarayıcı: zincirleme ölü dosya, göreli/paket yolu, susturma', () {
    final m = p.normalize('lib/main.dart');
    final a = p.normalize('lib/a/a.dart');
    final b = p.normalize('lib/b.dart');
    final olu = p.normalize('lib/olu.dart');
    final oluninki = p.normalize('lib/oluninki.dart');
    final park = p.normalize('lib/park.dart');
    final parkinki = p.normalize('lib/parkinki.dart');
    final sonuc = ulasilmayanlar({
      m: "import 'a/a.dart';\n// import 'olu.dart';\n",
      a: "import 'package:sinifcepte/b.dart';\n",
      b: "import 'package:flutter/material.dart';\n",
      olu: "import 'oluninki.dart';\n",
      oluninki: '',
      park: "// denetim-dosya: olu-dosya — bekliyor\nimport 'parkinki.dart';\n",
      parkinki: '',
    });
    // Yorumdaki import (`// import 'olu.dart'`) ulaştırır sayılır: tarayıcı
    // gevşek, yanlışlıkla kırmaz. Asıl zincir: olu → oluninki.
    expect(sonuc, isNot(contains(a)));
    expect(sonuc, isNot(contains(b)));
    expect(sonuc, isNot(contains(park)));
    expect(sonuc, isNot(contains(parkinki)));

    final sonuc2 = ulasilmayanlar({m: "import 'a/a.dart';\n", a: '', olu: "import 'oluninki.dart';\n", oluninki: ''});
    expect(sonuc2, [olu, oluninki]..sort(), reason: 'yalnız ölünün çağırdığı da ölü');
  });
}
