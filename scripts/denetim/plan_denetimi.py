"""Paketi MEB yıllık plan Excel'lerine karşı HAFTA HAFTA denetler.

    python -I scripts/denetim/plan_denetimi.py --kaynak <excel_kok> [<excel_kok> ...] --rapor <cikti.json>

Boru hattı kodunu KULLANMAZ (Excel'i excel_plan.py okur). Her Excel
sayfası, kazanım kodu örtüşmesiyle paketteki bir ders × sınıf × okul
türüne eşlenir; eşleşme ölçülür, tahmin edilmez. Sonra her hafta için:

  kod      haftanın kazanım kodları farklı (eksik / fazla)
  adim     haftanın süreç bileşenleri farklı (eksik / fazla)
  tasima   Excel'de o hafta boş, pakette bir önceki haftanın içeriği var
  tema     tema/ünite adı farklı
  metin    haftanın kazanım+süreç metni Excel'dekinden farklı (kırpma, eksik
           cümle, karışma); gevşek karşılaştırma, benzerlik < 0.97
  hafta    Excel'deki hafta pakette yok ya da tersi
  onek     eski program kaydı MEB'in öneksiz yazdığı koda önek eklemiş

ve sayfa düzeyinde:
  pakette_yok   MEB'in planı var, pakette karşılığı yok
  kaynaksiz     pakette var, hiçbir MEB planına eşlenmedi
"""

from __future__ import annotations

import argparse
import collections
import difflib
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from excel_plan import oku as excel_oku  # noqa: E402
from program_pdf import ESKI_TDE_EK, KOD, eski_tde_oku, gevsek, tema_anahtari  # noqa: E402

KOK = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PAKET = os.path.join(KOK, "assets", "data", "official_maarif_kazanimlar.json")


def cekirdek(kod: str) -> str:
    """'KİM.9.1.1' / 'KIM9.1.1' / '9.1.1.' -> '9.1.1';  'T.D.5.3' -> 'D.5.3'.

    Önek düşen MEB dosyalarıyla karşılaştırma için harf öneki atılır;
    Türkçe beceri harfi (D/O/K/Y) ayırt edici olduğu için korunur."""
    k = kod.strip().rstrip(".").upper()
    m = re.match(r"^T\.([DOKY])\.(.*)$", k)
    if m:
        return f"{m.group(1)}.{m.group(2)}"
    return re.sub(r"^[A-ZÇĞİÖŞÜ]+\.?(?=(\d|H\.|[IVX]+\.))", "", k)


def tam_kod(kod: str) -> str:
    """'TDE9.1.1.' -> 'TDE.9.1.1'; önek varsa korunur."""
    k = kod.strip().rstrip(".").upper()
    return re.sub(r"^([A-ZÇĞİÖŞÜ]+)(\d)", r"\1.\2", k)


def onekli(kod: str) -> bool:
    return bool(re.match(r"^[A-ZÇĞİÖŞÜ]", kod.strip().upper())) and not re.match(r"^H\.\d", kod.strip().upper())


def kelimeler(metin: str) -> collections.Counter:
    # Bitişik yazım ayrılır (iki tarafa da): "b)çözünürlüğe" -> "b) çözünürlüğe",
    # "MÜZ.9.2.3.Batı" -> "MÜZ.9.2.3. Batı" (Kimya 10, Müzik 9, Matematik 5).
    metin = re.sub(r"(?<![\w(])([a-zçğıöşü])\)(?=\S)", r"\1) ", metin or "")
    metin = re.sub(rf"(?<![\w.])({KOD})\.(?=[A-Za-zÇĞİÖŞÜçğıöşü])", r"\1. ", metin)
    return collections.Counter(w for w in (gevsek(x) for x in re.split(r"\s+", metin)) if w)


_EK_ATIF = re.compile(r"([A-Z])\.(\d{1,2}(?:\.\d{1,2})?)\s*[-–]\s*\1\.(\d{1,2}(?:\.\d{1,2})?)\s*kazanım\s+ve\s+"
                      r"açıklamaları\s+için\s+bkz\.?\s*EK\s*\d+", re.I)
_BLOK_BASI = re.compile(rf"^\s*(?:{KOD})\.?\s")
_TATIL_NOTU = re.compile(r"^\s*(?:\d\.\s*)?(?:DÖNEM\s+)?(?:ARA\s+TATİL|YARIYIL\s+TATİL)\w*\s*[:(]?\s*\d", re.I)
_KODLA_BASLAR = re.compile(r"^\s*(?:[A-ZÇĞİÖŞÜ]{1,6}\.?(?:[A-ZÇĞİÖŞÜ]{1,2}\.)?)?\d{1,2}(?:\.\d{1,2})+\.?\s")


