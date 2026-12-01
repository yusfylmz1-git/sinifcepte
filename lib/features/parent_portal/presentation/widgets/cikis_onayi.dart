import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';

/// Velinin "Çıkış yap" onayı: alttan açılan sayfa (1 Aralık 2026).
///
/// Kullanıcı: "veliden çıkış yap deyince açılan mesaj uyarısı tasarımsal
/// olarak çok kötü." Eskiden düz bir AlertDialog'du; düğmeler sağ altta
/// küçük, biri tema düğmesi biri yazı düğmesi, ne olacağı uzun bir
/// paragrafta. Şimdi: simge, kısa başlık, ne olacağını söyleyen iki satır,
/// başparmağın ulaştığı yerde tam genişlikte iki düğme. Dışarı dokunmak ya
/// da geri tuşu "Vazgeç" sayılır.
///
/// Onaylanırsa `true`.
Future<bool> cikisOnayiSor(BuildContext context) async {
  final sonuc = await showModalBottomSheet<bool>(
    context: context,
    // İçeriğe göre boy: varsayılan sınır ekranın 9/16'sı; küçük ekranda
    // ya da büyük yazı boyunda "Vazgeç" kesiliyordu.
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => const _CikisOnayi(),
  );
  return sonuc == true;
}

class _CikisOnayi extends StatelessWidget {
  const _CikisOnayi();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final yazi = isDark ? Colors.white : const Color(0xFF0F172A);
    final soluk = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final tema = Theme.of(context).textTheme.labelLarge;

    return Container(
      key: const ValueKey('veli_cikis_sayfasi'),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(22, 10, 22, 16 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Center(
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: isDark ? 0.2 : 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.logout_rounded, color: AppColors.danger, size: 26),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Çıkış yapılsın mı?',
            textAlign: TextAlign.center,
            style: AppFonts.outfit(fontSize: 18, fontWeight: FontWeight.w800, color: yazi),
          ),
          const SizedBox(height: 8),
          Text(
            'Çocuk bağlantılarınız ve yazışmalarınız silinmez. '
            'Yeniden Google ile giriş yaptığınızda kaldığınız yerden devam edersiniz.',
            textAlign: TextAlign.center,
            style: AppFonts.outfit(fontSize: 13.5, height: 1.45, color: soluk),
          ),
          const SizedBox(height: 22),
          FilledButton(
            key: const ValueKey('veli_cikis_onay'),
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              textStyle: tema?.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            child: const Text('Çıkış yap'),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('veli_cikis_vazgec'),
            onPressed: () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(
              foregroundColor: yazi,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              textStyle: tema?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            child: const Text('Vazgeç'),
          ),
        ],
      ),
    );
  }
}
