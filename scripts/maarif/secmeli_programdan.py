"""
SınıfCepte - Seçmeli derslerin haftalık planı, ÖĞRETİM PROGRAMI PDF'inden.

    python -I scripts/maarif/secmeli_programdan.py --pdf-dir <program_pdf> --output <secmeli.json>

MEB seçmeli dersler için yıllık plan yayımlamıyor. Elimizdeki resmî kaynak
öğretim programıdır; her ünitenin/temanın adı, DERS SAATİ, öğrenme
çıktıları ve süreç bileşenleri, içerik çerçevesi, öğrenme kanıtları,
programlar arası bileşenleri, kazanım başına öğrenme-öğretme uygulaması ve
farklılaştırması oradadır.

7 Kasım 2026'ya kadar bu planlar `build_elective_plans.py` ile
üretiliyordu ve kusurları ölçüldü:
  - Kazanım metni yerine programın UYGULAMA paragrafı yazılıyordu; süreç
    bileşenleri hiç yoktu.
  - Spor ortaokulu dersleri (RİHO, ÇAPU, BEST: "5, 6, 7 ve 8. sınıflar")
    sınıf ayrımı yapılmadan karıştırılıyordu: 5. sınıf planında 8. sınıf
    kazanımı vardı; ÇAPU ve BEST 9-12. sınıflara (liseye) yazılmıştı.
  - Düzeyli derslerin (GKN, MD, YYB, MU, BU) I. ve II. düzeyi tek planda
    karışıyordu. Düzey sınıfa bağlı değildir ("Seviye I, dersi ilk kez alan
    öğrenciler için hazırlanmış temel düzeydir"); her sınıfa düzey başına
    ayrı plan verilir, öğretmen seçer.
  - Kazanımlar yıla eşit dağıtılıyordu; ünitenin ders saatine bakılmıyordu.
  - Sınıflar yanlıştı (MD 5-6, YYB 6-8, MBU 5-8) ve 1 saatlik seçenek
    yoktu. Sınıf ve haftalık saat artık haftalık ders çizelgesinden
    (CIZELGE); çizelge "(1)(2)" diyorsa (MD, YYB 5-7. sınıf) 1 saatlik plan
    programın 1 saatlik çıktı ve süre tablosundan kurulur.

Burada ünitenin haftası programdaki DERS SAATİnden hesaplanır (ünite
saati / haftalık ders saati). Ünite içinde kazanımların hangi haftaya
düştüğü yine bir TAHMİNDİR; kayıtlar `isEstimatedSchedule` taşır ve
uygulama bunu öğretmene söyler. Ünite adı, kazanım ve adım metinleri
programdandır.

Kazanım kodu, metni ve adımları denetimin bağımsız okuyucusuyla
(`scripts/denetim/program_pdf.py`) karşılaştırılır; tutmayan ders pakete
GİRMEZ (yanlış plan basmaktansa plan yok denir). Programın öteki
bölümleri (içerik çerçevesi, öğrenme kanıtları, programlar arası
bileşenler, uygulama, farklılaştırma) bağımsız denetimi kurulana dek
YAZILMAZ; alan boş kalır.
"""

from __future__ import annotations

import argparse
import functools
import json
import os
import re
import sys
import unicodedata

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from academic_calendar import build_calendar  # noqa: E402

