import 'package:flutter/widgets.dart';

/// Pencerede (dialog / alt sayfa) kullanılan denetleyicileri pencere
/// ağaçtan TAMAMEN kalkınca kapatır.
///
/// ## Neden
///
/// `await showDialog(...)` pencerenin kapanma animasyonu bitmeden döner.
/// Hemen ardından `denetleyici.dispose()` çağırınca animasyon sırasında
/// yeniden çizilen `TextField` kapatılmış denetleyiciye yeniden bağlanıyor:
/// "A TextEditingController was used after being disposed" (27 Aralık
/// 2026, widget testiyle ölçüldü; düz yazımda bile). Hiç kapatmamak da
/// her açılışta bellekte kalan bir denetleyici demek.
///
/// Bu sarmalayıcı pencere gövdesiyle birlikte ağaca girer, pencere
/// kapanıp animasyonu bitince onunla birlikte çıkar ve denetleyicileri
/// o zaman kapatır.
///
/// ```dart
/// final ad = TextEditingController();
/// final tamam = await showDialog<bool>(
///   context: context,
///   builder: (ctx) => PencereDenetleyicileri(
///     denetleyiciler: [ad],
///     child: AlertDialog(content: TextField(controller: ad), ...),
///   ),
/// );
/// final metin = ad.text; // pencere döner dönmez oku
/// ```
///
/// Denetleyiciyi pencere döndükten sonra okumak sorun değil; ama yeniden
/// başka bir pencereye vermek yanlış olur (ilk pencereyle kapanır).
class PencereDenetleyicileri extends StatefulWidget {
  const PencereDenetleyicileri({
    super.key,
    required this.denetleyiciler,
    required this.child,
  });

  /// TextEditingController, FocusNode, ScrollController…
  final List<ChangeNotifier> denetleyiciler;
  final Widget child;

  @override
  State<PencereDenetleyicileri> createState() => _PencereDenetleyicileriState();
}

class _PencereDenetleyicileriState extends State<PencereDenetleyicileri> {
  @override
  void dispose() {
    for (final d in widget.denetleyiciler) {
      d.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
