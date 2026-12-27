import 'package:flutter/material.dart';

/// Çerçevesiz giriş alanı (27 Aralık 2026).
///
/// `border: InputBorder.none` tek başına çerçeveyi kaldırmaz: temadaki
/// `enabledBorder`, `focusedBorder` ve gri zemin (`filled`) yerinde kalır.
/// Alan kendi yuvarlak kutusunun içindeyse iç içe iki çerçeve görünür.
/// Veli sohbetinin yazma kutusunda kullanıcı bunu "iç içe iki dikdörtgen,
/// birinin kenarları daha yuvarlak" diye bildirdi; aynı hata 11 arama
/// kutusunda daha vardı.
///
/// Hata denetimindeki `cift-cerceve` kuralı, `border: InputBorder.none`
/// yazılan her alanda bu uzantıyı (ya da açık `enabledBorder`) ister.
extension CercevesizGirdi on InputDecoration {
  InputDecoration cercevesiz() => copyWith(
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        filled: false,
      );
}