# Kod öneki -> (ders adı, sınıflar, okul türü etiketi, dosya adı ipucu, tür).
# Sınıf, okul türü ve tür programın kendisinden okunup buraya yazıldı:
#   "sinif": kodun ilk sayısı SINIFTIR ("RİHO.5.1.1"); her sınıfın ayrı
#            ünitesi (spor ortaokulları, "5, 6, 7 VE 8. SINIFLAR").
#   "duzey": kodun ilk sayısı DÜZEYDİR ("GKN.1.1.1" = I. düzey).
#   "tek":   tek sınıf ("TG.4").
# TT (Teknoloji ve Tasarım) MEB'in yıllık planı olduğu için burada YOK.
SECMELILER: dict[str, tuple[str, tuple[int, ...], str, str, str]] = {
    "GKN": ("Görgü Kuralları ve Nezaket", (5, 6, 7, 8), "", "gorgu-kurallari", "duzey"),
    "MD": ("Masal ve Destanlarımız", (5, 6, 7, 8), "", "masal-ve-destan", "duzey"),
    "YYB": ("Yazarlık ve Yazma Becerileri", (5, 6, 7, 8), "", "yazarlik-ve-yazma", "duzey"),
    # Tek ders, iki modül: kod "MBU.MU.1.1.1" (Matematik Uygulamaları) ve
    # "MBU.BU.1.1.1" (Bilim Uygulamaları).
    "MBU.MU": ("Matematik ve Bilim Uygulamaları", (6, 7), "Matematik Uygulamaları",
               "matematik-ve-bilim", "duzey"),
    "MBU.BU": ("Matematik ve Bilim Uygulamaları", (6, 7), "Bilim Uygulamaları",
               "matematik-ve-bilim", "duzey"),
    "TG": ("Trafik Güvenliği", (4,), "", "trafik-guvenligi", "tek"),
    "RİHO": ("Ritim Eğitimi ve Halk Oyunları", (5, 6, 7, 8), "Spor Ortaokulu", "ritim-egitimi", "sinif"),
    "ÇAPU": ("Çocuklarda Atletik Performans Uygulamaları", (5, 6, 7, 8), "Spor Ortaokulu",
             "cocuklarda-atletik", "sinif"),
    "BEST": ("Beden Eğitimi ve Sporun Temelleri", (5, 6, 7, 8), "Spor Ortaokulu", "sporun-temelleri",
             "sinif"),
}
_ROMEN = ["I", "II", "III", "IV"]

# Düzeyli derslerin sınıfları ve haftalık saati programda değil, HAFTALIK DERS
# ÇİZELGESİNDE: TTKB 23/09/2026 tarihli 115 sayılı karar (2026-2027'den
# itibaren). "(1)(2)" = öğrenci 1 ya da 2 saat seçer. 7 Kasım 2026'ya kadar
# burada MD 5-6, YYB 6-8, MBU 5-8 yazıyordu; çizelgeye göre MD 5-8, YYB 5-8,
# MBU yalnız 6-7. GKN programı 1 saatlik tablo verse de çizelge GKN'yi
# yalnız 2 saat açar.
CIZELGE: dict[str, dict[int, tuple[int, ...]]] = {
    "GKN": {5: (2,), 6: (2,), 7: (2,), 8: (2,)},
    "MD": {5: (1, 2), 6: (1, 2), 7: (1, 2), 8: (2,)},
    "YYB": {5: (1, 2), 6: (1, 2), 7: (1, 2), 8: (2,)},
    "MBU.MU": {6: (2,), 7: (2,)},
    "MBU.BU": {6: (2,), 7: (2,)},
}

# Başlık türü programa göre: "1. ÜNİTE:", "1. TEMA:", "2. ÖĞRENME ALANI:" (YYB, TG).
_UNITE = re.compile(r"(?m)^\s*(\d{1,2})\.\s*(ÜNİTE|TEMA|ÖĞRENME ALANI)\s*:\s*(.+?)\s*$")
# Önek bazen yazılmaz: BEST 6 "6.1.1. İnsan vücudunun…" (aynı PDF'in uygulama
# bölümü "BEST.6.1.1" der); önek dersin önekiyle tamamlanır.
# MEB aynı PDF'te dört yazım kullanıyor: "BEST.5.1.1. Metin", "BEST. 8.3.1.",
# "BEST.8.1.3.Antrenman" (boşluksuz), "BEST.7.2.1 Spor" (son noktasız).
_KOD = re.compile(r"^\s*(?:([A-ZÇĞİÖŞÜ]{1,5}(?:\.[A-ZÇĞİÖŞÜ]{1,3})?)\.\s?)?(\d{1,2}\.\d{1,2}\.\d{1,2})(?:\.\s*|\s+)(\S.*)$")


