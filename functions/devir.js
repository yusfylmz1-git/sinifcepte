/**
 * Sınıf devri (Ö10, 22 Aralık 2026): sınıf öğretmeni değişince veliler
 * yeni öğretmene taşınır.
 *
 * ## Neden fonksiyon
 * Kurallar öğretmenin velinin adına bağ yazmasına izin vermez (doğru
 * olarak: bağ yalnız kodu bilen velinin kendisi tarafından kurulur).
 * Taşımayı, iki öğretmenin de kim olduğunu ve aynı okulda olduğunu
 * denetleyen sunucu yapar.
 *
 * ## Akış
 * 1. Eski öğretmen telefonda devir kodu üretir; `class_handovers/{özet}`
 *    belgesini kendisi yazar (kural: yalnız kendi sınıfı, tek kullanım).
 * 2. Yeni öğretmen kodu girer; `devirOnizle` eski sınıftaki bağların
 *    okul no + öğrenci adı listesini döndürür (hiçbir şey değişmez).
 *    Eşleştirme yeni öğretmenin TELEFONUNDA yapılır; öğrenci listesi
 *    buluta gönderilmez.
 * 3. `devirUygula` yalnız eşleşen çiftleri alır (eski → yeni öğrenci
 *    kimliği), her birini denetler ve bağları taşır.
 *
 * ## Kullanıcı kararları (22 Aralık 2026)
 * - Mesaj geçmişi taşınmaz: eski oda eski öğretmende kalır.
 * - Eşleşmeyen velinin bağı kapanır; veliye "yeni öğretmenden kod iste".
 * - Eski öğretmenin telefonundaki sınıfa dokunulmaz.
 * - Devir kodu 7 gün geçerli, tek kullanımlık.
 */
import { createHash } from 'node:crypto';

export const DEVIR_SURESI_MS = 7 * 24 * 60 * 60 * 1000;
const TOPLU_SINIR = 400;
const EN_COK_ESLESME = 300;

/** Kullanıcıya gösterilecek sebep `kod` alanında; uygulama metni seçer. */
export class DevirHatasi extends Error {
  constructor(kod, mesaj) {
    super(mesaj);
    this.kod = kod;
  }
}

/** "K7M2-9QPX" → "K7M29QPX": büyük harf, yalnız harf ve rakam. */
export const devirKoduDuzle = (kod) =>
  String(kod ?? '')
    .toUpperCase()
    .replace(/[^A-Z0-9]/g, '');

/** Kodun özeti (tuzsuz SHA-256): telefondaki `DevirDeposu.ozet` ile aynı;
 *  iki taraf `devir.test.js` ve `devir_deposu_test.dart`'taki sabitle sınanır. */
export const devirKoduOzeti = (kod) => createHash('sha256').update(devirKoduDuzle(kod)).digest('hex');

const zamanMs = (t) => {
  if (t && typeof t.toMillis === 'function') return t.toMillis();
  if (t instanceof Date) return t.getTime();
  const n = Date.parse(t ?? '');
  return Number.isNaN(n) ? null : n;
};

async function devriYukle(db, uid, kod, simdi) {
  if (devirKoduDuzle(kod).length !== 8) {
    throw new DevirHatasi('gecersiz-kod', 'Devir kodu 8 karakter olmalı.');
  }
  const ref = db.collection('class_handovers').doc(devirKoduOzeti(kod));
  const snap = await ref.get();
  if (!snap.exists) throw new DevirHatasi('kod-yok', 'Devir kodu bulunamadı.');
  const h = snap.data();
  if (h.status !== 'acik') throw new DevirHatasi('kullanilmis', 'Bu devir kodu kullanılmış ya da iptal edilmiş.');
  const olusma = zamanMs(h.createdAt);
  if (olusma == null || simdi.getTime() - olusma > DEVIR_SURESI_MS) {
    throw new DevirHatasi('suresi-doldu', 'Devir kodunun süresi dolmuş.');
  }
  if (h.fromUid === uid) throw new DevirHatasi('kendi-kodu', 'Kendi devir kodunuzu kullanamazsınız.');
  const okul = await db.collection('school_teachers').doc(`${h.schoolId}_${uid}`).get();
  if (!okul.exists) throw new DevirHatasi('farkli-okul', 'Devir yalnız aynı okulun öğretmenleri arasında yapılır.');
  return { ref, h };
}

async function sinifBaglari(db, h) {
  const snap = await db
    .collection('parent_links')
    .where('classCloudId', '==', h.classCloudId)
    .where('teacherUid', '==', h.fromUid)
    .get();
  return snap.docs
    .filter((d) => (d.data().status ?? 'active') === 'active')
    .map((d) => ({ id: d.id, ref: d.ref, veri: d.data() }));
}

/** Önizleme: eski sınıfta velisi bağlı öğrenciler. Hiçbir şey değişmez. */
export async function devirOnizle(db, uid, girdi, simdi = new Date()) {
  const { h } = await devriYukle(db, uid, girdi?.kod, simdi);
  const ogrenciler = new Map();
  for (const b of await sinifBaglari(db, h)) {
    const stu = b.veri.studentCloudId;
    const o = ogrenciler.get(stu) ?? {
      eskiOgrenci: stu,
      okulNo: Number(b.veri.studentNumber ?? 0),
      ad: String(b.veri.studentName ?? ''),
      veliSayisi: 0,
    };
    o.veliSayisi += 1;
    ogrenciler.set(stu, o);
  }
  return {
    sinifAdi: String(h.className ?? ''),
    eskiOgretmen: String(h.fromName ?? ''),
    ogrenciler: [...ogrenciler.values()],
  };
}

