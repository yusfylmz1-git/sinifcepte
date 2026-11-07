"""Seçmeli plan kapısı: üreticinin programdan okuduğu kazanımlar, denetimin
BAĞIMSIZ program okuyucusuyla (program_pdf.oku) birebir tutmalı.

    python -I scripts/denetim/secmeli_kapisi.py --secmeli <secmeli.json> --pdf-dir <program_pdf> \
        --onayli <secmeli_onayli.json>

MEB seçmeliler için yıllık plan yayımlamıyor; tek kaynak öğretim programı.
Üretici (scripts/maarif/secmeli_programdan.py) ile bu kapı aynı PDF'i iki ayrı
kodla okur. Bir dersin kazanım KODU, METNİ ve SÜREÇ BİLEŞENLERİ iki okumada
aynı değilse o ders onaylı dosyaya GİRMEZ: yanlış plan basmaktansa plan yok.

Ayrıca her plan tek düzeyin bütün kazanımlarını (1 saatlik planda
programın 1 saatlik listesini) taşımalı ve dersin sınıf/haftalık saat
seçenekleri TTKB haftalık ders çizelgesiyle (--cizelge, konumla okunur)
aynı olmalı. Üretici sınıfları elle yazar; bu denetim onu PDF'ten okur.
"""

from __future__ import annotations

import argparse
import collections
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from program_pdf import KOD, gevsek, oku, pdf_metni  # noqa: E402

# Programın bu kapının okumadığı bölümleri; seçmeli kaydında boş olmalı.
DENETIMSIZ = ("assessment", "maarifSkills", "maarifValues", "differentiation", "officialActivity")


def bir_saat_kodlari(yol: str) -> set[str]:
    """Programın 1 saatlik seçenekte işlenecek öğrenme çıktıları; yoksa boş.

    Üreticiden bağımsız okuma: tablo başlığına değil, tabloyu tanıtan
    cümleye ("… 1 saatlik … dersi aşağıda belirtilen …", "Bir (1) saatlik …
    aşağıda belirtilen …") bakılır; bir sonraki numaralı bölüme kadar
    satırda tek başına duran kodlar toplanır."""
    metin = pdf_metni(yol)
    m = re.search(r"(?:\b1\b|\(1\))\s*saatlik\b(.{0,200}?)aşağıda\s+belirtilen", metin, re.S)
    if not m:
        return set()
    son = re.search(r"\n[ \t]*1\.\d{1,2}\.[ \t]", metin[m.end():])
    bolge = metin[m.end(): m.end() + (son.start() if son else len(metin))]
    return set(re.findall(rf"(?m)^[ \t]*({KOD})\.?[ \t]*$", bolge))


