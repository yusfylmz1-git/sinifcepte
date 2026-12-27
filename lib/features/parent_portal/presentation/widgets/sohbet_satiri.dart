import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/cloud/bulut_hatasi.dart';
import '../../../../core/cloud/cloud_ids.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../core/utils/name_formatter.dart';
import '../../../../shared/widgets/gruplu_liste.dart';
import '../../../auth_profile/data/services/teacher_identity.dart';
import '../../../auth_profile/providers/teacher_profile_provider.dart';
import '../../data/gelen_kutusu.dart';
import '../../data/silinen_mesajlar.dart';
import '../../providers/cloud_communication_provider.dart';
import '../../providers/gelen_kutusu_provider.dart';
import 'parent_teacher_chat_modal.dart';

/// Yazışma satırlarını tek yüzeyde, WhatsApp listesi gibi gösterir.
Widget sohbetKutusu(List<Widget> satirlar) =>
    GrupKutusu(satirlar: satirlar, cizgiGirintisi: SohbetSatiri.cizgiGirintisi);

/// Öğretmen görünümünde bir yazışmayı açar, sonra "görüldü" işaretler.
///
/// Gelen kutusu ve sınıfın Veliler sayfası aynı yolu kullanır.
Future<void> ogretmenSohbetiAc(BuildContext context, WidgetRef ref, SohbetOzeti o) async {
  final teacher = ref.read(teacherProfileProvider);
  final uid = TeacherIdentity.resolve(teacher);
  if (!CloudIds.isValidUid(uid)) return;
  await ParentTeacherChatModal.show(
    context,
    classCloudId: o.classCloudId,
    studentCloudId: o.studentCloudId,
    studentName: o.studentName.isEmpty ? 'Öğrenci' : o.studentName,
    parentUserId: o.parentUserId,
    selfName: teacher.fullName,
    selfUid: uid,
    asTeacher: true,
    counterpartName: o.parentName.isEmpty ? 'Veli' : o.parentName,
    teacherUid: uid,
  );
  // Sohbet görüldü; öğretmenin bu sırada yazdıkları da bir sonraki delta
  // okumasıyla özete işlenir.
  await GelenKutusuDeposu(uid).gorulduIsaretle(o.anahtar);
  ref.invalidate(gelenKutusuProvider);
}

/// Sohbete basılı tutunca: yazışmayı bu telefondan siler (27 Aralık 2026).
///
/// Veli görmeye devam eder; yeni mesaj gelirse sohbet yalnız yeni mesajla
/// geri gelir. Gelen kutusu yalnız son mesajı tuttuğu için silinecek
/// mesajların kimlikleri buluttan bir kez okunur (sohbetin gösterdiği son
/// 50). Kimlikle silinir, zamanla değil: bkz. `silinen_mesajlar.dart`.
Future<void> ogretmenSohbetiSil(BuildContext context, WidgetRef ref, SohbetOzeti o) async {
  final uid = TeacherIdentity.resolve(ref.read(teacherProfileProvider));
  if (!CloudIds.isValidUid(uid)) return;
  final veli = o.parentName.isEmpty ? 'Veli' : veliAdi(o.parentName);
  final onay = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Sohbet silinsin mi?'),
      content: Text(
        '$veli ile yazışma yalnız bu telefondan silinir; veli görmeye devam eder. '
        'Yeni mesaj gelirse sohbet yeniden görünür.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        TextButton(
          key: const ValueKey('sil_onayla'),
          style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Sil'),
        ),
      ],
    ),
  );
  if (onay != true || !context.mounted) return;
  final mesajci = ScaffoldMessenger.of(context);
  final bulut = ref.read(cloudCommunicationRepositoryProvider);
  try {
    final hepsi = await bulut.fetchMessages(
      classCloudId: o.classCloudId,
      studentCloudId: o.studentCloudId,
      teacherUid: uid,
      hatayiBildir: true,
    );
    // Aynı öğrencinin öbür velisiyle yazışma bu sohbetin parçası değil.
    final silinecek = [for (final m in hepsi) if (m.parentUserId == o.parentUserId) m];
    final kalan = [for (final m in hepsi) if (m.parentUserId != o.parentUserId) m];
    if (!await SilinenMesajlar(uid).sil([for (final m in silinecek) m.id])) {
      mesajci.showSnackBar(const SnackBar(content: Text('Silinemedi. Tekrar deneyin.')));
      return;
    }
    final depo = GelenKutusuDeposu(uid);
    if (silinecek.isEmpty) {
      // Bulutta mesajı kalmamış sohbet: yalnız listeden kalkar.
      await depo.yukle();
      depo.sohbetler.remove(o.anahtar);
      await depo.kaydet();
    } else {
      await depo.silmeyiIsle(
        classCloudId: o.classCloudId,
        studentCloudId: o.studentCloudId,
        silinenler: silinecek,
        kalanlar: kalan,
      );
    }
    if (context.mounted) ref.invalidate(gelenKutusuProvider);
    mesajci.showSnackBar(const SnackBar(content: Text('Sohbet silindi.')));
  } catch (e) {
    debugPrint('Sohbet silinemedi: $e');
    mesajci.showSnackBar(
      SnackBar(content: Text(BulutHatasi.siniflandir(e).metin('Sohbet silinemedi'))),
    );
  }
}