def tekil_satirlar(metinler: list[str]) -> list[str]:
    """Kodla başlayan aynı satır (kazanım başlığının iki sütunda tekrarı)
    bir kez sayılır. Kodsuz satırlar AYNI hücrede tekrar etse de korunur:
    İngilizce hücrede satıra kaymış ortak ifade ("school life and
    education…") her kazanımın parçasıdır. (Aynı metnin iki SÜTUNDA
    yazılması excel_plan.al içinde ayıklanır.)

    Kodla başlayan BLOĞUN TAMAMI birebir tekrarsa bir kez sayılır: İngilizce
    6 "ENG.6.6.R2. Students can bring information…" aynı hücrede iki kez
    (paket bir kez basar). Metni farklı aynı kodlu bloklara dokunulmaz."""
    gorulen: set[str] = set()
    gorulen_blok: set[str] = set()
    out = []
    for m in metinler:
        bloklar: list[list[str]] = []
        for s in m.split("\n"):
            if _BLOK_BASI.match(s) or not bloklar:
                bloklar.append([s])
            else:
                bloklar[-1].append(s)
        for b in bloklar:
            if _BLOK_BASI.match(b[0]):
                anahtar = gevsek(" ".join(b))
                if anahtar in gorulen_blok:
                    continue
                gorulen_blok.add(anahtar)
            for s in b:
                # Her kod satırı (bloğun başı olmasa da: öneksiz "12.1.1.1."
                # KOD kalıbına uymadığından blok başı sayılmaz) bir kez sayılır.
                g = gevsek(s)
                # Açıklama sütununda yalnız kodu tekrar eden satır ("F.8.2.1.2.",
                # Fen 8) metin değildir.
                if re.fullmatch(rf"\s*(?:{KOD})\.?\s*", s) and any(x.startswith(g) for x in gorulen):
                    continue
                if _KODLA_BASLAR.match(s):
                    if g in gorulen:
                        continue
                    gorulen.add(g)
                out.append(s)
    return out


def saat_anahtari(saat) -> str:
    """Ders saati karşılaştırması: boşluk ve sayı biçimi ("5.0" = "5") yok
    sayılır. Rakamsız metin ("SCHOOL-BASED PLANNING" sütuna yazılmış OTP
    şeridi) saat değildir: boş."""
    s = re.sub(r"\s+", "", str(saat if saat is not None else ""))
    if not re.search(r"\d", s):
        return ""
    # Parça parça ("3+(2)*"); rakamsız parça ("ARAPÇA ÖĞRETMENİ" imza
    # satırı saate karışmış) KORUNUR ki fark görünsün.
    return "+".join(re.sub(r"(?<!\d)(\d+)\.0(?!\d)", r"\1", p) for p in s.split("+") if p)


def adim_govdesi(a: str) -> str:
    # "g) g) Die Schüler…" (Almanca 5: MEB işareti iki kez yazmış) aynı adımdır.
    return gevsek(re.sub(r"^\s*([a-zçğıöşü])\)\s*(?:\1\)\s*)*", "", a))


