import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../data/models/class_model.dart';
import '../../../../data/repositories/class_repository.dart';
import '../../../../shared/widgets/custom_app_bar.dart';
import '../../../../shared/widgets/gruplu_liste.dart';
import '../../../auth_profile/data/services/teacher_identity.dart';
import '../../../auth_profile/providers/teacher_profile_provider.dart';
import '../../../classes/providers/class_provider.dart';
import '../../data/services/student_lifecycle_coordinator.dart';
import '../../data/services/tayin_servisi.dart';
import '../../providers/cloud_communication_provider.dart';
import '../../providers/gelen_kutusu_provider.dart';

/// Testte sahte servis verilebilsin diye.
final tayinServisiProvider = Provider<TayinServisi>((ref) => TayinServisi(
      koordinator: ref.read(studentLifecycleCoordinatorProvider),
      iletisim: ref.read(cloudCommunicationRepositoryProvider),
    ));

/// Okul değişince açılan tayin penceresi (A4, 22 Aralık 2026).
///
/// Kullanıcı kararları: profilde okul değişince sorulur; eski okulda kalan
/// sınıfları öğretmen seçer (iki okulda görev); eski okul sınıfları
/// telefonda ayrı grupta kalır, veli bölümü kapalı. Bkz. [TayinServisi].
class TayinEkrani extends ConsumerStatefulWidget {
  const TayinEkrani({
    super.key,
    required this.eskiOkulId,
    required this.eskiOkulAdi,
    required this.yeniOkulAdi,
  });

  final String eskiOkulId;
  final String eskiOkulAdi;
  final String yeniOkulAdi;

  static Future<void> ac(BuildContext context, {required String eskiOkulId, required String eskiOkulAdi, required String yeniOkulAdi}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => TayinEkrani(eskiOkulId: eskiOkulId, eskiOkulAdi: eskiOkulAdi, yeniOkulAdi: yeniOkulAdi),
      ));

  @override
  ConsumerState<TayinEkrani> createState() => _TayinEkraniState();
}

class _TayinEkraniState extends ConsumerState<TayinEkrani> {
  List<ClassModel>? _siniflar;
  final _secili = <int>{};
  bool _calisiyor = false;
  TayinSonucu? _sonuc;

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  Future<void> _yukle() async {
    final hepsi = await ClassRepository().getAllClasses();
    final etkin = [for (final c in hepsi) if (c.id != null && !c.eskiOkulda) c];
    if (!mounted) return;
    setState(() {
      _siniflar = etkin;
      _secili.addAll([for (final c in etkin) c.id!]);
    });
  }