def _no(kod: str, i: int) -> int:
    """Kodun i. sayısı: 0 = sınıf/düzey, 1 = ünite (önek "MBU.MU" olsa da)."""
    return int(re.findall(r"\d+", kod)[i])
# "a)" ya da "a." (GKN, MD programları noktalı yazar).
_ADIM = re.compile(r"^\s*([a-zçğıöşü])[).]\s+(.*)$")


def _harf_anahtari(satir: str) -> str:
    return re.sub(r"\W", "", satir).upper().replace("İ", "I")


def _sayfa_basini_at(sayfalar: list[list[str]]) -> list[list[str]]:
    """Her sayfa "sayfa no" + "program adı" satırıyla başlar; birleştirilince
    önceki sayfanın son adımına yapışıyordu (MD.1.2.7 b: "… oluşturur. 22
    ORTAOKUL MASAL VE DESTANLARIMIZ DERSİ ÖĞRETİM PROGRAMI"). Başlık, sayfa
    başlarında en sık geçen satırdır; yazımı sayfadan sayfaya değişebilir
    ("PROGRAMı"), harf anahtarıyla karşılaştırılır."""
    import collections

    sayac = collections.Counter(
        _harf_anahtari(s) for L in sayfalar for s in L[:3] if s.strip() and not s.strip().isdigit())
    if not sayac:
        return sayfalar
    baslik, kac = sayac.most_common(1)[0]
    if kac < len(sayfalar) // 2:
        return sayfalar
    out = []
    for L in sayfalar:
        for k in range(min(3, len(L))):
            if _harf_anahtari(L[k]) == baslik:
                # Başlıktan önce yalnız sayfa numarası (ya da boş satır) olabilir.
                if all(not s.strip() or s.strip().isdigit() for s in L[:k]):
                    L = L[k + 1:]
                break
        out.append(L)
    return out


@functools.lru_cache(maxsize=4)
def _metin(pdf: str) -> str:
    import pymupdf

    doc = pymupdf.open(pdf)
    t = "\n".join("\n".join(L) for L in _sayfa_basini_at([p.get_text().split("\n") for p in doc]))
    t = unicodedata.normalize("NFC", t).replace("\t", " ")
    t = re.sub(r"[ -​ ]", " ", t)
    t = re.sub(r"­\s*\n\s*", "", t).replace("­", "")      # yumuşak tire
    t = re.sub(r"(?<=[a-zçğıöşü])-\n(?=[a-zçğıöşü])", "", t)          # satır sonu tirelemesi
    return t


def _tek(s: str) -> str:
    return re.sub(r"\s+", " ", s or "").strip()


def _ciktilar(govde: str, onek: str) -> list[dict]:
    out: list[dict] = []
    son_alan = None
    for satir in govde.split("\n"):
        if not satir.strip():
            continue
        m = _KOD.match(satir)
        if m and m.group(1) in (None, onek):
            out.append({"code": f"{onek}.{m.group(2)}", "text": m.group(3).strip(), "steps": []})
            son_alan = "text"
            continue
        a = _ADIM.match(satir)
        if a and out:
            out[-1]["steps"].append(f"{a.group(1)}) {a.group(2).strip()}")
            son_alan = "step"
            continue
        if out and son_alan == "text":
            out[-1]["text"] = f"{out[-1]['text']} {satir.strip()}"
        elif out and son_alan == "step":
            out[-1]["steps"][-1] = f"{out[-1]['steps'][-1]} {satir.strip()}"
    for p in out:
        p["text"] = _tek(p["text"])
        p["steps"] = [_tek(x) for x in p["steps"]]
    return out


