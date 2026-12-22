import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/cloud/cloud_ids.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../data/models/class_model.dart';
import '../../../../data/repositories/student_repository.dart';
import '../../../../shared/widgets/custom_app_bar.dart';
import '../../../../shared/widgets/gruplu_liste.dart';
import '../../../auth_profile/data/services/teacher_identity.dart';
import '../../../auth_profile/providers/teacher_profile_provider.dart';
import '../../data/repositories/devir_deposu.dart';
import '../../providers/cloud_communication_provider.dart';
import '../../providers/gelen_kutusu_provider.dart';
import '../../providers/parent_token_provider.dart';

/// Testte sahte depo verilebilsin diye.
final devirDeposuProvider = Provider<DevirDeposu>((ref) => DevirDeposu());

Future<void> _git(BuildContext context, Widget hedef) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => hedef));

Color _soluk(bool isDark) => isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
Color _yazi(bool isDark) => isDark ? Colors.white : const Color(0xFF0F172A);

Widget _metin(bool isDark, String s) => Text(s, style: AppFonts.outfit(fontSize: 13, height: 1.45, color: _soluk(isDark)));

/// Sınıf devri (Ö10, 22 Aralık 2026): sınıf öğretmeni değişince veliler
/// yeni öğretmene taşınır; veliler yeni kod girmez.
///
/// Kullanıcı kararları: mesaj geçmişi taşınmaz (eski öğretmende kalır);
/// eşleşmeyen velinin bağı kapanır, veli yeni öğretmenden kod ister;
/// eski öğretmenin telefonundaki sınıfa dokunulmaz; kod 7 gün geçerli.
class SinifDevriEkrani extends StatelessWidget {
  const SinifDevriEkrani({super.key, required this.classModel});
  final ClassModel classModel;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : const Color(0xFFF8FAFC),
      appBar: CustomAppBar(title: 'Sınıf devri', subtitle: classModel.name),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            _metin(
              isDark,
              'Sınıf öğretmenliği bir öğretmenden ötekine geçince velilerin bağlantısı yeni öğretmene '
              'taşınır; veliler yeni kod girmez. Yazışmalar önceki öğretmende kalır, yeni öğretmen '
              'göremez.',
            ),
            const SizedBox(height: 16),
            GrupKutusu(satirlar: [
              GrupSatiri(
                key: const ValueKey('devir_ver'),
                ikon: Icons.outbox_rounded,
                ad: 'Sınıfı devrediyorum',
                alt: 'Devir kodu üretin, yeni öğretmene verin',
                onTap: () => _git(context, DevirVerEkrani(classModel: classModel)),
              ),
              GrupSatiri(
                key: const ValueKey('devir_al'),
                ikon: Icons.move_to_inbox_rounded,
                ad: 'Sınıfı devralıyorum',
                alt: 'Önceki öğretmenin verdiği kodu girin',
                onTap: () => _git(context, DevirAlEkrani(classModel: classModel)),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Eski öğretmen: devir kodu üretir, gösterir, iptal eder.
class DevirVerEkrani extends ConsumerStatefulWidget {
  const DevirVerEkrani({super.key, required this.classModel});
  final ClassModel classModel;

  @override
  ConsumerState<DevirVerEkrani> createState() => _DevirVerEkraniState();
}

class _DevirVerEkraniState extends ConsumerState<DevirVerEkrani> {
  ({String kod, DateTime sonGun})? _etkin;
  bool _yukleniyor = true;
  bool _calisiyor = false;

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle() async {
    final e = await ref.read(devirDeposuProvider).etkinKod(widget.classModel.id ?? 0);
    if (!mounted) return;
    setState(() {
      _etkin = e;
      _yukleniyor = false;
    });
  }

  void _bildir(String s, {bool hata = false}) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(s), backgroundColor: hata ? Colors.orange : null),
      );

  Future<void> _olustur() async {
    final ogretmen = ref.read(teacherProfileProvider);
    final uid = TeacherIdentity.resolve(ogretmen);
    if (!CloudIds.isValidUid(uid)) return _bildir('Google ile giriş yapmadan devir kodu üretilemez.', hata: true);
    if ((ogretmen.schoolId ?? '').isEmpty) {
      return _bildir('Okul kaydınız yok. Profilden okulunuzu seçin.', hata: true);
    }
    setState(() => _calisiyor = true);
    final s = await ref.read(devirDeposuProvider).olustur(
          sinif: widget.classModel,
          classCloudId: CloudIds.classId(teacherUid: uid, localClassId: widget.classModel.id ?? 0),
          uid: uid,
          ad: ogretmen.fullName,
          okulId: ogretmen.schoolId!,
        );
    if (!mounted) return;
    setState(() => _calisiyor = false);
    if (s.hata != null) return _bildir(s.hata!.metin('Devir kodu üretilemedi'), hata: true);
    await _yukle();
  }

  Future<void> _iptal() async {
    final onay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Devir kodu iptal edilsin mi?'),
        content: const Text('Kod artık kullanılamaz. Gerekirse yeni kod üretebilirsiniz.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('İptal et')),
        ],
      ),
    );
    if (onay != true || !mounted) return;
    final tamam = await ref.read(devirDeposuProvider).iptal(widget.classModel.id ?? 0);
    if (!mounted) return;
    if (!tamam) return _bildir('Kod iptal edilemedi. İnternet bağlantınızı kontrol edin.', hata: true);
    _bildir('Devir kodu iptal edildi.');
    await _yukle();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final e = _etkin;
    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : const Color(0xFFF8FAFC),
      appBar: CustomAppBar(title: 'Sınıfı devret', subtitle: widget.classModel.name),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (_yukleniyor)
              const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
            else if (e == null) ...[
              _metin(
                isDark,
                'Devir kodunu yeni sınıf öğretmenine verin. Yeni öğretmen sınıfı e-Okul\'dan kendi '
                'telefonuna yükleyip kodu girince bu sınıfın velileri ona taşınır. Okul numarası '
                'eşleşmeyen öğrencilerin velileri yeni öğretmenden kod ister.\n\n'
                'Kod 7 gün geçerli ve tek kullanımlıktır. Yazışmalarınız size kalır. Bu sınıf '
                'telefonunuzda olduğu gibi kalır.',
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                key: const ValueKey('devir_olustur'),
                onPressed: _calisiyor ? null : _olustur,
                icon: const Icon(Icons.key_rounded),
                label: Text(_calisiyor ? 'Hazırlanıyor…' : 'Devir kodu oluştur'),
              ),
            ] else ...[
              const GrupBasligi('DEVİR KODU'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 22),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    SelectableText(
                      e.kod,
                      key: const ValueKey('devir_kodu'),
                      style: AppFonts.outfit(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 3,
                        color: _yazi(isDark),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Son gün: ${DateFormat('dd.MM.yyyy').format(e.sonGun)} · tek kullanımlık',
                      style: AppFonts.outfit(fontSize: 12, color: _soluk(isDark)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: e.kod));
                        if (mounted) _bildir('Kod kopyalandı.');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Kopyala'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => SharePlus.instance.share(ShareParams(
                        text: '${widget.classModel.name} sınıfının devir kodu: ${e.kod}\n'
                            'SınıfCepte\'de sınıfınızın Veliler sayfası → Sınıf devri → '
                            'Sınıfı devralıyorum. Kod ${DateFormat('dd.MM.yyyy').format(e.sonGun)} '
                            'tarihine kadar geçerli.',
                      )),
                      icon: const Icon(Icons.share_rounded, size: 18),
                      label: const Text('Paylaş'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const ValueKey('devir_iptal'),
                onPressed: _iptal,
                child: const Text('Kodu iptal et'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Yeni öğretmen: kodu girer, önizler, velileri taşır.
class DevirAlEkrani extends ConsumerStatefulWidget {
  const DevirAlEkrani({super.key, required this.classModel});
  final ClassModel classModel;

  @override
  ConsumerState<DevirAlEkrani> createState() => _DevirAlEkraniState();
}

class _DevirAlEkraniState extends ConsumerState<DevirAlEkrani> {
  final _kod = TextEditingController();
  DevirOnizleme? _onizleme;
  DevirEslesmesi? _eslesme;
  DevirSonucu? _sonuc;
  String? _hata;
  bool _calisiyor = false;

  @override
  void dispose() {
    _kod.dispose();
    super.dispose();
  }

  Future<void> _onizle() async {
    setState(() {
      _calisiyor = true;
      _hata = null;
    });
    final s = await ref.read(devirDeposuProvider).onizle(_kod.text);
    final ogrenciler = await StudentRepository().getStudentsByClassId(widget.classModel.id ?? 0);
    if (!mounted) return;
    setState(() {
      _calisiyor = false;
      _hata = s.hata;
      _onizleme = s.veri;
      _eslesme = s.veri == null ? null : devirEslestir(s.veri!.ogrenciler, ogrenciler);
    });
  }

  Future<void> _uygula() async {
    final e = _eslesme;
    if (e == null || e.eslesen.isEmpty) return;
    final ogretmen = ref.read(teacherProfileProvider);
    final uid = TeacherIdentity.resolve(ogretmen);
    if (!CloudIds.isValidUid(uid)) {
      setState(() => _hata = 'Google ile giriş yapmadan devir yapılamaz.');
      return;
    }
    setState(() {
      _calisiyor = true;
      _hata = null;
    });
    final sinif = CloudIds.classId(teacherUid: uid, localClassId: widget.classModel.id ?? 0);
    // Yeni sınıfın bulut odası ve sınıf öğretmeninin kadro satırı.
    await ref.read(cloudCommunicationRepositoryProvider).ensureClassRoom(
          classCloudId: sinif,
          className: widget.classModel.name,
          teacherUid: uid,
          teacherName: ogretmen.fullName,
          schoolId: ogretmen.schoolId ?? '',
          schoolName: ogretmen.schoolName,
        );
    final s = await ref.read(devirDeposuProvider).uygula(
          kod: _kod.text,
          yeniSinif: sinif,
          yeniSinifAdi: widget.classModel.name,
          eslesmeler: [
            for (final x in e.eslesen)
              (eski: x.eski.eskiOgrenci, yeni: CloudIds.studentId(teacherUid: uid, localStudentId: x.yeni.id!)),
          ],
        );
    if (!mounted) return;
    setState(() {
      _calisiyor = false;
      _hata = s.hata;
      _sonuc = s.veri;
    });
    if (s.veri != null) {
      ref.invalidate(classLinkedParentsProvider(widget.classModel));
      ref.invalidate(sahipsizVeliBaglariProvider);
      ref.invalidate(gelenKutusuProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final o = _onizleme;
    final e = _eslesme;
    final r = _sonuc;
    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : const Color(0xFFF8FAFC),
      appBar: CustomAppBar(title: 'Sınıfı devral', subtitle: widget.classModel.name),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (r != null) ...[
              const Icon(Icons.check_circle_rounded, color: AppColors.success, size: 48),
              const SizedBox(height: 12),
              Text(
                '${r.tasinan} veli bağlantısı taşındı (${r.ogrenci} öğrenci).',
                key: const ValueKey('devir_sonuc'),
                textAlign: TextAlign.center,
                style: AppFonts.outfit(fontSize: 16, fontWeight: FontWeight.w800, color: _yazi(isDark)),
              ),
              if (r.kapanan > 0) ...[
                const SizedBox(height: 8),
                Text(
                  '${r.kapanan} velinin bağlantısı kapandı; bu veliler sizden kod isteyecek.',
                  textAlign: TextAlign.center,
                  style: AppFonts.outfit(fontSize: 13, color: _soluk(isDark)),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                'Veliler uygulamayı açınca sizi sınıf öğretmeni olarak görür. Kadroya ders '
                'öğretmenlerini Veliler sayfasından ekleyin.',
                textAlign: TextAlign.center,
                style: AppFonts.outfit(fontSize: 13, height: 1.4, color: _soluk(isDark)),
              ),
            ] else ...[
              _metin(
                isDark,
                'Önceki sınıf öğretmeninin verdiği devir kodunu girin. Önce sınıfı e-Okul\'dan '
                'yüklemiş olmanız gerekir: veliler okul numarasıyla eşleştirilir.',
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('devir_kod_alani'),
                controller: _kod,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Devir kodu', hintText: 'K7M2-9QPX'),
                onChanged: (_) {
                  if (_onizleme != null || _hata != null) {
                    setState(() {
                      _onizleme = null;
                      _eslesme = null;
                      _hata = null;
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              if (o == null)
                FilledButton(
                  key: const ValueKey('devir_onizle'),
                  onPressed: _calisiyor ? null : _onizle,
                  child: Text(_calisiyor ? 'Bakılıyor…' : 'Velileri göster'),
                ),
              if (_hata != null) ...[
                const SizedBox(height: 10),
                Text(_hata!, key: const ValueKey('devir_hata'), style: AppFonts.outfit(fontSize: 13, color: Colors.orange.shade800)),
              ],
              if (o != null && e != null) ...[
                const SizedBox(height: 6),
                Text(
                  '${o.sinifAdi} · önceki öğretmen: ${o.eskiOgretmen}',
                  style: AppFonts.outfit(fontSize: 13, fontWeight: FontWeight.w700, color: _yazi(isDark)),
                ),
                const SizedBox(height: 14),
                GrupBasligi('TAŞINACAK', etiket: '${e.eslesen.length} öğrenci'),
                const SizedBox(height: 7),
                if (e.eslesen.isEmpty)
                  _metin(isDark,
                      'Hiçbir öğrenci eşleşmedi. Sınıfı e-Okul\'dan bu telefona yüklediğinizden ve okul numaralarının doğru olduğundan emin olun.')
                else
                  GrupKutusu(satirlar: [
                    for (final x in e.eslesen)
                      GrupSatiri(
                        ikon: Icons.person_rounded,
                        ad: '${x.yeni.firstName} ${x.yeni.lastName}',
                        alt: 'No ${x.eski.okulNo} · ${x.eski.veliSayisi} veli',
                      ),
                  ]),
                if (e.eslesmeyen.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  GrupBasligi('EŞLEŞMEDİ', etiket: '${e.eslesmeyen.length}'),
                  const SizedBox(height: 7),
                  _metin(isDark, 'Bu öğrencilerin velilerinin bağlantısı kapanır; veliler sizden kod ister.'),
                  const SizedBox(height: 7),
                  GrupKutusu(satirlar: [
                    for (final x in e.eslesmeyen)
                      GrupSatiri(
                        ikon: Icons.person_off_outlined,
                        ad: x.ad.isEmpty ? 'Öğrenci' : x.ad,
                        alt: 'No ${x.okulNo} · ${x.veliSayisi} veli',
                      ),
                  ]),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  key: const ValueKey('devir_uygula'),
                  onPressed: _calisiyor || e.eslesen.isEmpty ? null : _uygula,
                  child: Text(_calisiyor ? 'Taşınıyor…' : 'Velileri taşı'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