  Future<void> _uygula() async {
    setState(() => _calisiyor = true);
    final uid = TeacherIdentity.resolve(ref.read(teacherProfileProvider));
    final s = await ref.read(tayinServisiProvider).uygula(
          eskiOkulSiniflari: _secili.toList(),
          eskiOkulId: widget.eskiOkulId,
          eskiOkulAdi: widget.eskiOkulAdi,
          uid: uid,
        );
    await ref.read(classListProvider.notifier).loadClasses();
    ref.invalidate(gelenKutusuProvider);
    ref.invalidate(sahipsizVeliBaglariProvider);
    if (!mounted) return;
    setState(() {
      _calisiyor = false;
      _sonuc = s;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final soluk = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final yazi = isDark ? Colors.white : const Color(0xFF0F172A);
    final siniflar = _siniflar;
    final sonuc = _sonuc;
    Widget metin(String s) => Text(s, style: AppFonts.outfit(fontSize: 13, height: 1.45, color: soluk));

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : const Color(0xFFF8FAFC),
      appBar: const CustomAppBar(title: 'Okul değişikliği', subtitle: 'Tayin oldunuz mu?'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (sonuc != null) ...[
              Icon(sonuc.tamam ? Icons.check_circle_rounded : Icons.info_rounded,
                  color: sonuc.tamam ? AppColors.success : Colors.orange, size: 48),
              const SizedBox(height: 12),
              Text(
                '${sonuc.sinif} sınıf eski okul grubuna alındı; ${sonuc.veli} veli bağlantısı kapandı; '
                '${sonuc.kadro} kadrodan çıkıldı.',
                key: const ValueKey('tayin_sonuc'),
                textAlign: TextAlign.center,
                style: AppFonts.outfit(fontSize: 15, fontWeight: FontWeight.w800, color: yazi),
              ),
              if (!sonuc.bulutTamam) ...[
                const SizedBox(height: 8),
                metin('Veli bağlantılarının bir kısmı buluta ulaşılamadığı için kapatılamadı. İnternet varken '
                    'eski okul sınıfını silerseniz bağlantıları da kapanır.'),
              ],
              if (!sonuc.kadroTamam) ...[
                const SizedBox(height: 8),
                metin('Eski okulun bazı kadrolarından çıkılamadı. O sınıfın öğretmeni sizi kadrosundan çıkarabilir.'),
              ],
              if (!sonuc.dizinTamam) ...[
                const SizedBox(height: 8),
                metin('Eski okulun öğretmen listesinden çıkılamadı. İnternet bağlantınızı kontrol edin.'),
              ],
              const SizedBox(height: 20),
              FilledButton(
                key: const ValueKey('tayin_tamam'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Tamam'),
              ),
            ] else if (siniflar == null)
              const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
            else ...[
              metin(
                'Okulunuzu ${widget.eskiOkulAdi.isEmpty ? 'eski okulunuzdan' : widget.eskiOkulAdi} → '
                '${widget.yeniOkulAdi} olarak değiştirdiniz. Tayin olduysanız eski okulda kalan '
                'sınıflarınızı işaretleyin; yeni okulda da süren sınıfların işaretini kaldırın.',
              ),
              const SizedBox(height: 16),
              if (siniflar.isNotEmpty) ...[
                const GrupBasligi('ESKİ OKULDA KALAN SINIFLAR'),
                const SizedBox(height: 6),
                for (final c in siniflar)
                  CheckboxListTile(
                    key: ValueKey('tayin_${c.id}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _secili.contains(c.id),
                    onChanged: (v) => setState(() => v == true ? _secili.add(c.id!) : _secili.remove(c.id)),
                    title: Text(c.name, style: AppFonts.outfit(fontSize: 14, fontWeight: FontWeight.w600, color: yazi)),
                    subtitle: Text(
                      _secili.contains(c.id) ? 'Eski okulda kalır' : 'Yeni okulda da sürer',
                      style: AppFonts.outfit(fontSize: 11.5, color: soluk),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
              const GrupBasligi('NE OLUR'),
              const SizedBox(height: 6),
              metin(
                '• İşaretli sınıfların velilerinin bağlantısı ve kodları kapanır; velilere "sınıf '
                'öğretmeni başka okula atandı, yeni sınıf öğretmeninden kod isteyin" bilgisi gider.\n'
                '• Bu sınıflar telefonunuzda "Eski okul" grubunda kalır; öğrenciler ve notlar açılır, '
                'veli bölümü kapanır.\n'
                '• Eski okulun öğretmenlerinin kadrolarından çıkarsınız; o sınıfların velileri size '
                'yazamaz.\n'
                '• Eski okulun öğretmen listesinden çıkarsınız.',
              ),
              const SizedBox(height: 20),
              FilledButton(
                key: const ValueKey('tayin_uygula'),
                onPressed: _calisiyor ? null : _uygula,
                child: Text(_calisiyor ? 'Uygulanıyor…' : 'Tayin oldum, uygula'),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const ValueKey('tayin_hayir'),
                onPressed: _calisiyor ? null : () => Navigator.of(context).pop(),
                child: const Text('Hayır, yalnız okul bilgisini düzelttim'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