/// "Anne: Ayşe AKBAY" → "Ayşe AKBAY".
String veliAdi(String metin) {
  final i = metin.indexOf(': ');
  return i > 0 ? metin.substring(i + 2).trim() : metin.trim();
}

/// Baş harfler ("Ayşe AKBAY" → "AA"; "ismail ışık" → "İI": Türkçe büyük harf).
String basHarfler(String ad) {
  final p = ad.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
  if (p.isEmpty) return '?';
  final ilk = p.first.characters.first; // denetim: bos-liste — boş parçalar süzüldü ve liste denetlendi
  final son = p.length > 1 ? p.last.characters.first : ''; // denetim: bos-liste — boş parçalar süzüldü
  return (ilk + son).toUpperTr();
}

/// Liste saati: bugün "14:05", dün "Dün", daha eski "12.11.26".
String sohbetSaati(DateTime t, {DateTime? simdi}) {
  final s = simdi ?? DateTime.now();
  String iki(int n) => n.toString().padLeft(2, '0');
  final gun = DateTime(t.year, t.month, t.day);
  final bugun = DateTime(s.year, s.month, s.day);
  final fark = bugun.difference(gun).inDays;
  if (fark == 0) return '${iki(t.hour)}:${iki(t.minute)}';
  if (fark == 1) return 'Dün';
  return '${iki(t.day)}.${iki(t.month)}.${iki(t.year % 100)}';
}

/// Yazışma satırı (1 Aralık 2026, "WhatsApp hissi").
///
/// Baş harfli yuvarlak, veli adı, altında öğrenci ve son mesaj; sağda
/// saat ve okunmamış sayısı (yeşil). Okunmamışta ad, saat ve önizleme
/// koyulaşır.
class SohbetSatiri extends StatelessWidget {
  const SohbetSatiri({
    super.key,
    required this.ozet,
    required this.onTap,
    this.onLongPress,
    this.sinifAdi = '',
  });

  final SohbetOzeti ozet;
  final VoidCallback onTap;

  /// Basılı tutunca (öğretmen listelerinde: sohbeti sil).
  final VoidCallback? onLongPress;

  /// Birden çok sınıf listelenirken öğrenci adının yanına yazılır.
  final String sinifAdi;

  static const yesil = Color(0xFF00A884);

  /// GrupKutusu ara çizgisinin girintisi: 14 kenar + 46 yuvarlak + 12 boşluk.
  static const cizgiGirintisi = 72.0;

  @override
  Widget build(BuildContext context) {
    final koyu = Theme.of(context).brightness == Brightness.dark;
    final o = ozet;
    final veli = o.parentName.isEmpty ? 'Veli' : veliAdi(o.parentName);
    final ogrenci = o.studentName.isEmpty ? 'Öğrenci' : o.studentName;
    final okunmamis = o.okunmamis > 0;
    final yazi = koyu ? Colors.white : const Color(0xFF111B21);
    final soluk = koyu ? const Color(0xFF8696A0) : const Color(0xFF667781);
    final onizleme = '${o.sonYazanVeli ? '' : 'Siz: '}${o.sonMesaj}';

    return InkWell(
      key: ValueKey('gk_sohbet_${o.anahtar}'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            CircleAvatar(
              radius: 23,
              backgroundColor: AppColors.primary.withValues(alpha: koyu ? 0.45 : 0.15),
              child: Text(
                basHarfler(veli),
                style: AppFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: koyu ? Colors.white : AppColors.primary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          veli,
                          style: AppFonts.outfit(
                            fontSize: 15.5,
                            fontWeight: okunmamis ? FontWeight.w800 : FontWeight.w600,
                            color: yazi,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        sohbetSaati(o.sonZaman),
                        style: AppFonts.outfit(
                          fontSize: 11.5,
                          fontWeight: okunmamis ? FontWeight.w700 : FontWeight.w400,
                          color: okunmamis ? yesil : soluk,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sinifAdi.isEmpty ? ogrenci : '$ogrenci · $sinifAdi',
                    style: AppFonts.outfit(fontSize: 12, fontWeight: FontWeight.w600, color: soluk),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          onizleme,
                          style: AppFonts.outfit(
                            fontSize: 13.5,
                            color: okunmamis ? yazi : soluk,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (okunmamis) ...[
                        const SizedBox(width: 8),
                        Container(
                          key: ValueKey('gk_okunmamis_${o.anahtar}'),
                          constraints: const BoxConstraints(minWidth: 21),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: yesil,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Text(
                            '${o.okunmamis}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
