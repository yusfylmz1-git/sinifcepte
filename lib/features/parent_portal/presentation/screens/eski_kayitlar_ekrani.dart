import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/cloud/cloud_ids.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../shared/widgets/custom_app_bar.dart';
import '../../../../shared/widgets/gruplu_liste.dart';
import '../../../auth_profile/data/services/teacher_identity.dart';
import '../../../auth_profile/providers/teacher_profile_provider.dart';
import '../../data/repositories/devir_deposu.dart';
import '../../providers/cloud_communication_provider.dart';
import '../../providers/gelen_kutusu_provider.dart';
import '../widgets/sohbet_satiri.dart';
import 'sinif_devri_ekrani.dart' show devirDeposuProvider;

/// Eski kayıtlar: telefonda artık olmayan (silinmiş) sınıf ya da
/// öğrenciye bağlı kalmış veliler ve onların yazışmaları (1 Aralık 2026).
///
/// ## Neden ayrı ekran
/// Eskiden bu sınıflar gelen kutusunda "5-A (eski kayıt)" çipiyle bugünkü
/// sınıfların arasına karışıyordu. Kullanıcı: "eski kayıtları tuttuğumuz
/// bir sekme olmalı, orada listelenmeli." Gelen kutusunda ve Veliler
/// sayfasında yalnız buraya götüren tek satır kalır; o satır da eski kayıt
/// yoksa hiç çizilmez.
///
/// Yazışmalar okunur (veli oraya yazdıysa mesaj kaybolmasın); bağlar
/// kaldırılınca veli kendi ekranında "yeni kod isteyin" uyarısını görür.
///
/// Yeniden eşleştirme (A5, 23 Aralık 2026): telefon yedeksiz değişti ya da
/// sınıf yeniden yüklendiyse öğrenci telefonda yeni kayıtla durur. Okul
/// numarası ve adı tutanlar ayrı grupta gösterilir; veliler tek dokunuşla
/// yeni kayda taşınır, kod girmeden devam ederler ve hiçbir şey görmezler
/// (kullanıcı kararı). Kaldırma yalnız eşleşmeyenlere uygulanır.
class EskiKayitlarEkrani extends ConsumerWidget {
  const EskiKayitlarEkrani({super.key});

