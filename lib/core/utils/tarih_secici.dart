import 'package:flutter/material.dart';

/// Tarih seçici: başlangıç günü aralığın dışında kalamaz.
///
/// ## Neden (27 Aralık 2026)
/// `showDatePicker` başlangıç günü `firstDate`–`lastDate` dışındaysa hata
/// ayıklama derlemesinde assert'le düşer, yayında o günü seçtirmez. İki
/// yoldan oluyordu:
/// - Aralık sabit yılla yazılmıştı (`lastDate: DateTime(2027, 1, 1)`):
///   katılım ekranı 2 Ocak 2027'den sonra bugünü seçemeyecekti; sınav
///   seçicileri 2028'de, 2031'de sırayla bozulacaktı.
/// - Kayıtlı eski tarih (2024'teki sınavı düzenlemek, elle yazılmış ileri
///   bir tarih) aralığın dışına düşüyordu.
///
/// Aralık burada başlangıç gününü içine alacak kadar genişletilir; çağıran
/// sınırları bugünden türetir. Parametre adları `showDatePicker` ile aynı.
/// `zaman-bombasi` denetimi `showDatePicker`'ın doğrudan çağrılmasını
/// yakalar.
Future<DateTime?> tarihSec({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String? helpText,
  String? cancelText,
  String? confirmText,
  Locale? locale,
}) {
  final a = tarihSeciciAraligi(initialDate, firstDate, lastDate);
  // denetim: zaman-bombasi — tek giriş noktası; aralık yukarıda düzeltildi
  return showDatePicker(
    context: context,
    initialDate: a.baslangic,
    firstDate: a.ilk,
    lastDate: a.son,
    helpText: helpText,
    cancelText: cancelText,
    confirmText: confirmText,
    locale: locale,
  );
}

/// [tarihSec]'in hesabı. Gün olarak çalışır (saat atılır; seçici de öyle
/// karşılaştırır). Başlangıç aralığa girene kadar sınır genişler; ters
/// verilmiş sınırlar yer değiştirir.
({DateTime baslangic, DateTime ilk, DateTime son}) tarihSeciciAraligi(
  DateTime baslangic,
  DateTime ilk,
  DateTime son,
) {
  final b = DateUtils.dateOnly(baslangic);
  var i = DateUtils.dateOnly(ilk);
  var s = DateUtils.dateOnly(son);
  if (s.isBefore(i)) (i, s) = (s, i);
  if (b.isBefore(i)) i = b;
  if (b.isAfter(s)) s = b;
  return (baslangic: b, ilk: i, son: s);
}
