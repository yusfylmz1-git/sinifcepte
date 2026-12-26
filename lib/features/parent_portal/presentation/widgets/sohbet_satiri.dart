import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/cloud/cloud_ids.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../core/utils/name_formatter.dart';
import '../../../../shared/widgets/gruplu_liste.dart';
import '../../../auth_profile/data/services/teacher_identity.dart';
import '../../../auth_profile/providers/teacher_profile_provider.dart';
import '../../data/gelen_kutusu.dart';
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
    this.sinifAdi = '',
  });

  final SohbetOzeti ozet;
  final VoidCallback onTap;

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
