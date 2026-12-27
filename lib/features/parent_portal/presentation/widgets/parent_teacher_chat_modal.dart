import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../core/utils/name_formatter.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_colors.dart';
import '../../data/gelen_kutusu.dart';
import '../../data/moderasyon.dart';
import '../../data/silinen_mesajlar.dart';
import '../../data/repositories/cloud_communication_repository.dart';
import '../../providers/cloud_communication_provider.dart';
import '../../providers/gelen_kutusu_provider.dart';
import '../../providers/moderasyon_provider.dart';
import '../../data/services/communication_ids.dart';
import '../../data/services/messaging_window.dart';
import '../../../../core/cloud/bulut_hatasi.dart';
import '../../../../core/moderation/content_guard.dart';
import 'bildir_penceresi.dart';
import '../../../../core/theme/cercevesiz_girdi.dart';

/// Öğretmen ↔ veli birebir yazışma ekranı.
///
/// Aynı bileşen iki taraftan da açılır; farkı [asTeacher] belirler:
/// gönderilen mesajın `authorRole` alanı buna göre yazılır ve kural motoru
/// bunu doğrular (veli 'teacher' rolüyle mesaj gönderemez).
///
/// ## Yetki
/// - **Veli**: yalnızca kendi çocuğu hakkında yazışabilir
///   (`parentHasStudent` kuralı).
/// - **Öğretmen**: sınıfın sahibi ya da kadroda kayıtlı branş öğretmeni
///   olmalıdır (`isClassStaff`). Kadroya katılmamış öğretmen mesaj gönderemez.
///
/// ## Maliyet
/// Canlı dinleyici kullanılmaz (maliyet kararı #4). Mesajlar açılışta bir kez
/// çekilir, aşağı çekilerek yenilenir. Gönderim sonrası liste yerel olarak
/// güncellenir; sunucudan yeniden okuma yapılmaz.
///
/// ## Bildir ve engelle (18 Ekim 2026)
/// Google Play kullanıcı içeriği kuralı: karşı tarafın mesajı basılı
/// tutularak ya da ⋮ menüsünden bildirilir; kişi aynı menüden engellenir.
/// Engel kuralda uygulanır (engellenen yazamaz); açılışta iki okumayla
/// durum gösterilir. Bkz. `moderasyon.dart`.
///
/// ## Silme (27 Aralık 2026)
/// Mesaja basılı tutunca Kopyala / Sil / (karşı tarafınsa) Bildir; ⋮
/// menüsünde "Sohbeti sil". Silme yalnız bu telefondandır, karşı taraf
/// görmeye devam eder (kullanıcı kararı). Bkz. `silinen_mesajlar.dart`.
class ParentTeacherChatModal extends ConsumerStatefulWidget {
  final String classCloudId;
  final String studentCloudId;
  final String studentName;

  /// Sohbetin ait olduğu velinin UID'si.
  ///
  /// Veli tarafında kendi UID'si; öğretmen tarafında yazıştığı velinin.
  final String parentUserId;

  /// Ekranı açan kişinin adı (mesaj imzası).
  final String selfName;

  /// Ekranı açan kişinin Firebase UID'si.
  final String selfUid;

  /// true → öğretmen görünümü, false → veli görünümü.
  final bool asTeacher;

  /// Karşı tarafın adı (başlıkta gösterilir).
  final String counterpartName;

  /// Yazışmanın ait olduğu öğretmenin UID'si.
  ///
  /// Sohbetleri ayırır: bu alan olmadan velinin tüm öğretmenlerle
  /// yazışması tek listede birikiyor, her öğretmen diğerlerinin
  /// yazışmasını görebiliyordu.
  final String teacherUid;

  /// Sınıf öğretmeninin belirlediği görüşme günü (boşsa kısıt yok).
  final String meetingDay;

  /// Görüşme saat aralığı, örn. "13:30 - 14:15" (boşsa kısıt yok).
  final String meetingTime;

  /// Alt sayfa (modal) olarak mı gösteriliyor?
  ///
  /// false ise sabit yükseklik ve yuvarlatılmış üst köşeler uygulanmaz;
  /// bileşen bulunduğu alanı doldurur. Geniş ekranda mesajlar sekmesinin
  /// sağ panelinde böyle kullanılır.
  final bool asSheet;

  const ParentTeacherChatModal({
    super.key,
    required this.classCloudId,
    required this.studentCloudId,
    required this.studentName,
    required this.parentUserId,
    required this.selfName,
    required this.selfUid,
    required this.asTeacher,
    required this.counterpartName,
    required this.teacherUid,
    this.meetingDay = '',
    this.meetingTime = '',
    this.asSheet = true,
  });

