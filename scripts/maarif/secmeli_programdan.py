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
    öğrenciler için hazırlanmış temel düzeydir"); her sınıfa iki plan
    verilir, öğretmen seçer.
  - Kazanımlar yıla eşit dağıtılıyordu; ünitenin ders saatine bakılmıyordu.

Burada ünitenin haftası programdaki DERS SAATİnden hesaplanır (ünite
saati / haftalık ders saati). Ünite içinde kazanımların hangi haftaya
düştüğü yine bir TAHMİNDİR; kayıtlar `isEstimatedSchedule` taşır ve
uygulama bunu öğretmene söyler. Kazanım, adım ve diğer bütün metinler
programdandır.

Programın kazanım sayısı denetimin bağımsız okuyucusuyla
(`scripts/denetim/program_pdf.py`) karşılaştırılır; tutmayan ders pakete
GİRMEZ (yanlış plan basmaktansa plan yok denir).
"""

from __future__ import annotations

import argparse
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
    "MD": ("Masal ve Destanlarımız", (5, 6), "", "masal-ve-destan", "duzey"),
    "YYB": ("Yazarlık ve Yazma Becerileri", (6, 7, 8), "", "yazarlik-ve-yazma", "duzey"),
    "MU": ("Matematik ve Bilim Uygulamaları", (5, 6, 7, 8), "", "matematik-ve-bilim", "duzey"),
    "BU": ("Bilim Uygulamaları", (5, 6, 7, 8), "", "matematik-ve-bilim", "duzey"),
    "TG": ("Trafik Güvenliği", (4,), "", "trafik-guvenligi", "tek"),
    "RİHO": ("Ritim Eğitimi ve Halk Oyunları", (5, 6, 7, 8), "Spor Ortaokulu", "ritim-egitimi", "sinif"),
    "ÇAPU": ("Çocuklarda Atletik Performans Uygulamaları", (5, 6, 7, 8), "Spor Ortaokulu",
             "cocuklarda-atletik", "sinif"),
    "BEST": ("Beden Eğitimi ve Sporun Temelleri", (5, 6, 7, 8), "Spor Ortaokulu", "sporun-temelleri",
             "sinif"),
}
_ROMEN = ["I", "II", "III", "IV"]

_UNITE = re.compile(r"(?m)^\s*(\d{1,2})\.\s*(ÜNİTE|TEMA)\s*:\s*(.+?)\s*$")
# Önek bazen yazılmaz: BEST 6 "6.1.1. İnsan vücudunun…" (aynı PDF'in uygulama
# bölümü "BEST.6.1.1" der); önek dersin önekiyle tamamlanır.
# MEB aynı PDF'te dört yazım kullanıyor: "BEST.5.1.1. Metin", "BEST. 8.3.1.",
# "BEST.8.1.3.Antrenman" (boşluksuz), "BEST.7.2.1 Spor" (son noktasız).
_KOD = re.compile(r"^\s*(?:([A-ZÇĞİÖŞÜ]{1,5})\.\s?)?(\d{1,2}\.\d{1,2}\.\d{1,2})(?:\.\s*|\s+)(\S.*)$")
# "a)" ya da "a." (GKN, MD programları noktalı yazar).
_ADIM = re.compile(r"^\s*([a-zçğıöşü])[).]\s+(.*)$")


def _metin(pdf: str) -> str:
    import pymupdf

    doc = pymupdf.open(pdf)
    t = "\n".join(p.get_text() for p in doc)
    t = unicodedata.normalize("NFC", t).replace("\t", " ")
    t = re.sub(r"[ -​ ]", " ", t)
    t = re.sub(r"­\s*\n\s*", "", t).replace("­", "")      # yumuşak tire
    t = re.sub(r"(?<=[a-zçğıöşü])-\n(?=[a-zçğıöşü])", "", t)          # satır sonu tirelemesi
    return t


def _tek(s: str) -> str:
    return re.sub(r"\s+", " ", s or "").strip()


def _arasi(blok: str, bas: str, son: str) -> str:
    m = re.search(bas + r"(.*?)" + son, blok, re.S)
    return _tek(m.group(1)) if m else ""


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


def _uygulamalar(blok: str) -> dict[str, str]:
    """Kazanım kodu -> programın öğrenme-öğretme uygulaması paragrafı."""
    # İlk kod etiketle aynı satırda olabilir ("Uygulamaları BEST.7.2.1").
    m = re.search(r"Öğrenme-Öğretme\s+Uygulamaları[ \t]*(.*?)(?:\n\s*FARKLILAŞTIRMA|\Z)", blok, re.S)
    if not m:
        return {}
    out: dict[str, str] = {}
    kod = None
    for satir in m.group(1).split("\n"):
        k = re.match(r"^\s*([A-ZÇĞİÖŞÜ]{1,5})\.\s?(\d{1,2}\.\d{1,2}\.\d{1,2})\.?\s*$", satir)
        if k:
            kod = f"{k.group(1)}.{k.group(2)}"
            out[kod] = ""
            continue
        if kod:
            out[kod] = f"{out[kod]} {satir.strip()}"
    return {k: _tek(v) for k, v in out.items() if _tek(v)}


def uniteler(pdf: str, onek: str) -> list[dict]:
    t = _metin(pdf)
    basliklar = list(_UNITE.finditer(t))
    # Aynı tema başlığı sayfa başında tekrar eder ("1. TEMA: …" tanıtım
    # sayfası, sonra tablo sayfası); ders saati birinde, öğrenme çıktıları
    # ötekinde kalıyordu. Ardışık aynı numaralı başlıklar, öğrenme çıktıları
    # bölümü görülene kadar tek blok olur.
    bloklar: list[list] = []
    for i, m in enumerate(basliklar):
        govde = t[m.end(): basliklar[i + 1].start() if i + 1 < len(basliklar) else len(t)]
        if bloklar and int(bloklar[-1][0].group(1)) == int(m.group(1)) and not re.search(
                r"ÖĞRENME\s+ÇIKTILARI\s+VE\s+SÜREÇ", bloklar[-1][1]):
            if len(_tek(m.group(3))) > len(_tek(bloklar[-1][0].group(3))):
                bloklar[-1][0] = m
            bloklar[-1][1] += "\n" + govde
        else:
            bloklar.append([m, govde])
    out = []
    for m, blok in bloklar:
        # Programın "yapıyı tanıtan" örnek sayfası gerçek ünite değildir.
        if "Ünite adını ifade eder" in blok or "Tema adını ifade eder" in blok:
            continue
        saat = re.search(r"DERS\s+SAATİ\s*\n?\s*(\d{1,3})", blok)
        govde = re.search(r"ÖĞRENME\s+ÇIKTILARI\s+VE\s+SÜREÇ\s+BİLEŞENLERİ\s*\n(.*?)\n\s*İÇERİK\s+ÇERÇEVESİ",
                          blok, re.S)
        if not saat or not govde:
            continue
        ciktilar = _ciktilar(govde.group(1), onek)
        # Kodun ünite/tema numarası başlıkla tutmalı ("ÇAPU.5.1.1" bir
        # "2. ÜNİTE" bloğunda ise o blok içindekiler/tanıtım artığıdır).
        if not ciktilar or any(int(p["code"].split(".")[2]) != int(m.group(1)) for p in ciktilar):
            continue
        sdb = _arasi(blok, r"Sosyal-Duygusal\s+Öğrenme\s+Becerileri", r"\n\s*Değerler\s*\n")
        deger = _arasi(blok, r"\n\s*Değerler\s*\n", r"Okuryazarlık\s+Becerileri")
        ob = _arasi(blok, r"Okuryazarlık\s+Becerileri", r"DİSİPLİNLER")
        out.append({
            "no": int(m.group(1)),
            "baslik": f"{m.group(1)}. {m.group(2)}: {_tek(m.group(3))}",
            "saat": int(saat.group(1)),
            "ciktilar": ciktilar,
            "icerik": _arasi(blok, r"İÇERİK\s+ÇERÇEVESİ", r"ÖĞRENME\s+KANITLARI"),
            "olcme": _arasi(blok, r"ÖĞRENME\s+KANITLARI\s*\(Ölçme\s+ve\s+Değerlendirme\)", r"ÖĞRENME-ÖĞRETME"),
            "beceri": ", ".join(x for x in (sdb, ob) if x and x != "-"),
            "deger": deger if deger != "-" else "",
            "uygulama": _uygulamalar(blok),
            "fark": _arasi(blok, r"FARKLILAŞTIRMA", r"\Z"),
        })
    return out


def kayitlar(pdf: str, onek: str, yil: str = "2026-2027") -> tuple[list[dict], list[str]]:
    ad, siniflar, okul, _, tur = SECMELILER[onek]
    uyarilar: list[str] = []
    takvim = build_calendar(yil)
    ders_haftalari = [w for w, info in sorted(takvim.items()) if not info["is_holiday"]]
    # Aynı (sınıf/düzey, ünite) iki kez okunursa (tanıtım sayfası + asıl
    # tablo) kazanımı çok olan tutulur.
    secilen: dict[tuple[str, ...], dict] = {}
    for u in uniteler(pdf, onek):
        a = tuple(u["ciktilar"][0]["code"].split(".")[1:3])
        if a not in secilen or len(u["ciktilar"]) > len(secilen[a]["ciktilar"]):
            secilen[a] = u
    tum = sorted(secilen.values(), key=lambda u: tuple(int(x) for x in u["ciktilar"][0]["code"].split(".")[1:3]))
    if not tum:
        return [], [f"{os.path.basename(pdf)}: {onek} ünitesi okunamadı"]

    def ilk(u: dict) -> int:
        return int(u["ciktilar"][0]["code"].split(".")[1])

    # Plan grupları: (sınıf, yayınevi etiketi, üniteler)
    if tur == "sinif":
        gruplar = [(s, okul, [u for u in tum if ilk(u) == s]) for s in siniflar]
    elif tur == "duzey":
        duzeyler = sorted({ilk(u) for u in tum})
        gruplar = [(s, f"{_ROMEN[d - 1]}. Düzey", [u for u in tum if ilk(u) == d])
                   for s in siniflar for d in duzeyler]
    else:
        gruplar = [(siniflar[0], okul, tum)]

    out: list[dict] = []
    for sinif, etiket, un in gruplar:
        if not un:
            uyarilar.append(f"{ad} {sinif} {etiket}: ünite yok")
            continue
        toplam = sum(u["saat"] for u in un)
        haftalik = max(1, round(toplam / 36))
        hafta_sira = 0
        for u in un:
            n = max(1, round(u["saat"] / haftalik))
            c = u["ciktilar"]
            for i in range(n):
                if hafta_sira >= len(ders_haftalari):
                    uyarilar.append(f"{ad} {sinif} {etiket}: üniteler öğretim yılına sığmadı ({u['baslik']})")
                    break
                dilim = c[i * len(c) // n: max(i * len(c) // n + 1, (i + 1) * len(c) // n)]
                parcalar = [dict(p, steps=list(p["steps"])) for p in dilim]
                uyg = " ".join(u["uygulama"].get(p["code"], "") for p in dilim).strip()
                out.append({
                    "gradeLevel": sinif,
                    "subjectName": ad,
                    "publisher": etiket,
                    "weekNumber": ders_haftalari[hafta_sira],
                    "unitTitle": u["baslik"],
                    "topicTitle": u["icerik"] or u["baslik"],
                    "outcomeParts": parcalar,
                    "outcomeCode": parcalar[0]["code"],
                    "outcomeDescription": " ".join(
                        " ".join([f"{p['code']}.", p["text"]] + p["steps"]) for p in parcalar),
                    "lessonHours": str(haftalik),
                    "assessment": u["olcme"] or None,
                    "maarifSkills": u["beceri"] or None,
                    "maarifValues": u["deger"] or None,
                    "differentiation": u["fark"] or None,
                    "officialActivity": uyg or None,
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