def uniteler(pdf: str, onek: str) -> list[dict]:
    """Programın ünite/tema bloklarını okur.

    Bloklar BAŞLIKTAN değil "ÖĞRENME ÇIKTILARI VE SÜREÇ BİLEŞENLERİ"
    bölümünden kesilir. Programların düzeni farklı: kimi başlığı tema
    tablosundan önce yazar (RİHO), kimi tablodan SONRA, sayfa sonunda
    (Görgü Kuralları II. düzey: ders saati önceki başlığın bloğuna düşüyor,
    tema okunmuyordu). Ders saati, programlar arası bileşenler ve başlık,
    bir önceki çıktı bölümüyle bu bölüm arasındaki aralıkta aranır; başlık,
    kodun ünite numarasını taşıyandır.
    """
    t = _metin(pdf)
    # İlk kod etiketle aynı satırda olabilir ("…BİLEŞENLERİ MD.1.2.1. …").
    bolumler = list(re.finditer(r"ÖĞRENME\s+ÇIKTILARI\s+VE\s+SÜREÇ\s+BİLEŞENLERİ[ \t]*\n?(.*?)\n\s*İÇERİK\s+ÇERÇEVESİ",
                                t, re.S))
    out = []
    for k, m in enumerate(bolumler):
        once = t[bolumler[k - 1].end() if k else 0: m.start()]
        sonra = t[m.end(): bolumler[k + 1].start() if k + 1 < len(bolumler) else len(t)]
        # Programın "yapıyı tanıtan" örnek sayfası gerçek ünite değildir.
        if any(x in once + sonra for x in ("Ünite adını ifade eder", "Tema adını ifade eder")):
            continue
        ciktilar = _ciktilar(m.group(1), onek)
        if not ciktilar:
            continue
        no = _no(ciktilar[0]["code"], 1)
        # Bir bölümdeki bütün kazanımlar aynı üniteye ait olmalı.
        if any(_no(p["code"], 1) != no for p in ciktilar):
            continue
        basliklar = [b for b in _UNITE.finditer(once) if int(b.group(1)) == no]
        saatler = list(re.finditer(r"DERS\s+SAATİ\s*\n?\s*(\d{1,3})", once))
        if not basliklar or not saatler:
            continue
        b = max(basliklar, key=lambda x: len(_tek(x.group(3))))
        # Yalnız kapının (secmeli_kapisi) doğruladığı alanlar okunur. İçerik
        # çerçevesi, öğrenme kanıtları, SDB/OB/değer, uygulama ve
        # farklılaştırma da okunuyordu; denetimsizdi ve bozuk çıktı (7 Kasım:
        # farklılaştırmaya sayfa sonu "ÖĞRETMEN YANSITMALARI … karekodu …" ve
        # sonraki ünitenin tablosu yapışıyor, MBU'da iki sütun karışıyordu).
        # Bağımsız denetimiyle birlikte geri gelecek.
        out.append({
            "no": no,
            "baslik": f"{no}. {b.group(2)}: {_tek(b.group(3))}",
            "saat": int(saatler[-1].group(1)),
            "ciktilar": ciktilar,
        })
    return out


def _sure_tablolari(t: str) -> list[dict]:
    """Programın "… SÜRE TABLOSU" tabloları, satır satır.

    Tablo metinde "(%)" başlığından "TOPLAM <çıktı> <saat>" satırına kadar
    sürer; her satır "<ad> <çıktı sayısı> <ders saati> <yüzde>" dörtlüsüdür.
    Okul Temelli Planlama satırının çıktı sayısı "-"dir. Toplam saatin yanında
    dipnot yıldızı olabilir ("36 **")."""
    out = []
    for m in re.finditer(r"\n[ \t]*(?:TOPLAM|Toplam)[ \t]*\n[ \t]*(\d+)[ \t]*\n[ \t]*(\d+)[ \t]*\**[ \t]*\n", t):
        bas = t.rfind("(%)", 0, m.start())
        if bas < 0:
            continue
        L = [x.strip() for x in t[bas + 3: m.start()].split("\n") if x.strip()]
        satirlar: list[tuple[str, int, int]] = []
        ad: list[str] = []
        otp = None
        i = 0
        while i < len(L):
            if (i + 2 < len(L) and re.fullmatch(r"\d+|-", L[i]) and re.fullmatch(r"\d+\s*\**", L[i + 1])
                    and re.fullmatch(r"\d+", L[i + 2])):
                adi = _tek(" ".join(ad))
                saat = int(re.match(r"\d+", L[i + 1]).group())
                if "Temelli" in adi:
                    otp = saat
                else:
                    satirlar.append((adi, int(L[i]) if L[i] != "-" else 0, saat))
                ad, i = [], i + 3
            else:
                ad.append(L[i])
                i += 1
        out.append({"satirlar": satirlar, "otp": otp or 0, "cikti": int(m.group(1)), "toplam": int(m.group(2))})
    return out