/** Taşıma. Yazmalar önce yeni kayıtlar, sonra silmeler: yarıda kalırsa
 *  veli iki bağlı kalır ama kaybolmaz; kod hâlâ açık olduğu için yeniden
 *  çağrılınca kalanlar tamamlanır (yazmalar aynı kimliklere). */
export async function devirUygula(db, uid, girdi, simdi = new Date()) {
  const { ref, h } = await devriYukle(db, uid, girdi?.kod, simdi);
  const yeniSinif = String(girdi?.yeniSinif ?? '');
  const yeniSinifAdi = String(girdi?.yeniSinifAdi ?? '').slice(0, 40);
  const eslesmeler = Array.isArray(girdi?.eslesmeler) ? girdi.eslesmeler : null;

  const anahtar = '[A-Za-z0-9]+';
  if (!new RegExp(`^cls_${uid}_${anahtar}$`).test(yeniSinif)) {
    throw new DevirHatasi('gecersiz-sinif', 'Yeni sınıf size ait değil.');
  }
  if (!eslesmeler || eslesmeler.length > EN_COK_ESLESME) {
    throw new DevirHatasi('gecersiz-eslesme', 'Eşleşme listesi geçersiz.');
  }
  const stuDeseni = new RegExp(`^stu_${uid}_${anahtar}$`);
  const harita = new Map();
  const yeniler = new Set();
  for (const e of eslesmeler) {
    const eski = String(e?.eski ?? '');
    const yeni = String(e?.yeni ?? '');
    if (!stuDeseni.test(yeni) || !eski || harita.has(eski) || yeniler.has(yeni)) {
      throw new DevirHatasi('gecersiz-eslesme', 'Eşleşme listesi geçersiz.');
    }
    harita.set(eski, yeni);
    yeniler.add(yeni);
  }
  const oda = await db.collection('class_rooms').doc(yeniSinif).get();
  if (!oda.exists || oda.data().teacherUid !== uid) {
    throw new DevirHatasi('oda-yok', 'Yeni sınıfın bulut odası yok.');
  }

  const baglar = await sinifBaglari(db, h);
  const zaman = simdi.toISOString();
  const yeniKayitlar = [];
  const silinecek = [];
  const eskiErisimler = new Set();
  const yeniErisimler = new Map();
  const tasinanOgrenci = new Set();
  let tasinan = 0;
  let kapanan = 0;

  for (const b of baglar) {
    const v = b.veri;
    const veli = String(v.parentUid ?? '');
    if (!veli) continue;
    const yeni = harita.get(v.studentCloudId);
    const not = {
      parentUid: veli,
      studentCloudId: v.studentCloudId,
      teacherUid: h.fromUid,
      studentName: String(v.studentName ?? ''),
      at: zaman,
    };
    if (yeni) {
      yeniKayitlar.push([
        db.collection('parent_links').doc(`${veli}_${yeni}`),
        {
          ...v,
          studentCloudId: yeni,
          classCloudId: yeniSinif,
          className: yeniSinifAdi || v.className || '',
          teacherUid: uid,
          codeHash: '',
          status: 'active',
          devirFrom: h.fromUid,
          devirAt: zaman,
        },
      ]);
      yeniErisimler.set(`${veli}_${yeniSinif}`, {
        parentUid: veli,
        classCloudId: yeniSinif,
        studentCloudId: yeni,
        grantedAt: zaman,
      });
      yeniKayitlar.push([db.collection('parent_link_endings').doc(b.id), { ...not, reason: 'devir' }]);
      tasinan += 1;
      tasinanOgrenci.add(yeni);
    } else {
      yeniKayitlar.push([db.collection('parent_link_endings').doc(b.id), { ...not, reason: 'devir_kapandi' }]);
      kapanan += 1;
    }
    silinecek.push(b.ref);
    eskiErisimler.add(`${veli}_${h.classCloudId}`);
  }
  for (const [id, veri] of yeniErisimler) {
    yeniKayitlar.push([db.collection('parent_class_access').doc(id), veri]);
  }
  for (const id of eskiErisimler) silinecek.push(db.collection('parent_class_access').doc(id));

  // Eski kodlar kapanır: eski sınıfın koduyla yeni bağ kurulamasın.
  const kodlar = await db
    .collection('parent_tokens')
    .where('teacherUid', '==', h.fromUid)
    .where('classCloudId', '==', h.classCloudId)
    .get();
  for (const d of kodlar.docs) silinecek.push(d.ref);

  const islemler = [
    ...yeniKayitlar.map(([r, veri]) => (t) => t.set(r, veri)),
    ...silinecek.map((r) => (t) => t.delete(r)),
  ];
  for (let i = 0; i < islemler.length; i += TOPLU_SINIR) {
    const toplu = db.batch();
    for (const f of islemler.slice(i, i + TOPLU_SINIR)) f(toplu);
    await toplu.commit();
  }
  // En son: kod kullanıldı (yarıda kalırsa yeniden çağrılabilsin).
  const son = db.batch();
  son.set(ref, { status: 'kullanildi', usedBy: uid, usedAt: zaman, tasinan, kapanan }, { merge: true });
  await son.commit();

  return { tasinan, ogrenci: tasinanOgrenci.size, kapanan, kod: kodlar.docs.length };
}
