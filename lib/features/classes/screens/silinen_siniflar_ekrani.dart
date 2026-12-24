import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_fonts.dart';
import '../../../data/repositories/silinen_sinif_deposu.dart';
import '../../../shared/widgets/custom_app_bar.dart';
import '../../../shared/widgets/gruplu_liste.dart';
import '../providers/class_provider.dart';

/// Silinen sınıflar: 30 gün geri alınabilir (VELI_BAG_TASARIMI Ö2,
/// kullanıcı kararı 1 Aralık 2026). Sınıflar ⋮ menüsünden açılır; menü
/// satırı yalnız saklanan sınıf varken görünür.
///
/// Geri alınan sınıfın veli bağları dönmez (kullanıcı kararı): silmede
/// kapanmışlardı, öğretmen velilere yeni kod verir.
class SilinenSiniflarEkrani extends ConsumerWidget {
  const SilinenSiniflarEkrani({super.key});

  static Future<void> ac(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SilinenSiniflarEkrani()),
      );

  static String durum(SilinenSinif s, DateTime simdi) {
    final gun = s.kalanGun(simdi);
    final ne = gun == 0 ? 'bugün kalıcı olarak silinir' : '$gun gün sonra kalıcı olarak silinir';
    return '${s.ogrenciSayisi} öğrenci · $ne';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final liste = ref.watch(silinenSiniflarProvider);
    final soluk = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final simdi = DateTime.now();
    final siniflar = liste.valueOrNull ?? const <SilinenSinif>[];

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : const Color(0xFFF8FAFC),
      appBar: const CustomAppBar(title: 'Silinen sınıflar', subtitle: '30 gün içinde geri alınabilir'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
          children: [
            if (liste.isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
              )
            else if (siniflar.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Silinen sınıf yok.',
                  key: const ValueKey('silinen_sinif_yok'),
                  textAlign: TextAlign.center,
                  style: AppFonts.outfit(fontSize: 13, color: soluk),
                ),
              )
            else ...[
              Text(
                'Sildiğiniz sınıf 30 gün burada durur, sonra kalıcı olarak silinir. Geri '
                'aldığınız sınıf öğrencileri, notları ve bütün kayıtlarıyla döner. Velilerin '
                'bağlantısı kapalı kalır; velilere yeni kod verirsiniz.',
                style: AppFonts.outfit(fontSize: 12.5, height: 1.45, color: soluk),
              ),
              const SizedBox(height: 14),
              GrupKutusu(
                key: const ValueKey('silinen_siniflar_karti'),
                satirlar: [
                  for (final s in siniflar)
                    GrupSatiri(
                      key: ValueKey('silinen_${s.kimlik}'),
                      ikon: Icons.restore_from_trash_rounded,
                      ad: s.ad,
                      alt: durum(s, simdi),
                      onTap: () => _secenekler(context, ref, s),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _secenekler(BuildContext context, WidgetRef ref, SilinenSinif s) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final secim = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: isDark ? AppColors.darkCardBackground : Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.ad, style: AppFonts.outfit(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(durum(s, DateTime.now()), style: AppFonts.outfit(fontSize: 13, color: Colors.grey)),
              const SizedBox(height: 18),
              FilledButton.icon(
                key: const ValueKey('sinifi_geri_al'),
                onPressed: () => Navigator.of(ctx).pop('geri'),
                icon: const Icon(Icons.restore_rounded, size: 18),
                label: const Text('Geri al'),
              ),
              const SizedBox(height: 6),
              TextButton(
                key: const ValueKey('sinifi_kalici_sil'),
                onPressed: () => Navigator.of(ctx).pop('sil'),
                style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                child: const Text('Kalıcı olarak sil'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || secim == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final depo = ref.read(silinenSinifDeposuProvider);

    if (secim == 'geri') {
      final hata = await depo.geriAl(s.kimlik);
      ref.invalidate(silinenSiniflarProvider);
      if (hata == null) await ref.read(classListProvider.notifier).loadClasses();
      messenger.showSnackBar(SnackBar(
        content: Text(hata ?? '${s.ad} geri alındı. Velileri yeniden bağlamak için yeni kod verin.'),
        backgroundColor: hata == null ? const Color(0xFF10B981) : Colors.orange,
        duration: const Duration(seconds: 5),
      ));
      return;
    }

    final onay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${s.ad} kalıcı olarak silinsin mi?'),
        content: const Text('Sınıf ve öğrencilerinin kayıtları bir daha geri alınamaz.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Kalıcı olarak sil'),
          ),
        ],
      ),
    );
    if (onay != true) return;
    await depo.kaliciSil(s.kimlik);
    ref.invalidate(silinenSiniflarProvider);
    messenger.showSnackBar(SnackBar(content: Text('${s.ad} kalıcı olarak silindi.')));
  }
}