  static Future<void> show(
    BuildContext context, {
    required String classCloudId,
    required String studentCloudId,
    required String studentName,
    required String parentUserId,
    required String selfName,
    required String selfUid,
    required bool asTeacher,
    required String counterpartName,
    required String teacherUid,
    String meetingDay = '',
    String meetingTime = '',
  }) {
    // Tam sayfa (1 Aralık 2026): eskiden yarım ekran alt sayfaydı;
    // kullanıcı "mesajlar WhatsApp hissi vermeli" dedi.
    return Navigator.of(context).push<void>(MaterialPageRoute<void>(
      // Sayfanın kendi ScaffoldMessenger'ı: "görüşme saati dışında",
      // "gönderilemedi", "engellendi" uyarıları sohbetin içinde görünsün
      // (18 Ekim 2026'da alt sayfanın arkasında kalıyorlardı).
      builder: (_) => ScaffoldMessenger(
        child: ParentTeacherChatModal(
          classCloudId: classCloudId,
          studentCloudId: studentCloudId,
          studentName: studentName,
          parentUserId: parentUserId,
          selfName: selfName,
          selfUid: selfUid,
          asTeacher: asTeacher,
          counterpartName: counterpartName,
          teacherUid: teacherUid,
          meetingDay: meetingDay,
          meetingTime: meetingTime,
        ),
      ),
    ));
  }

  @override
  ConsumerState<ParentTeacherChatModal> createState() =>
      _ParentTeacherChatModalState();
}