def excel_haftalari(sayfa: dict) -> dict[str, dict]:
    """Aynı haftaya ait satırları birleştir (MEB bir haftayı kazanım başına
    ayrı satıra bölebiliyor)."""
    out: dict[str, dict] = {}
    for h in sayfa["haftalar"]:
        w = out.setdefault(h["bas"], {"bas": h["bas"], "kodlar": [], "adimlar": [], "tema": h["tema"],
                                      "saat": h["saat"], "etiket": h["etiket"], "bos": True,
                                      "seritler": []})
        # Haftanın ders saati: bütün satırlarının (şerit dahil) saat hücreleri,
        # birleşik hücre bir kez; MEB'in yazdığı sırayla "+" ile.
        saatler = w.setdefault("_saatler", {})
        for koken, deger in h.get("saat_hucreleri") or []:
            saatler.setdefault(tuple(koken), deger)
        w["saat_tum"] = "+".join(saatler.values())
        if h.get("serit"):
            w["seritler"].append(h["serit"])
            continue
        w["tema"] = w["tema"] or h["tema"]
        w["saat"] = w["saat"] or h["saat"]
        for k in h["kodlar"]:
            if k not in w["kodlar"]:
                w["kodlar"].append(k)
        # Adımlar SATIR düzeyinde tekilleşir: birleşik hücre her satıra
        # kopyalanır (aynı hücreler = aynı adımlar). Adım düzeyinde
        # tekilleştirme, Türkçe'de iki becerinin ORTAK adım cümlesini
        # ("Söz varlığı unsurlarının anlamına ilişkin mantıklı tahminde
        # bulunur.") tek sayıyordu.
        hucreler = set(map(tuple, h.get("hucreler") or []))
        gorulen = w.setdefault("_hucreler", set())
        if not hucreler or not hucreler <= gorulen:
            if "bloklar" not in h:
                w["adimlar"].extend(h["adimlar"])
            else:
                # Aynı kazanım AYNI adımlarla haftanın iki satırında yazılmışsa
                # (Türkçe 6: T.D.6.2, T.K.6.1 …) bir kez sayılır; paket de bir
                # kez basar. Farklı kazanımların ortak adım cümlesi korunur.
                bloklar = w.setdefault("_bloklar", set())
                for kod, adimlar, _ in h["bloklar"]:
                    anahtar = (kod, tuple(adim_govdesi(a) for a in adimlar))
                    if kod and adimlar and anahtar in bloklar:
                        continue
                    bloklar.add(anahtar)
                    w["adimlar"].extend(adimlar)
                # Süreç hücresinin adım listesi haftanın başka satırında AYNEN
                # yazılmışsa bir kez sayılır (SB 6, 32. hafta: iki satır, aynı 5 adım).
                surec_anahtari = tuple(adim_govdesi(a) for a in h["surec_adimlari"])
                surecler = w.setdefault("_surecler", set())
                if not surec_anahtari or surec_anahtari not in surecler:
                    surecler.add(surec_anahtari)
                    w["adimlar"].extend(h["surec_adimlari"])
        gorulen |= hucreler
        if h["metin"].strip():
            w["bos"] = False
            metin = h["metin"]
            if "bloklar" in h:
                # Adımlarla aynı ölçü: haftanın önceki satırında AYNI kod ve
                # AYNI adımlarla geçmiş kazanım bloğunun metni ikinci kez
                # sayılmaz (Türkçe 5-7'de sahte "eksik 300 kelime").
                gorulen_m = w.setdefault("_metin_bloklari", set())
                parcalar = []
                for kod, adimlar, govde in h["bloklar"]:
                    anahtar = (kod, tuple(adim_govdesi(a) for a in adimlar))
                    if kod and adimlar and anahtar in gorulen_m:
                        continue
                    gorulen_m.add(anahtar)
                    parcalar.append(govde)
                metin = "\n".join(x for x in parcalar + [h.get("surec_metni", "")] if x)
            if metin.strip() and metin not in w.setdefault("metinler", []):
                w["metinler"].append(metin)
        if h.get("fark") and h["fark"] not in w.setdefault("farklar", []):
            w["farklar"].append(h["fark"])
    return out


def paket_gruplari(paket: list[dict]) -> dict[tuple, dict]:
    g: dict[tuple, dict] = {}
    for r in paket:
        k = (r["gradeLevel"], r["subjectName"], r.get("publisher") or "")
        d = g.setdefault(k, {"haftalar": {}, "cekirdekler": set(), "tamlar": set(), "izler": set(),
                             "program": r.get("sourceProgram") or ""})
        iz = gevsek(r.get("outcomeDescription"))[:40]
        if len(iz) >= 30 and not (r.get("isHolidayWeek") or r.get("isPlaceholder")):
            d["izler"].add(iz)
        bas = (r.get("dateRange") or {}).get("startDate")
        if bas:
            d["haftalar"][bas] = r
        if not (r.get("isHolidayWeek") or r.get("isPlaceholder")):
            for p in r.get("outcomeParts") or []:
                if p.get("code"):
                    d["cekirdekler"].add(cekirdek(p["code"]))
                    d["tamlar"].add(tam_kod(p["code"]))
    return g


def okul_turu_puani(dosya: str, yayin: str) -> int:
    """Kod kümesi aynı iki plan (Türkçe 8 MEB / Hecce) dosya adındaki
    okul türü ya da yayınevi sözcüğüyle ayrılır; adında yayınevi geçmeyen
    dosya etiketsiz gruba gider."""
    d, y = tema_anahtari(dosya), tema_anahtari(yayin)
    for ad in ("fen", "anadolu", "sosyalbilimler", "hecce", "ada", "imamhatip", "islam1", "islam2"):
        if ad in y:
            return 1 if ad in d else -1
    return 0


