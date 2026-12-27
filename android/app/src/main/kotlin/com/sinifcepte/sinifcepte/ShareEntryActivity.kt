package com.sinifcepte.sinifcepte

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle

/// WhatsApp ya da Dosyalar'dan gelen belgenin giriş kapısı.
///
/// ## Neden ayrı bir kapı (27 Aralık 2026)
/// Belge filtreleri eskiden doğrudan `MainActivity` üzerindeydi. WhatsApp
/// PDF'i kendi görev yığınında açar; `singleTop` yalnız aynı yığının en
/// üstündeki örneği yeniden kullandığı için Android, WhatsApp'ın içinde
/// İKİNCİ bir `MainActivity` başlatıyordu. İkinci örnek ayrı bir Flutter
/// motoru, yani ayrı bellek demek: öğretmen sınıfları orada yüklüyor,
/// kayıtlar telefona doğru yazılıyor, ama asıl penceredeki ekranlar
/// yüklemeden önceki boş hâlde kalıyordu.
///
/// Kullanıcı bildirimi (Redmi 12, ilk kurulum):
/// > "sınıfları yükledim sonra sayfalar arasında gezerken sınıflardaki
/// > öğrenciler bir anda kayboldu. sonra uygulamayı kapayıp açtım geldi."
///
/// Sistem günlüğünde iki örnek görüldü: biri uygulamanın kendi yığınında
/// (ana simgeden açılan), biri WhatsApp'ın yığınında (PDF ile açılan).
///
/// ## Ne yapar
/// Belgeyi izni varken önbelleğe kopyalar, yolu çalışan uygulamaya iletir
/// ve hemen kapanır. `NEW_TASK` var olan uygulama yığınını bulur;
/// `CLEAR_TOP | SINGLE_TOP` belgeyi var olan pencereye `onNewIntent` ile
/// teslim eder. Uygulama açık değilse normal şekilde başlatılır.
///
/// `singleTask` seçilmedi: o kip ana simgeden her dönüşte pencerenin
/// üstündeki ekranları (Google girişi, dosya seçici, kamera) kapatırdı.
/// Bu kapı yalnız belge geldiğinde devreye girer.
class ShareEntryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val path = SharedFile.copyToCache(this, intent)
        val forward = Intent(this, MainActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
            if (path != null) putExtra(MainActivity.EXTRA_SHARED_PATH, path)
        }
        startActivity(forward)
        finish()
    }
}

/// Paylaşılan ya da "birlikte aç" ile gelen belgeyi önbelleğe kopyalar.
///
/// Kaynağın okuma izni (WhatsApp'ın verdiği geçici izin) yalnız belgeyi
/// alan ekran açıkken geçerlidir; bu yüzden kopya kapı kapanmadan alınır.
object SharedFile {
    fun copyToCache(context: Context, intent: Intent?): String? {
        if (intent == null) return null
        val uri: Uri = when (intent.action) {
            Intent.ACTION_SEND -> extraStream(intent)
            Intent.ACTION_VIEW -> intent.data
            else -> null
        } ?: return null
        // Ad sorgusu izin reddinde (SecurityException) fırlatır; bozuk bir
        // paylaşım uygulamayı çökertmesin, yalnız belge gelmemiş sayılsın.
        val name = try {
            WhatsAppDocuments.queryDisplayName(context, uri)
        } catch (_: Exception) {
            null
        } ?: "sinif_listesi"
        return WhatsAppDocuments.copyUriToCache(context, uri, name)
    }

    private fun extraStream(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }
}