  static Future<void> ac(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const EskiKayitlarEkrani()),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baglar = ref.watch(sahipsizVeliBaglariProvider);
    final sohbetler = ref.watch(gelenKutusuProvider).valueOrNull?.eskiSohbetler ?? const [];
    final sahipsiz = baglar.valueOrNull?.sahipsiz ?? const [];
    final eslestirme = ref.watch(yenidenEslestirmeProvider).valueOrNull ?? YenidenEslestirme.bos;
    final eslesen = eslestirme.eslesen;
    // Yeni kaydı bulunanlar taşınır; kaldırma yalnız ötekilere.
    final kalan = eslesen.isEmpty ? sahipsiz : eslestirme.eslesmeyenBaglar;
    final soluk = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : const Color(0xFFF8FAFC),
      appBar: const CustomAppBar(
        title: 'Eski kayıtlar',
        subtitle: 'Silinmiş sınıf ve öğrencilere bağlı veliler',
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(sahipsizVeliBaglariProvider);
            ref.invalidate(gelenKutusuProvider);
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
            children: [
              if (baglar.isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
                )
              else if (sahipsiz.isEmpty && sohbetler.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    'Eski kayıt yok. Bir sınıfı ya da öğrenciyi sildiğinizde bağlı '
                    'veliler kendiliğinden ayrılır; ayrılamayanlar burada görünür.',
                    key: const ValueKey('eski_kayit_yok'),
                    textAlign: TextAlign.center,
                    style: AppFonts.outfit(fontSize: 13, height: 1.45, color: soluk),
                  ),
                )
              else ...[
                Text(
                  'Bu veliler telefonunuzda olmayan bir öğrenci kaydına bağlı; '
                  'yazdıkları bugünkü sınıflarınıza düşmez. Bağlantıyı kaldırın ve '
                  'veliye yeni kod verin. Telefon değiştirdiyseniz önce yedeğinizi '
                  'geri yükleyin.',
                  style: AppFonts.outfit(fontSize: 12.5, height: 1.45, color: soluk),
                ),
                if (sohbetler.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  const GrupBasligi('YAZIŞMALAR'),
                  const SizedBox(height: 7),
                  sohbetKutusu([
                    for (final o in sohbetler)
                      SohbetSatiri(
                        ozet: o,
                        onTap: () => ogretmenSohbetiAc(context, ref, o),
                        onLongPress: () => ogretmenSohbetiSil(context, ref, o),
                      ),
                  ]),
                ],
                if (eslesen.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  GrupBasligi('YENİ KAYDI BULUNANLAR', etiket: '${eslesen.length}'),
                  const SizedBox(height: 7),
                  Text(
                    'Bu öğrenciler telefonunuzda yeni bir kayıtla duruyor (okul numarası ve adı tutuyor). '
                    'Velilerini yeni kayda taşırsanız kod girmeden yazışmaya devam ederler.',
                    style: AppFonts.outfit(fontSize: 12.5, height: 1.45, color: soluk),
                  ),
                  const SizedBox(height: 7),
                  GrupKutusu(
                    key: const ValueKey('eslesen_kart'),
                    satirlar: [
                      for (final e in eslesen)
                        GrupSatiri(
                          ikon: Icons.swap_horiz_rounded,
                          ad: '${e.yeni.firstName} ${e.yeni.lastName}'.trim(),
                          alt: '${e.sinif.name} · No ${e.yeni.schoolNumber} · ${e.eski.veliSayisi} veli',
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      key: const ValueKey('yeniden_eslestir'),
                      onPressed: () => _tasi(context, ref, eslestirme),
                      icon: const Icon(Icons.link_rounded, size: 18),
                      label: const Text('Velileri yeni kayda taşı'),
                    ),
                  ),
                ],
                if (kalan.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  GrupBasligi(eslesen.isEmpty ? 'BAĞLI VELİLER' : 'KAYDI BULUNAMAYANLAR', etiket: '${kalan.length}'),
                  const SizedBox(height: 7),
                  GrupKutusu(
                    key: const ValueKey('sahipsiz_veli_karti'),
                    satirlar: [
                      for (final b in kalan)
                        GrupSatiri(
                          ikon: Icons.person_off_outlined,
                          ad: b.bag.studentName.isEmpty ? 'Öğrenci' : b.bag.studentName,
                          alt: [
                            '${b.bag.relation}${b.bag.parentName.isEmpty ? '' : ': ${b.bag.parentName}'}',
                            if (b.bag.className.isNotEmpty) b.bag.className,
                          ].join(' · '),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      key: const ValueKey('sahipsiz_kaldir'),
                      onPressed: () => _kaldir(
                        context,
                        ref,
                        SahipsizBaglar(hepsi: baglar.requireValue.hepsi, sahipsiz: kalan),
                      ),
                      icon: const Icon(Icons.link_off_rounded, size: 18),
                      label: const Text('Bağlantıları kaldır'),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Yeni kaydı bulunan öğrencilerin velilerini taşır (A5). İnternet ister:
  /// öğretmen ekrandayken sonucu görür; internet yoksa bekleyen işe yazılmaz.
  Future<void> _tasi(BuildContext context, WidgetRef ref, YenidenEslestirme e) async {
    final messenger = ScaffoldMessenger.of(context);
    final ogretmen = ref.read(teacherProfileProvider);
    final uid = TeacherIdentity.resolve(ogretmen);
    if (!CloudIds.isValidUid(uid) || e.eslesen.isEmpty) return;

    // Hedef sınıfların odası (duyuru/mesaj odası) yoksa kurulur.
    final iletisim = ref.read(cloudCommunicationRepositoryProvider);
    final siniflar = {for (final x in e.eslesen) x.sinif.id: x.sinif};
    for (final sinif in siniflar.values) {
      final ok = await iletisim.ensureClassRoom(
        classCloudId: CloudIds.classId(teacherUid: uid, localClassId: sinif.id!),
        className: sinif.name,
        teacherUid: uid,
        teacherName: ogretmen.fullName,
        schoolId: ogretmen.schoolId ?? '',
        schoolName: ogretmen.schoolName,
      );
      if (!ok) {
        messenger.showSnackBar(const SnackBar(
          content: Text('Veliler taşınamadı: internet bağlantısı yok. Bağlanınca yeniden deneyin.'),
        ));
        return;
      }
    }

    final r = await ref.read(devirDeposuProvider).baglariTasi([
      for (final x in e.eslesen)
        BagTasima(
          eski: x.eski.eskiOgrenci,
          yeni: CloudIds.studentId(teacherUid: uid, localStudentId: x.yeni.id!),
          sinif: CloudIds.classId(teacherUid: uid, localClassId: x.yeni.classId),
          sinifAdi: x.sinif.name,
          ogrenciAdi: '${x.yeni.firstName} ${x.yeni.lastName}'.trim(),
          okulNo: x.yeni.schoolNumber,
        ),
    ]);
    ref.invalidate(sahipsizVeliBaglariProvider);
    ref.invalidate(gelenKutusuProvider);
    messenger.showSnackBar(SnackBar(
      content: Text(r.hata == null
          ? '${r.tasinan} veli yeni kayda taşındı; kod girmeden yazışmaya devam edebilirler.'
          : 'Veliler taşınamadı. ${r.hata}'),
    ));
  }

  Future<void> _kaldir(BuildContext context, WidgetRef ref, SahipsizBaglar baglar) async {
    final onay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Bağlantılar kaldırılsın mı?'),
        content: Text(
          '${baglar.sahipsiz.length} veli bağlantısı ve kodu kapatılacak. '
          'Veliler mesajlaşmaya devam etmek için sizden yeni kod ister.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Kaldır')),
        ],
      ),
    );
    if (onay != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final sonuc = await sahipsizBaglariKaldir(ref, baglar);
    messenger.showSnackBar(SnackBar(
      content: Text(sonuc.hataVar
          ? '${sonuc.kaldirilan} bağlantı kaldırıldı; bazıları kaldırılamadı. '
              'Aşağı çekip yeniden deneyin.'
          : '${sonuc.kaldirilan} bağlantı kaldırıldı. Velilere sınıfın Veliler '
              'sayfasından yeni kod verebilirsiniz.'),
    ));
  }
}

/// "Eski kayıtlar · 2 veli" satırı: eski kayıt yoksa hiç çizilmez.
///
/// Gelen kutusunun ve Veliler sayfasının dibinde durur.
class EskiKayitlarSatiri extends ConsumerWidget {
  const EskiKayitlarSatiri({super.key, this.ustBosluk = 18});

  /// Satır görünürse üstünde bırakılan boşluk.
  final double ustBosluk;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sahipsiz = ref.watch(sahipsizVeliBaglariProvider).valueOrNull?.sahipsiz ?? const [];
    final d = ref.watch(gelenKutusuProvider).valueOrNull;
    final sohbet = d?.eskiSohbetler.length ?? 0;
    final okunmamis = d?.eskiOkunmamis ?? 0;
    if (sahipsiz.isEmpty && sohbet == 0) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: ustBosluk),
      child: GrupKutusu(satirlar: [
        GrupSatiri(
          key: const ValueKey('eski_kayitlar'),
          ikon: Icons.inventory_2_outlined,
          ad: 'Eski kayıtlar',
          alt: [
            if (sahipsiz.isNotEmpty) '${sahipsiz.length} veli silinmiş kayda bağlı',
            if (okunmamis > 0) '$okunmamis okunmamış mesaj' else if (sohbet > 0) '$sohbet yazışma',
          ].join(' · '),
          uyari: okunmamis > 0 || sahipsiz.isNotEmpty,
          onTap: () => EskiKayitlarEkrani.ac(context),
        ),
      ]),
    );
  }
}