def _tablo_duzeyi(tablo: dict) -> int | None:
    """Satır adları düzeyi taşıyorsa ("Masallar I", "Masallar II") düzey."""
    s = set()
    for ad, _, _ in tablo["satirlar"]:
        m = re.search(r"\s(I{1,3})$", ad)
        s.add(len(m.group(1)) if m else None)
    return s.pop() if len(s) == 1 else None


def _bir_saat_kodlari(t: str, onek: str) -> set[str]:
    """Programın "1 saat alınması durumunda işlenecek öğrenme çıktıları" tablosu.

    Başlık programdan programa değişir: "5, 6 ve 7. Sınıf Masal ve
    Destanlarımız Dersi (1 Saat)" (MD), "… BİR (1) SAAT ALINMASI DURUMUNDA
    İŞLENECEK ÖĞRENME ÇIKTILARI TABLOSU" (YYB). İçindekiler sayfasındaki aynı
    başlığın altında kod yoktur; kod taşıyan ilk geçiş alınır. Liste sınıf
    sınıf yazılmışsa (MD: 5., 6., 7. Sınıf) listeler aynı olmalı; değilse
    tablo okunamamış sayılır."""
    kod_des = rf"(?m)^[ \t]*{re.escape(onek)}\.(\d{{1,2}}\.\d{{1,2}}\.\d{{1,2}})\.?[ \t]*$"
    for m in re.finditer(r"\(1 Saat\)|BİR\s*\(1\)\s*SAAT\s+ALINMASI", t):
        son = re.search(r"\n[ \t]*1\.\d{1,2}\.[ \t]+[A-ZÇĞİÖŞÜ]", t[m.end():])
        bolge = t[m.end(): m.end() + son.start() if son else len(t)]
        kodlar = re.findall(kod_des, bolge)
        if not kodlar:
            continue
        siniflar = re.split(r"(?m)^[ \t]*\d\.\s*Sınıf[ \t]*$", bolge)[1:]
        if len({frozenset(re.findall(kod_des, p)) for p in siniflar}) > 1:
            return set()
        return {f"{onek}.{k}" for k in kodlar}
    return set()


def _bir_saat(pdf: str, onek: str, tum: list[dict]) -> tuple[dict[int, dict], list[str]]:
    """1 saatlik seçenek: düzey -> {"kodlar": {...}, "saat": {ünite no: saat}}.

    Kazanımlar programın 1 saatlik çıktı tablosundan, ünite saatleri 1 saatlik
    süre tablosundan (toplam 36) okunur. Tablo kendi içinde tutmazsa (ünite
    sayısı, ünite başına çıktı sayısı, 36 saat) o düzeyin 1 saatlik planı
    ÜRETİLMEZ; tahminle doldurulmaz."""
    t = _metin(pdf)
    kodlar = _bir_saat_kodlari(t, onek)
    if not kodlar:
        return {}, [f"{onek}: 1 saatlik öğrenme çıktıları tablosu okunamadı; 1 saatlik plan yok"]
    tablolar = [x for x in _sure_tablolari(t) if x["toplam"] == 36]
    out: dict[int, dict] = {}
    uyari: list[str] = []
    for d in sorted({_no(u["ciktilar"][0]["code"], 0) for u in tum}):
        un = [u for u in tum if _no(u["ciktilar"][0]["code"], 0) == d]
        aday = [x for x in tablolar if _tablo_duzeyi(x) == d] or [x for x in tablolar if _tablo_duzeyi(x) is None]
        # Düzey adı taşımayan tablolar (YYB) ancak hepsi aynıysa kullanılır.
        imzalar = {(tuple((c, s) for _, c, s in x["satirlar"]), x["otp"]) for x in aday}
        if len(imzalar) != 1:
            uyari.append(f"{onek} {_ROMEN[d - 1]}. düzey: 1 saatlik süre tablosu belirsiz ({len(aday)} aday)")
            continue
        tablo = aday[0]
        k_d = {k for k in kodlar if _no(k, 0) == d}
        saat = {}
        sorun = None
        if len(tablo["satirlar"]) != len(un):
            sorun = f"tabloda {len(tablo['satirlar'])} tema, programda {len(un)}"
        else:
            for (ad, c, s), u in zip(tablo["satirlar"], un):
                n = sum(1 for p in u["ciktilar"] if p["code"] in k_d)
                if n != c:
                    sorun = f"{ad}: tabloda {c} çıktı, listede {n}"
                saat[u["no"]] = s
            if sum(saat.values()) + tablo["otp"] != 36:
                sorun = f"saatler 36 etmiyor ({sum(saat.values())} + {tablo['otp']})"
        if not k_d <= {p["code"] for u in un for p in u["ciktilar"]}:
            sorun = "listede programda olmayan kod var"
        if sorun:
            uyari.append(f"{onek} {_ROMEN[d - 1]}. düzey 1 saat: {sorun}; 1 saatlik plan yok")
            continue
        out[d] = {"kodlar": k_d, "saat": saat}
    return out, uyari


