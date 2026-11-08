import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sinifcepte/features/auth_profile/data/models/teacher_profile_model.dart';
import 'package:sinifcepte/features/documents/utils/annual_plan_pdf_generator.dart';

/// Yillik plan PDF uretimi.
///
/// ## Neden bu dosya var
/// `AnnualPlanPdfGenerator` icin HIC test yoktu; gunluk planin testi
/// vardi ama yillik planinki yazilmamisti. Yillik plan A4 YATAY tabloda
/// her haftayi TEK SATIRA basar, yani tasmaya gunluk plandan cok daha
/// yatkindir.
///
/// Risk somut: mufredat paketi duzeltildikten sonra (kazanim kirpmasi
/// dil derslerinde okuma/konusma/yazmayi siliyordu) bir hafta artik
/// dort beceri alaninin kazanimlarini birden tasiyor. 566 kayitta 15'ten
/// cok kazanim var; 6. sinif Turkce'de bir hafta 33 kazanim tasiyor.
/// Sinirsiz basilirsa satir tasiyor ve sayfa okunmaz oluyordu.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const teacher = TeacherProfileModel(
    id: 'test_teacher',
    firstName: 'Ayşe',
    lastName: 'Demir',
    gender: 'Kadın',
    branch: 'Türkçe',
    schoolName: 'Mimar Sinan Ortaokulu',
    schoolPrincipalName: 'Mehmet Yılmaz',
    email: 'ayse@meb.k12.tr',
  );

  Map<String, dynamic> hafta(int no, List<String> ciktilar) => {
        'meta': {
          'ders': 'Türkçe',
          'sinif': '6. Sınıf',
          'hafta': '$no. Hafta',
          'tarih_araligi': '14 - 18 Eylül 2026',
          'ders_saati': '6',
          'tema_unite': 'OYUN DÜNYASI',
        },
        'kazanimlar_ve_surec': {
          'ogrenme_ciktilari': ciktilar,
          'surec_bilesenleri': const ['a) Ipuclarini belirler.'],
        },
        'ozel_alanlar': const {
          'alan_becerileri': 'TAB1. Dinleme/İzleme',
          'kavramsal_beceriler': 'KB2.4. Çözümleme',
          'sosyal_duygusal_ogrenme_becerileri': 'SDB2.1. İletişim',
          'okuryazarlik_becerileri': 'OB1. Bilgi Okuryazarlığı',
          'degerler': 'D14. Saygı',
          'disiplinler_arasi_iliskiler': 'Sosyal Bilgiler',
        },
        'ogretim_sureci': const {},
      };

  test('Yillik plan PDF baytlari uretilir', () async {
    final bytes = await AnnualPlanPdfGenerator.generate(
      allWeeksPlanData: [hafta(1, const ['T.D.6.2. Strateji secimi'])],
      teacher: teacher,
      ders: 'Türkçe',
      sinif: '6. Sınıf',
      academicYear: '2026-2027',
    );

    expect(bytes, isA<Uint8List>());
    expect(bytes.length, greaterThan(1000));
    expect(bytes[0], 0x25); // %
    expect(bytes[1], 0x50); // P
    expect(bytes[2], 0x44); // D
    expect(bytes[3], 0x46); // F
  });

  test('KRITIK: 33 kazanimli hafta KESILMEDEN devam satirlarina bolunur', () {
    // 6. sinif Turkce'de gercek durum: dort beceri alani birden. Eskiden
    // ilk 8 madde basilip "… ve 25 kazanım daha" yaziliyordu; PDF kapisi
    // yillik planlarda 7619 kodun hic basilmadigini buldu.
    final ciktilar = List.generate(
      33,
      (i) => 'T.D.6.${i + 1}. Dinledigini/izledigini cozumleyebilme becerisi',
    );

    final parcalar = AnnualPlanPdfGenerator.parcalaForTest(ciktilar);
    final hepsi = parcalar.expand((p) => p).toList();

    expect(hepsi, ciktilar, reason: 'Her kazanim, sirasiyla ve eksiksiz basilmali');
    for (final p in parcalar) {
      expect(p.fold<int>(0, (t, m) => t + m.length + 2), lessThanOrEqualTo(1000),
          reason: 'Bir satir bir sayfadan uzun olursa pdf paketi TooManyPagesException atar');
    }
  });

  test('Baslik haftalik saati en sik hafta saatidir, ilk haftanin degil', () {
    Map<String, dynamic> h(String saat) => {
          'meta': {'ders_saati': saat}
        };
    // CYDEM 8: uyum haftasi saatsizdi, haritadan "2" geliyordu; MEB her hafta 5.
    expect(AnnualPlanPdfGenerator.haftalikSaat([h('2'), h('5'), h('5'), h('3+2'), h('5')]), '5');
    expect(AnnualPlanPdfGenerator.haftalikSaat([h('—'), h('')]), '—');
    expect(AnnualPlanPdfGenerator.haftalikSaat([]), '—');
    expect(AnnualPlanPdfGenerator.haftalikSaat([h('4'), h('2')]), '4');
  });

  test('Az kazanimli hafta tek satirda kalir', () {
    final ciktilar = List.generate(4, (i) => 'T.D.6.$i. Kazanim');
    expect(AnnualPlanPdfGenerator.parcalaForTest(ciktilar), [ciktilar]);
  });

  test('Butceden uzun tek kazanim kelime sinirindan bolunur, metin kaybolmaz', () {
    final uzun = 'ENG.8.1.R1. ${List.generate(400, (i) => 'kelime$i').join(' ')}';
    final parcalar = AnnualPlanPdfGenerator.parcalaForTest([uzun]);
    final maddeler = parcalar.expand((p) => p).toList();

    expect(maddeler.length, greaterThan(1));
    expect(maddeler.skip(1).every((m) => m.startsWith('(devam) ')), isTrue);
    final birlesik = [
      maddeler.first,
      ...maddeler.skip(1).map((m) => m.substring('(devam) '.length)),
    ].join(' ');
    expect(birlesik, uzun);
    for (final m in maddeler) {
      expect(m.length, lessThanOrEqualTo(1000));
    }
  });

  test('Bosluksuz uzun madde sonsuz donguye girmez', () {
    final parcalar = AnnualPlanPdfGenerator.parcalaForTest(['x' * 2500]);
    expect(parcalar.expand((p) => p).join().replaceAll('(devam) ', ''), 'x' * 2500);
  });

  test('Uzun Ingilizce kazanimli haftalar PDF olarak uretilir (sayfadan uzun satir yok)', () async {
    // Coklu Yabanci Dil Ingilizce 5 / Ingilizce 8 / Almanca 8 bu yuzden
    // TooManyPagesException veriyordu.
    final ciktilar = List.generate(
      40,
      (i) => 'ENG.8.${i + 1}.R1. ${List.generate(45, (j) => 'Students will be able to $j').join(' ')}',
    );
    final bytes = await AnnualPlanPdfGenerator.generate(
      allWeeksPlanData: [hafta(1, ciktilar), hafta(2, ciktilar)],
      teacher: teacher,
      ders: 'İngilizce',
      sinif: '8. Sınıf',
      academicYear: '2026-2027',
    );

    expect(bytes.length, greaterThan(1000));
    expect(bytes[0], 0x25);
  });

  test('33 kazanimli hafta PDF olarak da uretilebilir', () async {
    final bytes = await AnnualPlanPdfGenerator.generate(
      allWeeksPlanData: [
        hafta(
          1,
          List.generate(33, (i) => 'T.D.6.${i + 1}. Uzun kazanim metni'),
        ),
      ],
      teacher: teacher,
      ders: 'Türkçe',
      sinif: '6. Sınıf',
      academicYear: '2026-2027',
    );

    expect(bytes.length, greaterThan(1000));
    expect(bytes[0], 0x25);
  });
}
