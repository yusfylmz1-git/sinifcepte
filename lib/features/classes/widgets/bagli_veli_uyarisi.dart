import 'package:flutter/material.dart';

/// Silme penceresinde bağlı veli satırı (VELI_BAG_TASARIMI Ö12).
///
/// Aynı öğrenci yanlışlıkla iki kez eklenip biri silinirken velinin bağlı
/// olduğu kayıt gidebiliyordu; pencere bunu söylemiyordu. Sayı buluttan
/// gelir: gelene kadar, veli yoksa ya da okunamazsa satır hiç görünmez
/// (öğretmene "okunamadı" gibi bir sistem cümlesi gösterilmez).
class BagliVeliUyarisi extends StatelessWidget {
  const BagliVeliUyarisi({super.key, required this.sayi, required this.metin});

  /// Pencere açılmadan önce başlatılır (her çizimde yeniden okunmasın).
  final Future<int?> sayi;
  final String Function(int n) metin;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return FutureBuilder<int?>(
      future: sayi,
      builder: (context, s) {
        final n = s.data ?? 0;
        if (n <= 0) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.family_restroom_rounded, size: 18, color: Color(0xFFF59E0B)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  metin(n),
                  key: const ValueKey('bagli_veli_uyarisi'),
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Öğrenci silme penceresi için ("Bu öğrenciye" / "Bu öğrencilere").
String ogrenciSilmeVeliMetni(int n, {required bool tekOgrenci}) {
  final kime = tekOgrenci ? 'Bu öğrenciye' : 'Bu öğrencilere';
  final bag = n == 1 ? 'bağlantısı' : 'bağlantıları';
  final veli = n == 1 ? 'veliye' : 'velilere';
  return '$kime bağlı $n veli var. Silinince $bag kapanır; $veli öğrenci kaydının silindiği bildirilir.';
}

/// Sınıf silme penceresi için: geri alınan sınıfta bağlar dönmez (Ö2).
String sinifSilmeVeliMetni(int n) {
  final bag = n == 1 ? 'bağlantısı' : 'bağlantıları';
  final veli = n == 1 ? 'veliye' : 'velilere';
  return 'Bu sınıfa bağlı $n veli var. Silinince $bag kapanır; sınıfı geri alsanız da dönmez, '
      '$veli yeni kod vermeniz gerekir.';
}