def kayitlar(pdf: str, onek: str, yil: str = "2026-2027") -> tuple[list[dict], list[str]]:
    ad, siniflar, okul, _, tur = SECMELILER[onek]
    uyarilar: list[str] = []
    takvim = build_calendar(yil)
    ders_haftalari = [w for w, info in sorted(takvim.items()) if not info["is_holiday"]]
    # Aynı (sınıf/düzey, ünite) iki kez okunursa (tanıtım sayfası + asıl
    # tablo) kazanımı çok olan tutulur.
    secilen: dict[tuple[str, ...], dict] = {}
    for u in uniteler(pdf, onek):
        a = (_no(u["ciktilar"][0]["code"], 0), _no(u["ciktilar"][0]["code"], 1))
        if a not in secilen or len(u["ciktilar"]) > len(secilen[a]["ciktilar"]):
            secilen[a] = u
    tum = sorted(secilen.values(), key=lambda u: (_no(u["ciktilar"][0]["code"], 0), _no(u["ciktilar"][0]["code"], 1)))
    if not tum:
        return [], [f"{os.path.basename(pdf)}: {onek} ünitesi okunamadı"]

    def ilk(u: dict) -> int:
        return _no(u["ciktilar"][0]["code"], 0)

    # Plan grupları: (sınıf, yayınevi etiketi, üniteler, haftalık saat).
    # Haftalık saat çizelgeden; çizelgede olmayan ders (spor ortaokulu, TG)
    # için programın ünite saatlerinden (yıl 36 hafta).
    gruplar: list[tuple[int, str, list[dict], int | None]] = []
    if tur == "sinif":
        gruplar = [(s, okul, [u for u in tum if ilk(u) == s], None) for s in siniflar]
    elif tur == "duzey":
        cizelge = CIZELGE[onek]
        assert tuple(sorted(cizelge)) == siniflar, f"{onek}: SECMELILER sınıfları çizelgeyle aynı değil"
        secenekli = any(len(h) > 1 for h in cizelge.values())
        bir_saat, u1 = _bir_saat(pdf, onek, tum) if secenekli else ({}, [])
        uyarilar += u1
        for s in siniflar:
            for d in sorted({ilk(u) for u in tum}):
                for h in cizelge[s]:
                    etiket = " · ".join(x for x in (okul, f"{_ROMEN[d - 1]}. Düzey",
                                                    f"{h} Ders Saati" if secenekli else "") if x)
                    un = [u for u in tum if ilk(u) == d]
                    if h == 1:
                        if d not in bir_saat:
                            continue
                        b = bir_saat[d]
                        un = [dict(u, saat=b["saat"][u["no"]],
                                   ciktilar=[p for p in u["ciktilar"] if p["code"] in b["kodlar"]]) for u in un]
                    gruplar.append((s, etiket, un, h))
    else:
        gruplar = [(siniflar[0], okul, tum, None)]

    out: list[dict] = []
    for sinif, etiket, un, haftalik in gruplar:
        if not un:
            uyarilar.append(f"{ad} {sinif} {etiket}: ünite yok")
            continue
        toplam = sum(u["saat"] for u in un)
        if haftalik is None:
            haftalik = max(1, round(toplam / 36))
        elif toplam > 36 * haftalik:
            uyarilar.append(f"{ad} {sinif} {etiket}: ünite saatleri ({toplam}) haftada {haftalik} saate sığmıyor")
        hafta_sira = 0
        # Ünitenin haftası birikimli saatten: 42 + 21 + 5 saat haftada 2 ile
        # 21 + 11 + 2 = 34 hafta. Ünite ünite yuvarlamak (round: 10,5 -> 10)
        # yılı bir hafta kısa bırakıyordu.
        birikim = 0
        for u in un:
            birikim += u["saat"]
            n = max(1, int(birikim / haftalik + 0.5) - hafta_sira)
            c = u["ciktilar"]
            for i in range(n):
                if hafta_sira >= len(ders_haftalari):
                    uyarilar.append(f"{ad} {sinif} {etiket}: üniteler öğretim yılına sığmadı ({u['baslik']})")
                    break
                dilim = c[i * len(c) // n: max(i * len(c) // n + 1, (i + 1) * len(c) // n)]
                parcalar = [dict(p, steps=list(p["steps"])) for p in dilim]
                out.append({
                    "gradeLevel": sinif,
                    "subjectName": ad,
                    "publisher": etiket,
                    "weekNumber": ders_haftalari[hafta_sira],
                    "unitTitle": u["baslik"],
                    # Ayrı konu yok; uygulama ünite adına eşit konuyu boş basar.
                    "topicTitle": u["baslik"],
                    "outcomeParts": parcalar,
                    "outcomeCode": parcalar[0]["code"],
                    "outcomeDescription": " ".join(
                        " ".join([f"{p['code']}.", p["text"]] + p["steps"]) for p in parcalar),
                    "lessonHours": str(haftalik),
                    "isEstimatedSchedule": True,
                    "sourcePortal": "tymm",
                    "sourceProgram": "maarif",
                    "sourceFile": os.path.basename(pdf),
                    "sourceSheet": "öğretim programı",
                })
                hafta_sira += 1
    return out, uyarilar


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--pdf-dir", required=True)
    ap.add_argument("--output", required=True)
    ap.add_argument("--year", default="2026-2027")
    a = ap.parse_args()
    dosyalar = sorted(os.listdir(a.pdf_dir))
    hepsi: list[dict] = []
    for onek, (ad, siniflar, _, ipucu, _tur) in SECMELILER.items():
        pdf = next((os.path.join(a.pdf_dir, f) for f in dosyalar if ipucu in f and f.endswith(".pdf")), None)
        if not pdf:
            print(f"YOK  {onek}: program PDF'i bulunamadı ({ipucu})")
            continue
        k, u = kayitlar(pdf, onek, a.year)
        hepsi += k
        for x in u:
            print("  !", x)
        for anahtar in sorted({(r["gradeLevel"], r["publisher"]) for r in k}):
            ks = [r for r in k if (r["gradeLevel"], r["publisher"]) == anahtar]
            kodlar = {p["code"] for r in ks for p in r["outcomeParts"]}
            print(f"{onek:<5} {anahtar[0]:>2} {anahtar[1]:<14}: {len(ks):>2} hafta, {len(kodlar):>2} kazanım, "
                  f"haftalık {ks[0]['lessonHours']} saat")
        print(f"{onek:<5} TOPLAM: {len({p['code'] for r in k for p in r['outcomeParts']})} kazanım")
    json.dump(hepsi, open(a.output, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print(f"Yazıldı: {a.output} ({len(hepsi)} kayıt)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