def ek_denetimi(paket: list[dict], eski_programlar: dict[str, str]) -> list[dict]:
    """Planın "bkz. EK n" ile programa gönderdiği kazanımlar Excel'de yazılı
    değildir; pakete programdan açılır (programRef) ya da açıklaması
    programdan tamamlanır (explanationRef). Bu parçalar Excel karşılaştırması
    dışında kalır, burada programın BAĞIMSIZ okumasıyla karşılaştırılır:
    EK numarası kodun bölümüne uymalı, metin/adım/açıklama programla aynı
    olmalı."""
    okuma = {ad: eski_tde_oku(yol) for ad, yol in eski_programlar.items()}
    out: list[dict] = []
    goruldu: set[tuple] = set()
    for r in paket:
        prog = okuma.get(r.get("subjectName"))
        if prog is None:
            continue
        for p in r.get("outcomeParts") or []:
            ref = p.get("programRef") or p.get("explanationRef")
            if not ref:
                continue
            kod = p.get("code") or ""
            anahtar = (kod, ref, bool(p.get("programRef")), gevsek(p.get("text")),
                       tuple(gevsek(x) for x in p.get("steps") or []), gevsek(p.get("explanation")))
            if anahtar in goruldu:
                continue
            goruldu.add(anahtar)
            yer = {"kod": kod, "ref": ref, "sinif": r.get("gradeLevel"), "yayin": r.get("publisher"),
                   "hafta": r.get("weekNumber")}
            bolum = ESKI_TDE_EK.get(ref)
            if not bolum or not kod.startswith(bolum + "."):
                out.append(dict(yer, tur="ek_bolumu", beklenen=bolum))
                continue
            g = prog.get(kod)
            if g is None:
                out.append(dict(yer, tur="programda_yok"))
                continue
            if p.get("programRef") and gevsek(p.get("text")) != gevsek(g["baslik"]):
                out.append(dict(yer, tur="metin", paket=p.get("text"), program=g["baslik"]))
            if [gevsek(x) for x in p.get("steps") or []] != [gevsek(x) for x in g["adimlar"]]:
                out.append(dict(yer, tur="adim", paket=len(p.get("steps") or []), program=len(g["adimlar"])))
            if gevsek(p.get("explanation")) != gevsek(g["aciklama"]):
                out.append(dict(yer, tur="aciklama", paket=(p.get("explanation") or "")[:80],
                                program=g["aciklama"][:80]))
    return out


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--kaynak", nargs="+", required=True)
    ap.add_argument("--paket", default=PAKET)
    ap.add_argument("--rapor", required=True)
    ap.add_argument("--eski-program", nargs="*", default=[],
                    help='"Ders adı=program.pdf": planın "bkz. EK n" ile gönderdiği eski program')
    a = ap.parse_args()

    paket = json.load(open(a.paket, encoding="utf-8"))
    gruplar = paket_gruplari(paket)
    eslenen_gruplar: set[tuple] = set()
    sayfa_raporlari = []

    dosyalar = []
    for kok in a.kaynak:
        for dp, _, fs in os.walk(kok):
            if "_zip" in dp:
                continue
            dosyalar += [os.path.join(dp, f) for f in sorted(fs) if f.lower().endswith((".xls", ".xlsx"))]

    for yol in dosyalar:
        try:
            sayfalar = excel_oku(yol)
        except Exception as hata:  # noqa: BLE001
            sayfa_raporlari.append({"dosya": yol, "hata": f"okunamadı: {hata}"})
            continue
        for s in sayfalar:
            rap = {"dosya": os.path.relpath(yol, KOK), "sayfa": s["sayfa"], "sinif": s.get("sinif")}
            if "hata" in s:
                rap["hata"] = s["hata"]
                sayfa_raporlari.append(rap)
                continue
            haftalar = excel_haftalari(s)
            sayfada_otp = any(re.search(r"okultemelli", gevsek(x))
                              for h in s["haftalar"] for x in [h.get("serit") or "", h.get("metin") or "",
                                                               h.get("tema") or ""])
            tum_kodlar = [k for w in haftalar.values() for k in w["kodlar"]]
            # Önek karşılaştırması: Excel kodları önekliyse TAM kodla eşle
            # (TDB.1.2.1 ile BEO.1.2.1 çakışmasın); öneksizse çekirdekle.
            tam_mod = bool(tum_kodlar) and sum(onekli(k) for k in tum_kodlar) * 2 > len(tum_kodlar)
            kodla = tam_kod if tam_mod else cekirdek
            anahtar = "tamlar" if tam_mod else "cekirdekler"
            ex_cek = {kodla(k) for k in tum_kodlar}
            ex_iz = {gevsek("\n".join(w.get("metinler", [])))[:40] for w in haftalar.values()}
            ex_iz = {x for x in ex_iz if len(x) >= 30}
            rap["esleme"] = "kod" if ex_cek else "metin"
            if not ex_cek and not ex_iz:
                rap["hata"] = "kazanım metni yok"
                rap["hafta_sayisi"] = len(haftalar)
                sayfa_raporlari.append(rap)
                continue
            adaylar = []
            for gk, gd in gruplar.items():
                # Hazırlık sayfası yalnız hazırlık grubuyla eşlenir. Sınıfsız
                # kodlu derslerde (TDE2.3 her sınıfta aynı) hazırlık planı 11.
                # sınıfa eşleniyor ve her haftası sahte fark çıkıyordu.
                if s.get("sinif") and str(gk[0]) != s["sinif"]:
                    continue
                if ex_cek:
                    if not gd[anahtar]:
                        continue
                    kes = len(ex_cek & gd[anahtar])
                    birlesim = len(ex_cek | gd[anahtar])
                else:
                    # Kodsuz eski programlar (DKAB 4-8-12 vb.): hafta metinlerinin
                    # ilk 40 harfi parmak izi olarak eşlenir.
                    kes = len(ex_iz & gd["izler"])
                    birlesim = len(ex_iz | gd["izler"])
                if not kes:
                    continue
                jac = kes / birlesim
                adaylar.append((round(jac, 3), okul_turu_puani(yol, gk[2]), gk))
            adaylar.sort(reverse=True)
            if not adaylar or adaylar[0][0] < 0.3:
                rap["durum"] = "pakette_yok"
                rap["en_yakin"] = [f"{x[2]} j={x[0]}" for x in adaylar[:2]]
                rap["kod_sayisi"] = len(ex_cek) or len(ex_iz)
                sayfa_raporlari.append(rap)
                continue
            jac, _, gk = adaylar[0]
            ayni_puan = [x[2] for x in adaylar if x[0] == jac and x[1] == adaylar[0][1]]
            for x in ayni_puan:
                eslenen_gruplar.add(x)
            rap.update({"durum": "eslendi", "grup": list(gk), "jaccard": jac,
                        "esit_aday": [list(x) for x in ayni_puan[1:]]})
            gd = gruplar[gk]
            sorunlar = []
            for bas, w in sorted(haftalar.items()):
                r = gd["haftalar"].get(bas)
                if r is None:
                    sorunlar.append({"tur": "hafta", "bas": bas, "not": "Excel'de var, pakette yok",
                                     "kodlar": w["kodlar"]})
                    continue
                if r.get("isHolidayWeek"):
                    if w["kodlar"]:
                        sorunlar.append({"tur": "hafta", "bas": bas, "not": "pakette tatil, Excel'de ders",
                                         "kodlar": w["kodlar"]})
                    continue
                # Ders saati: teftişte ilk bakılan sütun. MEB o haftaya ne yazdıysa
                # ("5", "3+(2)*", "(7)*") paket onu taşımalı; boş bırakılan saat
                # uygulamada elle yazılmış haritayla dolduruluyordu (ÇYDEM 8'de
                # MEB 5 saat yazmışken Orientation/Revision haftalarına "2").
                # Sütuna yazılmış OTP metni ("SCHOOL-BASED PLANNING") saat değildir.
                e_saat = saat_anahtari(w.get("saat_tum"))
                p_saat = saat_anahtari(r.get("lessonHours"))
                if (e_saat or p_saat) and e_saat != p_saat:
                    sorunlar.append({"tur": "saat", "bas": bas, "excel": w.get("saat_tum"),
                                     "paket": r.get("lessonHours")})
                # Eski program planı kazanımı programa gönderir: "C.1.2 -C.1.17
                # kazanım ve açıklamaları için bkz. EK 6" -> C.1.2 … C.1.17 beklenir.
                atif_kodlari = []
                for m in _EK_ATIF.finditer("\n".join(w.get("metinler", []))):
                    on = m.group(1) + "." + (m.group(2).rsplit(".", 1)[0] + "." if "." in m.group(2) else "")
                    for no in range(int(m.group(2).rsplit(".", 1)[-1]), int(m.group(3).rsplit(".", 1)[-1]) + 1):
                        atif_kodlari.append(f"{on}{no}")
                if atif_kodlari:
                    w["kodlar"] = list(dict.fromkeys(w["kodlar"] + atif_kodlari))
                    w["metinler"] = [_EK_ATIF.sub(" ", x) for x in w.get("metinler", [])]
                # "(Kazanım açıklamaları için bkz. EK 2)" bir nottur, kazanım metni değil.
                w["metinler"] = [re.sub(r"\(?\s*Kazanım\s+açıklamaları\s+için\s+bkz\.?\s*EK\s*\d+\s*\)?", " ", x,
                                        flags=re.I) for x in w.get("metinler", [])]
                # Maarif'te önek tamamlama (MEB "11.3.3" -> paket "KİM.11.3.3")
                # kasıtlıdır; MEB'in yazdığı hâl `planCode`ta durur. Excel o hafta
                # hangisini yazdıysa o karşılaştırılır (Teknoloji ve Tasarım 7: MEB
                # "TT 7.9.1" yazmış, denetim "TT.7.9.1" okuyor; paket planCode "7.9.1").
                e_kodlar = {kodla(k) for k in w["kodlar"]}
                p_kod = [kodla(p["code"]) if kodla(p["code"]) in e_kodlar or not p.get("planCode")
                         else kodla(p["planCode"])
                         for p in r.get("outcomeParts") or [] if p.get("code")]
                # Beceri başlığı (Arapça "ARP.6.1.1. DİNLEME/…") grup başlığına taşındı.
                for p in r.get("outcomeParts") or []:
                    m = re.match(r"^\s*([A-ZÇĞİÖŞÜ]{2,5}\.\d{1,2}\.\d{1,2}\.\d{1,2})\.", p.get("groupTitle") or "")
                    if m and kodla(m.group(1)) not in p_kod:
                        p_kod.append(kodla(m.group(1)))
                e_kod = [kodla(k) for k in w["kodlar"]]
                # MEB "OKUL TEMELLİ PLANLAMA" yazdıysa paket o haftayı OTP
                # (tam hafta) ya da OTP notlu (kazanımla birlikte) işaretlemeli.
                # gevsek() Türkçe küçültür: "PLANNING" -> "plannıng".
                # Tema sütununa yazılmış OTP de sayılır (Görsel Sanatlar 6, 36-37. hafta).
                # Sayfa sonundaki dayanak notu ("Bu çerçeve yıllık plan; 1) 19.09.2022
                # …") OTP'yi anlatır, haftayı OTP yapmaz (Kur'an 6).
                e_otp = any(re.search(r"okultemelli|schoolbasedplann[iı]ng|schulbas[iı]erteplanung", gevsek(x))
                            for x in w["seritler"] + w.get("metinler", []) + [w.get("tema") or ""]
                            if not re.match(r"\s*bu\s+(?:çerçeve\s+)?yıllık\s+plan", x.lower()))
                # Ders saatindeki "*" sayfanın OTP dipnotudur ("2+1*", SB 7 8. hafta).
                e_otp = e_otp or (sayfada_otp and "*" in (w.get("saat") or ""))
                p_otp = bool(r.get("isOtpWeek") or r.get("hasOtpNote"))
                if e_otp != p_otp:
                    sorunlar.append({"tur": "otp", "bas": bas, "excel": e_otp, "paket": p_otp})
                if w["bos"] and p_kod:
                    sorunlar.append({"tur": "tasima", "bas": bas, "paket": p_kod})
                    continue
                if set(p_kod) != set(e_kod):
                    sorunlar.append({"tur": "kod", "bas": bas, "eksik": sorted(set(e_kod) - set(p_kod)),
                                     "fazla": sorted(set(p_kod) - set(e_kod))})
                # Eski programın resmî kodu öneksizdir: MEB "12.2.7." yazdıysa
                # paket "COĞ.12.2.7" basmamalı (çekirdek karşılaştırması bunu
                # görmüyordu; 228 parça). Maarif'te önek tamamlama kasıtlıdır.
                if r.get("sourceProgram") == "legacy":
                    e_cek = {cekirdek(k) for k in w["kodlar"]}
                    e_onekli = {cekirdek(k) for k in w["kodlar"] if onekli(k)}
                    eklenen = sorted(p["code"] for p in r.get("outcomeParts") or []
                                     if p.get("code") and onekli(p["code"])
                                     and cekirdek(p["code"]) in e_cek and cekirdek(p["code"]) not in e_onekli)
                    if eklenen:
                        sorunlar.append({"tur": "onek", "bas": bas, "paket": eklenen[:6]})
                p_ad = collections.Counter(adim_govdesi(x) for p in r.get("outcomeParts") or []
                                           if not p.get("programRef") and not p.get("explanationRef")
                                           for x in p.get("steps") or [])
                e_ad = collections.Counter(adim_govdesi(x) for x in w["adimlar"])
                if p_ad != e_ad:
                    eksik = list((e_ad - p_ad).elements())
                    fazla = list((p_ad - e_ad).elements())
                    sorunlar.append({"tur": "adim", "bas": bas, "eksik_sayi": len(eksik),
                                     "fazla_sayi": len(fazla),
                                     "eksik": [x for x in w["adimlar"] if adim_govdesi(x) in eksik][:6],
                                     "fazla": [x for p in r.get("outcomeParts") or [] for x in p.get("steps") or []
                                               if adim_govdesi(x) in fazla][:6]})
                # Sıra farkını saymamak için kelime çantası: Excel'de olup pakette
                # olmayan kelime = öğretmene ulaşmayan MEB metni.
                # Eski program planı kazanımı iki sütunda tekrar eder (KAZANIM ve
                # KAZANIM AÇIKLAMASI aynı başlıkla başlar); aynı satır bir kez sayılır.
                # Hücreye yazılmış tatil notu ("1. DÖNEM ARA TATİLİ: 16-20 Kasım
                # 2026", Coğrafya 12) kazanım metni değildir; tatil haftası
                # uygulamada takvimden ayrıca basılır.
                e_k = kelimeler("\n".join(s for s in tekil_satirlar(w.get("metinler", []))
                                          if not _TATIL_NOTU.search(s)))
                # Paket metni YAPIDAN kurulur: `outcomeDescription` gösterim için
                # kırpılmış olabilir ve kırpılan kelimeler sahte "eksik" sayılıyordu.
                # Programdan açılan kazanımlar (EK atfı) Excel'de yazılı değil.
                tum_parcalar = r.get("outcomeParts") or []
                p_parcalar = [p for p in tum_parcalar if not p.get("programRef")]
                # Grup başlığı her alt kazanımda tekrarlanır; MEB bir kez yazar.
                # EK'ten açılan kazanımın başlığını ("YAZMA KAZANIMLARI") Excel
                # de yazar; o yüzden grup başlıkları bütün parçalardan.
                p_gruplar = list(dict.fromkeys(p.get("groupTitle") for p in tum_parcalar if p.get("groupTitle")))
                def yazilan_kod(p):  # Excel'in o hafta yazdığı biçim (önek tamamlama, planCode)
                    k = p.get("code") or ""
                    return k if not p.get("planCode") or kodla(k) in e_kodlar else p["planCode"]
                p_metin = " ".join(p_gruplar + [
                    " ".join([yazilan_kod(p), p.get("programTitle") or "", p.get("text") or ""]
                             # Açıklaması programdan tamamlanan kazanım (bkz. EK): açıklama Excel'de yok.
                             + ([] if p.get("explanationRef") else list(p.get("steps") or [])
                                + [p.get("explanation") or ""]))
                    for p in p_parcalar])
                # Yapı yoksa (eski kayıt) gösterim metni. Bütün parçalar EK'ten
                # açılmışsa gösterim metni EK metnidir, Excel'le karşılaştırılmaz
                # (önce buraya düşüyor, TDE 12'de sahte "90 fazla kelime" çıkıyordu).
                p_k = kelimeler(p_metin if tum_parcalar else r.get("outcomeDescription"))
                if p_otp and any(re.search(r"okultemelli", gevsek(m)) for m in w.get("metinler", [])):
                    # Uygulama OTP notunu kendi basar; MEB'in hücreye yazdığı
                    # "OKUL TEMELLİ PLANLAMA" eksik sayılmaz (şerit zaten ayrı).
                    # Bir kez: OTP haftasının gösterim metni zaten "Okul Temelli
                    # Planlama" (Coğrafya 10) ise iki kez sayılıyordu.
                    for k_, v_ in kelimeler("Okul Temelli Planlama").items():
                        p_k[k_] = max(p_k[k_], v_)
                # Farklılaştırma: MEB'in süreç hücresine yazdığı zenginleştirme
                # pakette `differentiation` alanında olmalı (kelimeleri eksiksiz).
                e_f = kelimeler("\n".join(w.get("farklar", [])))
                if e_f:
                    p_f = kelimeler(r.get("differentiation") or "")
                    f_eksik = e_f - p_f
                    if sum(f_eksik.values()) > max(2, 0.03 * sum(e_f.values())):
                        sorunlar.append({"tur": "fark", "bas": bas, "eksik_kelime": sum(f_eksik.values()),
                                         "eksik_ornek": [x for x, _ in f_eksik.most_common(8)]})
                # Kodsuz OTP haftası: Excel hücresindeki OTP tanımı ("Zümre
                # öğretmenler kurulu tarafından … kararlaştırılan çalışmalar",
                # Teknoloji ve Tasarım 7) kazanım değildir; pakette OTP kartı basılır.
                if r.get("isOtpWeek") and not w["kodlar"]:
                    e_k = collections.Counter()
                if e_k and p_k:
                    eksik = e_k - p_k
                    fazla = p_k - e_k
                    n_e, n_f, n = sum(eksik.values()), sum(fazla.values()), sum(e_k.values())
                    if n_e > max(2, 0.03 * n) or n_f > max(2, 0.03 * n):
                        sorunlar.append({"tur": "metin", "bas": bas, "excel_kelime": n,
                                         "eksik_kelime": n_e, "fazla_kelime": n_f,
                                         "eksik_ornek": [x for x, _ in eksik.most_common(8)],
                                         "fazla_ornek": [x for x, _ in fazla.most_common(8)]})
                if w["tema"] and tema_anahtari(w["tema"]) not in tema_anahtari(r.get("unitTitle")) \
                        and tema_anahtari(r.get("unitTitle")) not in tema_anahtari(w["tema"]):
                    sorunlar.append({"tur": "tema", "bas": bas, "excel": w["tema"][:80],
                                     "paket": (r.get("unitTitle") or "")[:80]})
            rap["hafta_sayisi"] = len(haftalar)
            # MEB'in fazladan satırı (tekrarlanan hafta no, pazartesi olmayan tarih).
            if s.get("meb_satirlari"):
                rap["meb_satirlari"] = s["meb_satirlari"]
            # Gözden geçirme listesi (sorun sayılmaz): Excel'in hiç satır
            # vermediği, pakette tatil/OTP olmayan BOŞ ders haftası. İki
            # haftalık etiketin ikinci haftası böyle boş kalıyordu ve hiçbir
            # karşılaştırmaya girmediği için görünmüyordu.
            excel_ilk, excel_son = (min(haftalar), max(haftalar)) if haftalar else ("", "")
            rap["bos_haftalar"] = sorted(
                b for b, r in gd["haftalar"].items()
                if b not in haftalar and excel_ilk < b < excel_son and not r.get("isHolidayWeek")
                and not r.get("isOtpWeek") and not r.get("outcomeParts"))
            rap["sayac"] = dict(collections.Counter(x["tur"] for x in sorunlar))
            rap["sorunlar"] = sorunlar
            sayfa_raporlari.append(rap)

    kaynaksiz = [list(k) for k, v in gruplar.items() if k not in eslenen_gruplar and v["cekirdekler"]]
    kodsuz = [list(k) for k, v in gruplar.items() if not v["cekirdekler"]]
    ek_sorunlari = ek_denetimi(paket, dict(x.split("=", 1) for x in a.eski_program))
    json.dump({"sayfalar": sayfa_raporlari, "kaynaksiz": kaynaksiz, "kodsuz_gruplar": kodsuz,
               "ek_sorunlari": ek_sorunlari},
              open(a.rapor, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    bos = [(r["dosya"], r["sayfa"], b) for r in sayfa_raporlari for b in r.get("bos_haftalar") or []]
    print(f"BOŞ    Excel'de satırı olmayan boş ders haftası (gözden geçir): {len(bos)}")
    for d, sy, b in bos[:12]:
        print(f"       {os.path.basename(d)[:40]:<40} {str(sy)[:22]:<22} {b}")
    if a.eski_program:
        print(f"EK     programdan açılan parçalar: {len(ek_sorunlari)} sorun")
        for s in ek_sorunlari[:10]:
            print("      ", s)

    for r in sayfa_raporlari:
        ad = f"{os.path.basename(r['dosya'])[:38]:<38} {str(r.get('sayfa'))[:14]:<14}"
        if r.get("hata"):
            print(f"HATA   {ad} {r['hata']}")
        elif r.get("durum") == "pakette_yok":
            print(f"YOK    {ad} kod={r['kod_sayisi']} en yakın: {r['en_yakin'][:1]}")
        else:
            g = r["grup"]
            print(f"{'TAMAM' if not r['sayac'] else 'SORUN':<6} {ad} -> {g[0]:>2} {g[1][:22]:<22} {g[2][:18]:<18} "
                  f"j={r['jaccard']:.2f} {r['sayac']}")
    print("\nKAYNAKSIZ (pakette var, MEB planına eşlenmedi):")
    for k in sorted(kaynaksiz):
        print("  ", k)
    print("KODSUZ (kazanım kodu taşımayan gruplar):", len(kodsuz))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