class _ParentTeacherChatModalState
    extends ConsumerState<ParentTeacherChatModal> {
  final _bodyCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  List<CloudMessage> _messages = const [];
  bool _loading = true;

  /// Veli şu an bu öğretmene yazabilir mi?
  ///
  /// Sunucuya hiç sorulmaz: `meetingDay`/`meetingTime` kadro satırından
  /// gelir ve o satır ekran açılırken zaten okunmuştur. Bu yüzden
  /// kısıtlamanın ek Firestore maliyeti yoktur.
  bool get _windowOpen => MessagingWindow.isOpen(
        meetingDay: widget.meetingDay,
        meetingTime: widget.meetingTime,
        now: DateTime.now(),
      );
  bool _sending = false;
  String? _error;
  EngelDurumu _engel = EngelDurumu.yok;

  /// Sohbetin karşı tarafı: öğretmen görünümünde veli, veli görünümünde
  /// öğretmen.
  String get _karsiUid => widget.asTeacher ? widget.parentUserId : widget.teacherUid;

  @override
  void initState() {
    super.initState();
    _loadMessages();
    _engelDurumunuOku();
  }

  Future<void> _engelDurumunuOku() async {
    final durum = await ref
        .read(moderasyonDeposuProvider)
        .engelDurumu(ben: widget.selfUid, karsi: _karsiUid);
    if (!mounted) return;
    setState(() => _engel = durum);
  }

  /// Karşı tarafın mesajını bildirir. [secili] basılı tutulan mesaj; menüden
  /// açılınca kullanıcı son mesajlar arasından seçer.
  Future<void> _bildir({CloudMessage? secili}) async {
    final karsininMesajlari = [
      for (final m in _messages.reversed)
        if (widget.asTeacher ? !m.isFromTeacher : m.isFromTeacher) m,
    ].take(10).toList();
    if (karsininMesajlari.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bildirilecek bir mesaj yok.')),
      );
      return;
    }
    final secim = await bildirimSec(
      context,
      kime: widget.counterpartName,
      seciliKimlik: secili?.id,
      adaylar: [
        for (final m in karsininMesajlari)
          BildirimAdayi(
            kimlik: m.id,
            metin: m.body,
            ust: DateFormat('dd.MM HH:mm').format(m.createdAt),
          ),
      ],
    );
    if (secim == null || !mounted) return;
    final ok = await bildirimGonder(
      context,
      ref,
      IcerikBildirimi(
        bildirenUid: widget.selfUid,
        bildirenRol: widget.asTeacher ? 'teacher' : 'parent',
        tur: BildirilenIcerik.mesaj,
        icerikId: secim.aday.kimlik,
        classCloudId: widget.classCloudId,
        studentCloudId: widget.studentCloudId,
        bildirilenUid: _karsiUid,
        bildirilenAd: widget.counterpartName,
        // Kural buluttaki gövdeyle birebir karşılaştırır; kırpılmaz.
        metin: secim.aday.metin,
        neden: secim.neden,
        not: secim.not,
        zaman: DateTime.now(),
      ),
    );
    if (!ok || !mounted || _engel.benEngelledim) return;

    final engelle = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Bu kişiyi engellemek ister misiniz?'),
        content: Text(
          '${widget.counterpartName} size mesaj gönderemez. Engeli bu pencerenin '
          '⋮ menüsünden kaldırabilirsiniz.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hayır')),
          TextButton(
            key: const ValueKey('bildir_sonra_engelle'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Engelle'),
          ),
        ],
      ),
    );
    if (engelle == true && mounted) await _engelDegistir(true);
  }

  /// Mesaja basılı tutunca açılan seçenekler.
  Future<void> _mesajMenusu(CloudMessage m, {required bool benim}) async {
    final secim = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('mesaj_kopyala'),
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Kopyala'),
              onTap: () => Navigator.pop(ctx, 'kopyala'),
            ),
            ListTile(
              key: const ValueKey('mesaj_sil'),
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Sil'),
              onTap: () => Navigator.pop(ctx, 'sil'),
            ),
            if (!benim)
              ListTile(
                key: const ValueKey('mesaj_bildir'),
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Bildir'),
                onTap: () => Navigator.pop(ctx, 'bildir'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (secim) {
      case 'kopyala':
        await Clipboard.setData(ClipboardData(text: m.body));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Mesaj kopyalandı.')),
        );
      case 'sil':
        await _sil([m], tumu: false);
      case 'bildir':
        await _bildir(secili: m);
    }
  }

  /// Mesajları bu telefondan siler; karşı taraf görmeye devam eder.
  ///
  /// Öğretmen görünümünde gelen kutusundaki sohbet özeti de düzeltilir:
  /// son mesaj silindiyse bir öncekini gösterir, hiç mesaj kalmadıysa
  /// sohbet listeden kalkar.
  Future<void> _sil(List<CloudMessage> silinecek, {required bool tumu}) async {
    if (silinecek.isEmpty) return;
    final kim = widget.asTeacher ? 'Veli' : 'Öğretmen';
    final onay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tumu ? 'Sohbet silinsin mi?' : 'Mesaj silinsin mi?'),
        content: Text(
          tumu
              ? 'Bu sohbetteki mesajlar yalnız bu telefondan silinir; $kim görmeye '
                  'devam eder. Yeni mesaj gelirse sohbet yeniden görünür.'
              : 'Mesaj yalnız bu telefondan silinir; $kim görmeye devam eder.',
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
    if (onay != true || !mounted) return;
    final ok = await SilinenMesajlar(widget.selfUid).sil([for (final m in silinecek) m.id]);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Silinemedi. Tekrar deneyin.')),
      );
      return;
    }
    final kimlikler = {for (final m in silinecek) m.id};
    setState(() {
      _messages = [for (final m in _messages) if (!kimlikler.contains(m.id)) m];
    });
    if (!widget.asTeacher) return;
    await GelenKutusuDeposu(widget.teacherUid).silmeyiIsle(
      classCloudId: widget.classCloudId,
      studentCloudId: widget.studentCloudId,
      silinenler: silinecek,
      kalanlar: _messages,
    );
    if (!mounted) return;
    ref.invalidate(gelenKutusuProvider);
  }

  Future<void> _engelleSor() async {
    final onay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${widget.counterpartName} engellensin mi?'),
        content: Text(
          widget.asTeacher
              ? 'Engellediğiniz veli size mesaj gönderemez; engeli kaldırana kadar siz '
                  'de yazamazsınız. Randevu talepleri ve durum bildirimleri (ör. erken '
                  'çıkış) öğrencinin güvenliği için gelmeye devam eder.'
              : 'Engellediğiniz öğretmen size mesaj gönderemez; engeli kaldırana kadar '
                  'siz de yazamazsınız. Sınıf duyuruları görünmeye devam eder; uygunsuz '
                  'bir duyuruyu duyurunun altından bildirebilirsiniz.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          TextButton(
            key: const ValueKey('engel_onayla'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Engelle'),
          ),
        ],
      ),
    );
    if (onay == true && mounted) await _engelDegistir(true);
  }

  Future<void> _engelDegistir(bool engelle) async {
    final depo = ref.read(moderasyonDeposuProvider);
    final ok = engelle
        ? await depo.engelle(ben: widget.selfUid, karsi: _karsiUid)
        : await depo.engeliKaldir(ben: widget.selfUid, karsi: _karsiUid);
    if (!mounted) return;
    // Başarıda SnackBar yok: alttaki şerit zaten değişiyor ve SnackBar
    // "Engeli kaldır" düğmesinin üstüne biniyordu.
    if (ok) {
      setState(() => _engel = EngelDurumu(benEngelledim: engelle, beniEngelledi: _engel.beniEngelledi));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('İşlem yapılamadı. İnternet bağlantınızı kontrol edin.')),
    );
  }

  @override
  void dispose() {
    _bodyCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// Mesajları tek seferlik okur.
  ///
  /// Delta uygulanmaz: sohbet açıldığında geçmişin tamamı (son 50) görünmeli.
  /// Sohbet nadiren açıldığı için bu, listener'a kıyasla çok daha ucuzdur.
  Future<void> _loadMessages() async {
    try {
      final list = await ref.read(cloudCommunicationRepositoryProvider).fetchMessages(
            classCloudId: widget.classCloudId,
            studentCloudId: widget.studentCloudId,
            teacherUid: widget.teacherUid,
            hatayiBildir: true,
          );
      // Bu telefondan silinenler gösterilmez.
      final silinen = SilinenMesajlar(widget.selfUid);
      await silinen.yukle();
      debugPrint('TESHIS sohbet oku: sinif=${widget.classCloudId} '
          'ogrenci=${widget.studentCloudId} ogretmen=${widget.teacherUid} '
          'mesaj=${list.length}');
      if (!mounted) return;

      setState(() {
        // Depo en yeniden eskiye döner; sohbet eskiden yeniye okunur.
        _messages = silinen.suz(list.reversed);
        _loading = false;
        _error = null;
      });
      _scrollToBottom();
    } catch (e, stackTrace) {
      debugPrint('Mesajlar yüklenemedi: $e\n$stackTrace');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = BulutHatasi.siniflandir(e).metin('Mesajlar yüklenemedi');
        });
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
    });
  }

  /// Tekrar denetiminin sohbet anahtarı: sınıf + öğrenci + öğretmen.
  String get _sohbetAnahtari =>
      '${widget.classCloudId}|${widget.studentCloudId}|${widget.teacherUid}';

  Future<void> _send() async {
    final body = CommunicationIds.clampBody(_bodyCtrl.text.trim());
    if (body.isEmpty || _sending) return;

    // Görüşme saati kısıtı yalnızca veli tarafında uygulanır; öğretmen
    // kendi belirlediği saate bağlı değildir.
    if (!widget.asTeacher && !_windowOpen) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(MessagingWindow.closedReason(
            meetingDay: widget.meetingDay,
            meetingTime: widget.meetingTime,
            now: DateTime.now(),
          )),
          backgroundColor: Colors.orange,
          duration: const Duration(seconds: 5),
        ),
      );
      return;
    }

    // Icerik denetimi: argo uyarir, spam engeller.
    //
    // Onceden HICBIR denetim yoktu; hakaret ve mesaj bombardimani
    // dogrudan gidiyordu. Denetim cihazda calisir (sifir bulut maliyeti);
    // kararli bir saldirgan atlatabilir. Ikinci katman: alici mesaji
    // bildirir ve kisiyi engeller (18 Ekim 2026, bkz. moderasyon.dart).
    final denetim = ContentGuard.instance.check(
      userId: widget.selfUid,
      body: body,
      sohbet: _sohbetAnahtari,
    );

    if (denetim.blocks) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(denetim.message!),
          backgroundColor: Colors.orange.shade700,
        ),
      );
      return;
    }

    if (denetim.verdict == ContentVerdict.offensive) {
      // Engellemez, dusundurur: Turkce'de yanlis alarm kacinilmaz
      // ("beden dersine top getirsin mi?" gibi). Kullaniciyi kilitlemek
      // filtrenin hic olmamasindan kotu olurdu.
      final devam = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            'Mesajınızı Gözden Geçirin',
            style: AppFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          content: Text(
            denetim.message!,
            style: AppFonts.outfit(fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Düzenle'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Yine de Gönder'),
            ),
          ],
        ),
      );
      if (devam != true || !mounted) return;
    }

    setState(() => _sending = true);

    // Kimlik yalnizca zaman damgasiydi: ayni milisaniyede gonderilen
    // iki mesaj ayni dokumana yaziliyor ve merge:false oldugu icin
    // ilki tamamen siliniyordu.
    final messageId = CommunicationIds.message(authorUid: widget.selfUid);

    try {
      final hata = await ref.read(cloudCommunicationRepositoryProvider).sendMessage(
            classCloudId: widget.classCloudId,
            messageId: messageId,
            studentCloudId: widget.studentCloudId,
            parentUserId: widget.parentUserId,
            // Kural motoru bu alanı doğrular: veli 'teacher' yazamaz.
            authorRole: widget.asTeacher ? 'teacher' : 'parent',
            authorName: widget.selfName,
            authorUid: widget.selfUid,
            teacherUid: widget.teacherUid,
            body: body,
            // Kadrodaki ogretmen gelen kutusunda ogrenciyi bu alandan gorur.
            studentName: widget.studentName,
          );

      // Teşhis (1 Aralık 2026): mesaj nereye yazıldı? Yalnız kimlikler;
      // ad ve metin yazılmaz. Telefon kaydında "TESHIS" ile aranır.
      debugPrint('TESHIS mesaj gonder: rol=${widget.asTeacher ? 'ogretmen' : 'veli'} '
          'sinif=${widget.classCloudId} ogrenci=${widget.studentCloudId} '
          'ogretmen=${widget.teacherUid} ben=${widget.selfUid} '
          'sonuc=${hata?.kod ?? 'OK'}');

      if (!mounted) return;

      if (hata != null) {
        setState(() => _sending = false);
        // Sebep ne ise o söylenir. Eskiden her hata "internet" sayılıyordu;
        // 23 Kasım 2026'da veli interneti açıkken bunu gördü, gerçek sebep
        // kuralın reddiydi.
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(hata.metin('Mesaj gönderilemedi')),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 6),
          ),
        );
        return;
      }

      // Sayac yalnizca GONDERILEN mesaj icin ilerler: uyariyi gorup
      // vazgecen kullanici hiz sinirini doldurmamali.
      ContentGuard.instance.recordSent(
        userId: widget.selfUid,
        body: body,
        sohbet: _sohbetAnahtari,
      );

      HapticFeedback.selectionClick();
      _bodyCtrl.clear();

      // Sunucudan yeniden okumak yerine listeyi yerel olarak büyüt:
      // gönderdiğimiz mesajın içeriğini zaten biliyoruz (maliyet kararı).
      setState(() {
        _messages = [
          ..._messages,
          CloudMessage(
            id: messageId,
            studentCloudId: widget.studentCloudId,
            parentUserId: widget.parentUserId,
            authorRole: widget.asTeacher ? 'teacher' : 'parent',
            authorName: widget.selfName,
            authorUid: widget.selfUid,
            teacherUid: widget.teacherUid,
            body: body,
            createdAt: DateTime.now(),
          ),
        ];
        _sending = false;
      });
      _scrollToBottom();
    } catch (e, stackTrace) {
      debugPrint('Mesaj gönderme hatası: $e\n$stackTrace');
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Mesaj gönderilirken bir sorun oluştu.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final r = _SohbetRenkleri(isDark);

    final content = Column(
      children: [
        _buildHeader(isDark),
        Expanded(child: _buildBody(isDark)),
        _buildComposer(isDark),
      ],
    );

    // Panel modunda (geniş ekran, sağ bölme) bileşen bulunduğu alanı
    // doldurur; tam sayfada kendi Scaffold'u olur.
    if (!widget.asSheet) {
      return ColoredBox(color: r.duvar, child: content);
    }

    // Tam sayfa (1 Aralık 2026): eskiden yarım ekran bir alt sayfaydı.
    // Kullanıcı "mesajlar WhatsApp hissi vermeli" dedi. Klavye payını
    // Scaffold kendisi verir. SnackBar bu Scaffold'da görünür (`show`
    // sayfaya kendi ScaffoldMessenger'ını verir).
    return Scaffold(
      backgroundColor: r.duvar,
      body: SafeArea(bottom: false, child: content),
    );
  }

  /// Karşı tarafın adını unvan/yakınlıktan ayırır.
  ///
  /// Gelen biçimler: "Anne: Ayşe AKBAY" (öğretmen görünümü) ve
  /// "Yusuf YILMAZ — Sınıf Öğretmeni" (veli görünümü). Başlıkta yalnız ad
  /// durur, unvan alt satıra iner; baş harfler de yalnız addan çıkar.
  static ({String ad, String rol}) _adVeRol(String metin) {
    final t = metin.trim();
    final tire = t.indexOf(' — ');
    if (tire > 0) return (ad: t.substring(0, tire).trim(), rol: t.substring(tire + 3).trim());
    final iki = t.indexOf(': ');
    if (iki > 0) return (ad: t.substring(iki + 2).trim(), rol: t.substring(0, iki).trim());
    return (ad: t, rol: '');
  }

  /// Ad soyadın baş harfleri ("Yusuf YILMAZ" → "YY").
  static String _basHarfler(String ad) {
    final parcalar = ad.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parcalar.isEmpty) return '?';
    final ilk = parcalar.first.characters.first; // denetim: bos-liste — boş parçalar süzüldü ve liste denetlendi
    final son = parcalar.length > 1 ? parcalar.last.characters.first : ''; // denetim: bos-liste — boş parçalar süzüldü
    return (ilk + son).toUpperTr();
  }

  Widget _buildHeader(bool isDark) {
    final r = _SohbetRenkleri(isDark);
    final kisi = _adVeRol(widget.counterpartName);
    final altSatir = [
      if (kisi.rol.isNotEmpty) kisi.rol,
      '${widget.studentName} hakkında',
    ].join(' · ');
    return Material(
      color: r.baslik,
      elevation: 0.5,
      child: Padding(
        padding: EdgeInsets.fromLTRB(widget.asSheet ? 4 : 14, 8, 4, 8),
        child: Row(
          children: [
            if (widget.asSheet)
              IconButton(
                tooltip: 'Geri',
                icon: Icon(Icons.arrow_back_rounded, color: r.yazi),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            CircleAvatar(
              radius: 19,
              backgroundColor: AppColors.primary.withValues(alpha: isDark ? 0.45 : 0.18),
              child: Text(
                _basHarfler(kisi.ad),
                style: AppFonts.outfit(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : AppColors.primary,
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    kisi.ad,
                    style: AppFonts.outfit(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: r.yazi,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    altSatir,
                    style: AppFonts.outfit(fontSize: 12, color: r.saat),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.refresh_rounded, size: 21, color: r.yazi),
              tooltip: 'Yenile',
              onPressed: _loading ? null : _loadMessages,
            ),
            PopupMenuButton<String>(
              key: const ValueKey('sohbet_menu'),
              tooltip: 'Diğer seçenekler',
              icon: Icon(Icons.more_vert_rounded, size: 21, color: r.yazi),
              onSelected: (secim) {
                if (secim == 'bildir') _bildir();
                if (secim == 'engelle') _engelleSor();
                if (secim == 'kaldir') _engelDegistir(false);
                if (secim == 'sil') _sil(List.of(_messages), tumu: true);
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  key: ValueKey('sohbet_bildir'),
                  value: 'bildir',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.flag_outlined, size: 20),
                    title: Text('Mesaj bildir'),
                  ),
                ),
                PopupMenuItem(
                  key: const ValueKey('sohbet_engel'),
                  value: _engel.benEngelledim ? 'kaldir' : 'engelle',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      _engel.benEngelledim ? Icons.lock_open_rounded : Icons.block_rounded,
                      size: 20,
                    ),
                    title: Text(_engel.benEngelledim ? 'Engeli kaldır' : 'Engelle'),
                  ),
                ),
                PopupMenuItem(
                  key: const ValueKey('sohbet_sil'),
                  value: 'sil',
                  // Silinecekler yüklenmiş mesajlardır; yüklenmeden silinemez.
                  enabled: !_loading && _error == null && _messages.isNotEmpty,
                  child: const ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.delete_sweep_outlined, size: 20),
                    title: Text('Sohbeti sil'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Duvarın ortasında küçük bilgi etiketi (gün ayracı, boş sohbet).
  Widget _ortaEtiket(bool isDark, String metin, {Key? key}) {
    final r = _SohbetRenkleri(isDark);
    return Center(
      key: key,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: r.etiket,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 1, offset: const Offset(0, 1)),
          ],
        ),
        child: Text(
          metin,
          textAlign: TextAlign.center,
          style: AppFonts.outfit(fontSize: 12, height: 1.4, color: r.saat),
        ),
      ),
    );
  }

  Widget _buildBody(bool isDark) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ortaEtiket(isDark, _error!),
              TextButton.icon(
                onPressed: _loadMessages,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Tekrar dene'),
              ),
            ],
          ),
        ),
      );
    }

    if (_messages.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 16, 32, 0),
          child: _ortaEtiket(
            isDark,
            widget.asTeacher
                ? 'Henüz mesaj yok. Veliye ilk mesajı siz gönderebilirsiniz.'
                : 'Henüz mesaj yok. Öğretmene ${widget.studentName} hakkında '
                    'ilk mesajı gönderebilirsiniz.',
          ),
        ),
      );
    }

    return ListView.builder(
      controller: _scrollCtrl,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      itemCount: _messages.length,
      itemBuilder: (context, idx) {
        final m = _messages[idx];
        final onceki = idx == 0 ? null : _messages[idx - 1];
        final yeniGun = onceki == null || !_ayniGun(onceki.createdAt, m.createdAt);
        final grupBasi = yeniGun ||
            onceki.isFromTeacher != m.isFromTeacher ||
            m.createdAt.difference(onceki.createdAt) > const Duration(minutes: 10);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (yeniGun) _ortaEtiket(isDark, _gunEtiketi(m.createdAt)),
            _buildBubble(m, isDark, grupBasi: grupBasi),
          ],
        );
      },
    );
  }

  static bool _ayniGun(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static const _aylar = [
    'Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran',
    'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık',
  ];

  /// "Bugün", "Dün", "12 Kasım" ya da başka yılsa "12 Kasım 2025".
  static String _gunEtiketi(DateTime t, {DateTime? simdi}) {
    final s = simdi ?? DateTime.now();
    final bugun = DateTime(s.year, s.month, s.day);
    final gun = DateTime(t.year, t.month, t.day);
    final fark = bugun.difference(gun).inDays;
    if (fark == 0) return 'Bugün';
    if (fark == 1) return 'Dün';
    final ay = _aylar[t.month - 1];
    return t.year == s.year ? '${t.day} $ay' : '${t.day} $ay ${t.year}';
  }

  Widget _buildBubble(CloudMessage m, bool isDark, {required bool grupBasi}) {
    final r = _SohbetRenkleri(isDark);
    // "Benim mesajım mı?" — rol karşılaştırması yeterli: sohbet birebirdir.
    final isMine = widget.asTeacher ? m.isFromTeacher : !m.isFromTeacher;
    final saat = DateFormat('HH:mm').format(m.createdAt);
    const yaricap = Radius.circular(10);

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      // Basılı tutunca: kopyala, sil, (karşı tarafınsa) bildir.
      child: GestureDetector(
        key: ValueKey('mesaj_${m.id}'),
        onLongPress: () => _mesajMenusu(m, benim: isMine),
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.78,
          ),
          margin: EdgeInsets.only(
            top: grupBasi ? 8 : 2,
            left: isMine ? 48 : 0,
            right: isMine ? 0 : 48,
          ),
          padding: const EdgeInsets.fromLTRB(9, 6, 8, 6),
          decoration: BoxDecoration(
            color: isMine ? r.benim : r.karsi,
            // Grubun ilk balonunda konuşana bakan köşe sivri: WhatsApp'taki
            // küçük çıkıntının yerini tutar.
            borderRadius: BorderRadius.only(
              topLeft: !isMine && grupBasi ? Radius.zero : yaricap,
              topRight: isMine && grupBasi ? Radius.zero : yaricap,
              bottomLeft: yaricap,
              bottomRight: yaricap,
            ),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.07), blurRadius: 1, offset: const Offset(0, 1)),
            ],
          ),
          // Saat sağ altta: kısa mesajda metnin yanında, uzun mesajda
          // altında. Metin düz `Text` kalır (ekran okuyucu ve arama için;
          // görünmez boşluk hilesi metni bozuyordu).
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 8,
            children: [
              Text(
                m.body,
                style: AppFonts.outfit(fontSize: 14.5, height: 1.35, color: r.yazi),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  saat,
                  style: AppFonts.outfit(fontSize: 11, color: r.saat),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Engel varsa yazma alanının yerinde durur.
  Widget? _engelSeridi(bool isDark) {
    final String metin;
    if (_engel.benEngelledim) {
      metin = widget.asTeacher
          ? 'Bu veliyi engellediniz; size mesaj gönderemez.'
          : 'Bu öğretmeni engellediniz; size mesaj gönderemez.';
    } else if (_engel.beniEngelledi) {
      metin = widget.asTeacher
          ? 'Veli bu sohbeti kapattı.'
          : 'Öğretmen bu sohbeti kapattı. Okulla doğrudan iletişime geçebilirsiniz.';
    } else {
      return null;
    }
    final r = _SohbetRenkleri(isDark);
    return Container(
      key: const ValueKey('sohbet_engel_seridi'),
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      color: r.baslik,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Icon(Icons.block_rounded, size: 18, color: r.saat),
            const SizedBox(width: 10),
            Expanded(
              child: Text(metin, style: AppFonts.outfit(fontSize: 12.5, height: 1.4, color: r.yazi)),
            ),
            if (_engel.benEngelledim)
              TextButton(
                key: const ValueKey('sohbet_engeli_kaldir'),
                onPressed: () => _engelDegistir(false),
                child: const Text('Engeli kaldır'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildComposer(bool isDark) {
    final serit = _engelSeridi(isDark);
    if (serit != null) return serit;
    final r = _SohbetRenkleri(isDark);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: r.kutu,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 1, offset: const Offset(0, 1)),
                  ],
                ),
                child: TextField(
                  controller: _bodyCtrl,
                  enabled: !_sending,
                  minLines: 1,
                  maxLines: 5,
                  // Sınır zaten CommunicationIds.clampBody ile uygulanıyordu
                  // ama kullanıcıya gösterilmiyordu: metin sessizce
                  // kırpılıyordu.
                  maxLength: 4000,
                  buildCounter: (_, {required currentLength, required isFocused, maxLength}) =>
                      currentLength > 3500
                          ? Text('$currentLength / $maxLength',
                              style: const TextStyle(fontSize: 11, color: Colors.orange))
                          : null,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Mesaj',
                    hintStyle: AppFonts.outfit(fontSize: 15, color: r.saat),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ).cercevesiz(),
                  style: AppFonts.outfit(fontSize: 15, color: r.yazi),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Material(
              color: _SohbetRenkleri.gonder,
              shape: const CircleBorder(),
              child: InkWell(
                key: const ValueKey('sohbet_gonder'),
                customBorder: const CircleBorder(),
                onTap: _sending ? null : _send,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: _sending
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.send_rounded, color: Colors.white, size: 21),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sohbet ekranının renkleri (1 Aralık 2026, "WhatsApp hissi").
///
/// Düzen ve renk dili WhatsApp'a yakın: bej duvar, sağda açık yeşil
/// kendi balonun, solda beyaz gelen balon, saat balonun içinde. Koyu
/// temada aynı düzenin koyu karşılıkları.
class _SohbetRenkleri {
  _SohbetRenkleri(this.koyu);

  final bool koyu;

  Color get duvar => koyu ? const Color(0xFF0B141A) : const Color(0xFFEFEAE2);
  Color get baslik => koyu ? const Color(0xFF202C33) : const Color(0xFFF7F8FA);
  Color get benim => koyu ? const Color(0xFF005C4B) : const Color(0xFFD9FDD3);
  Color get karsi => koyu ? const Color(0xFF202C33) : Colors.white;
  Color get kutu => koyu ? const Color(0xFF2A3942) : Colors.white;
  Color get etiket => koyu ? const Color(0xFF182229) : const Color(0xFFFFFFFF);
  Color get yazi => koyu ? const Color(0xFFE9EDEF) : const Color(0xFF111B21);
  Color get saat => koyu ? const Color(0xFF8696A0) : const Color(0xFF667781);
  static const gonder = Color(0xFF00A884);
}

/// Sohbeti alt sayfa olmadan, bulunduğu alanı doldurarak gösterir.
///
/// Mesajlar sekmesinin geniş ekran düzeninde sağ panelde kullanılır
/// (solda öğretmen listesi, sağda yazışma).
class ParentTeacherChatPanel extends StatelessWidget {
  final String classCloudId;
  final String studentCloudId;
  final String studentName;
  final String parentUserId;
  final String selfName;
  final String selfUid;
  final bool asTeacher;
  final String counterpartName;
  final String teacherUid;
  final String meetingDay;
  final String meetingTime;

  const ParentTeacherChatPanel({
    super.key,
    required this.classCloudId,
    required this.studentCloudId,
    required this.studentName,
    required this.parentUserId,
    required this.selfName,
    required this.selfUid,
    required this.asTeacher,
    required this.counterpartName,
    required this.teacherUid,
    this.meetingDay = '',
    this.meetingTime = '',
  });

  @override
  Widget build(BuildContext context) {
    return ParentTeacherChatModal(
      classCloudId: classCloudId,
      studentCloudId: studentCloudId,
      studentName: studentName,
      parentUserId: parentUserId,
      selfName: selfName,
      selfUid: selfUid,
      asTeacher: asTeacher,
      counterpartName: counterpartName,
      teacherUid: teacherUid,
      meetingDay: meetingDay,
      meetingTime: meetingTime,
      asSheet: false,
    );
  }
}
