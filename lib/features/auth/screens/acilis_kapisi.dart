import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth_profile/presentation/views/school_bind_gate.dart';
import '../../auth_profile/providers/user_role_provider.dart';
import '../../parent_portal/presentation/screens/parent_shell_screen.dart';
import 'welcome_screen.dart';

/// Uygulamanın ilk ekranı: kayıtlı role göre doğrudan yönlendirir.
///
/// ## Neden (23 Kasım 2026)
/// Öğretmen: "Bir kez giriş yaptıysa çıkış yapmadığı sürece giriş ekranını
/// görmemeli; veli için de aynı; internet olsa da olmasa da."
///
/// Eskiden ilk ekran karşılama (giriş) ekranıydı ve rolü ilk kareden
/// SONRA okuyup yönlendiriyordu: her açılışta giriş ekranı bir an
/// görünüyordu. Velide daha kötüsü: çocuklar yanlış kimlikle (cihazın
/// yerel kimliği, Google kimliği değil) aranıyor, boş geldiği için veli
/// her açılışta giriş ekranında kalıyordu.
///
/// Karar yalnız telefonda saklanan role bakar; internet ya da bulut
/// oturumu beklenmez. Öğretmen her şeyi cihazda tutar; veli ekranı da
/// son bilinen çocuk listesini cihazdan gösterir, bulut gerektiren
/// yerler kendi uyarısını verir. Giriş ekranı yalnız hiç giriş
/// yapılmamışsa ya da "Çıkış yap" denmişse açılır.
class AcilisKapisi extends ConsumerStatefulWidget {
  const AcilisKapisi({
    super.key,
    this.ogretmenEkrani,
    this.veliEkrani,
    this.girisEkrani,
  });

  /// Testte yerine konabilsin diye; uygulamada varsayılanlar kullanılır.
  final WidgetBuilder? ogretmenEkrani;
  final WidgetBuilder? veliEkrani;
  final WidgetBuilder? girisEkrani;

  /// Kayıtlı role göre açılacak ekran.
  ///
  /// Karşılama ekranı da (çıkıştan sonra değil, rol hâlâ kayıtlıyken
  /// açılırsa) aynı kararı kullanır; iki yerde ayrı kural olmasın.
  static Widget hedef(
    UserRoleState rol, {
    WidgetBuilder? ogretmen,
    WidgetBuilder? veli,
    WidgetBuilder? giris,
    required BuildContext context,
  }) {
    if (rol.isTeacher) {
      return ogretmen?.call(context) ?? const SchoolBindGate();
    }
    if (rol.isParent) {
      return veli?.call(context) ?? const ParentShellScreen();
    }
    return giris?.call(context) ?? const WelcomeScreen();
  }

  @override
  ConsumerState<AcilisKapisi> createState() => _AcilisKapisiState();
}

class _AcilisKapisiState extends ConsumerState<AcilisKapisi> {
  UserRoleState? _rol;

  @override
  void initState() {
    super.initState();
    _karar();
  }

  Future<void> _karar() async {
    await ref.read(userRoleProvider.notifier).loadRole();
    if (!mounted) return;
    setState(() => _rol = ref.read(userRoleProvider));
  }

  @override
  Widget build(BuildContext context) {
    final rol = _rol;
    // Rol telefondan okunurken (milisaniyeler) boş bir zemin: giriş
    // ekranı bir an bile görünmesin.
    if (rol == null) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return AcilisKapisi.hedef(
      rol,
      ogretmen: widget.ogretmenEkrani,
      veli: widget.veliEkrani,
      giris: widget.girisEkrani,
      context: context,
    );
  }
}