def cizelge_oku(yol: str) -> dict[str, set[tuple[int, int]]]:
    """Haftalık ders çizelgesi: ders adı (gevşek) -> {(sınıf, haftalık saat)}.

    Tablo metin olarak okunamıyor (sütunlar dağılıyor); hücreler konumla
    okunur: başlık satırındaki 1-8 sınıf numaralarının yatay ortası sütundur,
    ders satırındaki her değer en yakın sütuna yazılır. "(1)(2)" iki seçenektir."""
    import pymupdf

    out: dict[str, set[tuple[int, int]]] = {}
    for sayfa in pymupdf.open(yol):
        W = sayfa.get_text("words")
        satirlar: dict[int, list] = collections.defaultdict(list)
        for w in W:
            satirlar[round((w[1] + w[3]) / 2)].append(w)
        basliklar = [sorted(ws, key=lambda w: w[0]) for ws in satirlar.values()
                     if [w[4] for w in sorted(ws, key=lambda w: w[0])] == list("12345678")]
        if not basliklar:
            continue
        sutun = {int(w[4]): (w[0] + w[2]) / 2 for w in basliklar[0]}
        sinir = min(sutun.values()) - 12
        ys = sorted(satirlar)
        for y in ys:
            adlar = [w for w in sorted(satirlar[y], key=lambda w: w[0]) if w[2] < sinir]
            if not adlar:
                continue
            ad = " ".join(w[4] for w in adlar)
            ad = re.sub(r"\s*\(\d\)\s*$", "", ad)
            # Değer hücresi aynı satırda ya da birkaç birim aşağıda/yukarıda olabilir.
            degerler = [w for y2 in ys if abs(y2 - y) <= 5 for w in satirlar[y2] if w[0] >= sinir]
            hucre: set[tuple[int, int]] = set()
            for w in degerler:
                orta = (w[0] + w[2]) / 2
                s = min(sutun, key=lambda k: abs(sutun[k] - orta))
                for saat in re.findall(r"\d+", w[4]) if w[4].startswith("(") else [w[4]]:
                    if saat.isdigit():
                        hucre.add((s, int(saat)))
            if hucre:
                out.setdefault(gevsek(ad), set()).update(hucre)
    return out


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--secmeli", required=True)
    ap.add_argument("--pdf-dir", required=True)
    ap.add_argument("--onayli", required=True)
    ap.add_argument("--cizelge", help="TTKB haftalık ders çizelgesi PDF'i (sınıf ve saat denetimi)")
    a = ap.parse_args()

    cizelge = cizelge_oku(a.cizelge) if a.cizelge else {}
    kayitlar = json.load(open(a.secmeli, encoding="utf-8"))
    dersler: dict[tuple[str, str], list[dict]] = collections.defaultdict(list)
    for r in kayitlar:
        # Bir ders iki modül taşıyabilir (MBU.MU / MBU.BU): önek de anahtarda.
        onek_r = re.match(r"(.+?)\.\d", r["outcomeParts"][0]["code"]).group(1)
        dersler[(r["subjectName"], r["sourceFile"], onek_r)].append(r)

    onayli: list[dict] = []
    okunan: dict[str, dict] = {}
    bir_saat: dict[str, set[str]] = {}
    for (ad, dosya, _onek), rs in sorted(dersler.items()):
        if dosya not in okunan:
            okunan[dosya] = oku(os.path.join(a.pdf_dir, dosya))
        resmi = okunan[dosya]
        # Önek ilk sayıya kadar ("MBU.MU.1.1.1" -> "MBU.MU").
        onek = re.match(r"(.+?)\.\d", rs[0]["outcomeParts"][0]["code"]).group(1)
        uretilen: dict[str, dict] = {}
        uniteler: dict[str, set[str]] = collections.defaultdict(set)
        sorunlar = []
        dolu: dict[str, int] = collections.Counter()
        for r in rs:
            for p in r["outcomeParts"]:
                uretilen.setdefault(p["code"], p)
                uniteler[p["code"]].add(r["unitTitle"])
            # Bu kapının denetlemediği program metinleri pakete girmez.
            dolu.update(f for f in DENETIMSIZ if r.get(f))
        if dolu:
            sorunlar.append(f"denetimsiz alan dolu: {dict(dolu)} kayıtta")
        resmi_kodlar = {k for k in resmi if re.match(r"(.+?)\.\d", k) and re.match(r"(.+?)\.\d", k).group(1) == onek}
        if set(uretilen) != resmi_kodlar:
            eksik = sorted(resmi_kodlar - set(uretilen))
            fazla = sorted(set(uretilen) - resmi_kodlar)
            sorunlar.append(f"kod farkı: eksik {eksik[:6]} fazla {fazla[:6]}")
        for kod in sorted(set(uretilen) & resmi_kodlar):
            p = uretilen[kod]
            # MEB'in PDF'i bir kodu iki yerde farklı yazabiliyor (ÇAPU.5.1.1:
            # yanlış etiketli sayfada 2 adım, kendi 1. ünitesinde 3 adım).
            # Kodun KENDİ ünitesindeki geçiş esastır; farklılık raporlanır.
            unite_no = re.findall(r"\d+", kod)[1]
            gecisler = resmi[kod]
            # Kendi ünitesinde de iki geçiş olabilir: programın "yapıyı
            # tanıtan" örnek sayfası (RİHO.5.1.2: 1 adım) belgede asıl
            # üniteden ÖNCE gelir; sonuncusu esastır.
            kendi = [x for x in gecisler if (x.get("tema") or "").strip().startswith(f"{unite_no}.")]
            g = kendi[-1] if kendi else gecisler[-1]
            if len({(gevsek(x.get("baslik", "")), len(x.get("adimlar", []))) for x in gecisler}) > 1:
                print(f"   not: {kod} MEB'in PDF'inde {len(gecisler)} farklı yazımla geçiyor; kendi ünitesindeki esas")
            if {gevsek(u) for u in uniteler[kod]} != {gevsek(g.get("tema", ""))}:
                sorunlar.append(f"{kod} ünite: {sorted(uniteler[kod])} / '{g.get('tema', '')}'")
            if gevsek(p["text"]) != gevsek(g.get("baslik", "")):
                sorunlar.append(f"{kod} metin: '{p['text'][:50]}' / '{g.get('baslik', '')[:50]}'")
            if [gevsek(x) for x in p["steps"]] != [gevsek(x) for x in g.get("adimlar", [])]:
                sorunlar.append(f"{kod} adım: {len(p['steps'])} / {len(g.get('adimlar', []))}")
        # Her plan (sınıf, etiket) tek bir düzeyin/sınıfın bütün kazanımlarını
        # taşımalı; 1 saatlik planı olan programda 1 saatlik plan programın
        # 1 saatlik listesini.
        if dosya not in bir_saat:
            bir_saat[dosya] = bir_saat_kodlari(os.path.join(a.pdf_dir, dosya))
        planlar: dict[tuple[int, str], set[str]] = collections.defaultdict(set)
        saatler: dict[tuple[int, str], set[str]] = collections.defaultdict(set)
        for r in rs:
            planlar[(r["gradeLevel"], r["publisher"])] |= {p["code"] for p in r["outcomeParts"]}
            saatler[(r["gradeLevel"], r["publisher"])].add(r["lessonHours"])
        for (sinif, etiket), kodlar in sorted(planlar.items()):
            ilk = {re.findall(r"\d+", k)[0] for k in kodlar}
            if len(ilk) != 1:
                sorunlar.append(f"{sinif}. sınıf {etiket}: iki düzey karışmış {sorted(ilk)}")
                continue
            d = ilk.pop()
            tam = {k for k in resmi_kodlar if re.findall(r"\d+", k)[0] == d}
            bir = {k for k in bir_saat[dosya] if k in tam}
            beklenen = bir if saatler[(sinif, etiket)] == {"1"} and bir else tam
            if kodlar != beklenen:
                sorunlar.append(f"{sinif}. sınıf {etiket}: eksik {sorted(beklenen - kodlar)[:4]} "
                                f"fazla {sorted(kodlar - beklenen)[:4]}")
        # Sınıf ve haftalık saat çizelgeyle aynı olmalı.
        if cizelge:
            resmi_sh = cizelge.get(gevsek(ad))
            uretilen_sh = {(s, int(h)) for (s, _e), hs in saatler.items() for h in hs}
            if resmi_sh is None:
                print(f"   not: {ad} çizelgede yok (spor ortaokulu çizelgesi elde değil); sınıf/saat denetlenmedi")
            elif uretilen_sh != resmi_sh:
                sorunlar.append(f"çizelge: üretilen {sorted(uretilen_sh)} / çizelge {sorted(resmi_sh)}")
        if sorunlar:
            print(f"RED    {ad} ({len(uretilen)} kazanım, programda {len(resmi_kodlar)})")
            for s in sorunlar[:8]:
                print("         ", s)
        else:
            print(f"ONAY   {ad} ({len(uretilen)} kazanım)")
            onayli += rs
    json.dump(onayli, open(a.onayli, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print(f"Onaylı: {len(onayli)} kayıt -> {a.onayli}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
