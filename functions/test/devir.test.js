/**
 * Sınıf devri (Ö10, 22 Aralık 2026): sınıf öğretmeni değişince veliler
 * yeni öğretmene taşınır.
 *
 * Kullanıcı kararları: mesaj geçmişi taşınmaz; eşleşmeyen velinin bağı
 * kapanır ("yeni öğretmenden kod iste"); eski öğretmenin telefonundaki
 * sınıfa dokunulmaz; kod 7 gün, tek kullanım.
 */
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { DEVIR_SURESI_MS, devirKoduOzeti, devirOnizle, devirUygula } from '../devir.js';

function sahteDb(baslangic) {
  const belgeler = new Map(Object.entries(baslangic));
  const docRef = (yol) => ({
    path: yol,
    id: yol.split('/').at(-1),
    get: async () => ({ exists: belgeler.has(yol), data: () => belgeler.get(yol) }),
  });
  const snap = (yollar) => ({
    docs: yollar.map((y) => ({ id: y.split('/').at(-1), ref: docRef(y), data: () => belgeler.get(y) })),
  });
  const sorgu = (secici, filtre = []) => ({
    where: (f, op, v) => sorgu(secici, [...filtre, [f, v]]),
    get: async () =>
      snap([...belgeler.keys()].filter((y) => secici(y) && filtre.every(([f, v]) => belgeler.get(y)?.[f] === v))),
  });
  const colRef = (yol) => ({
    ...sorgu((y) => y.startsWith(`${yol}/`) && y.split('/').length === yol.split('/').length + 1),
    doc: (id) => docRef(`${yol}/${id}`),
  });
  return {
    belgeler,
    collection: colRef,
    batch: () => {
      const islemler = [];
      return {
        set: (ref, veri, ops) => islemler.push(() =>
          belgeler.set(ref.path, ops?.merge ? { ...(belgeler.get(ref.path) ?? {}), ...veri } : veri)),
        delete: (ref) => islemler.push(() => belgeler.delete(ref.path)),
        commit: async () => islemler.forEach((f) => f()),
      };
    },
  };
}

const ESKI = 'ogretmenEskiAAAAAAA1';
const YENI = 'ogretmenYeniBBBBBBB2';
const YABANCI = 'ogretmenBaskaCCCCCC3';
const OKUL = '712345';
const KOD = 'K7M2-9QPX';
const OZET = devirKoduOzeti(KOD);
const ESKI_SINIF = `cls_${ESKI}_43`;
const YENI_SINIF = `cls_${YENI}_rk3m9q2x7v1pz`;
const SIMDI = new Date('2027-09-10T10:00:00Z');

function okul({ durum = 'acik', olusma = new Date('2027-09-08T10:00:00Z') } = {}) {
  const bag = (veli, ogrenci, no, ad) => ({
    parentUid: veli,
    parentName: `Veli ${veli}`,
    relation: 'Anne',
    studentCloudId: `stu_${ESKI}_${ogrenci}`,
    studentName: ad,
    studentNumber: no,
    classCloudId: ESKI_SINIF,
    className: '5-A',
    teacherUid: ESKI,
    status: 'active',
    codeHash: `h_${ogrenci}`,
  });
  return {
    [`class_handovers/${OZET}`]: {
      fromUid: ESKI,
      fromName: 'Ayşe Öğretmen',
      schoolId: OKUL,
      classCloudId: ESKI_SINIF,
      className: '5-A',
      createdAt: olusma,
      status: durum,
    },
    [`school_teachers/${OKUL}_${ESKI}`]: { teacherUid: ESKI },
    [`school_teachers/${OKUL}_${YENI}`]: { teacherUid: YENI },
    [`school_teachers/999_${YABANCI}`]: { teacherUid: YABANCI },
    [`class_rooms/${YENI_SINIF}`]: { teacherUid: YENI },
    // Ali: anne ve baba; Ece: anne; Can: yeni listede yok (nakil).
    [`parent_links/veliA_stu_${ESKI}_1`]: bag('veliA', 1, 452, 'Ali KAYA'),
    [`parent_links/veliB_stu_${ESKI}_1`]: bag('veliB', 1, 452, 'Ali KAYA'),
    [`parent_links/veliE_stu_${ESKI}_2`]: bag('veliE', 2, 453, 'Ece TUNA'),
    [`parent_links/veliC_stu_${ESKI}_3`]: bag('veliC', 3, 454, 'Can ÖZ'),
    [`parent_class_access/veliA_${ESKI_SINIF}`]: { parentUid: 'veliA', classCloudId: ESKI_SINIF },
    [`parent_class_access/veliB_${ESKI_SINIF}`]: { parentUid: 'veliB', classCloudId: ESKI_SINIF },
    [`parent_class_access/veliE_${ESKI_SINIF}`]: { parentUid: 'veliE', classCloudId: ESKI_SINIF },
    [`parent_class_access/veliC_${ESKI_SINIF}`]: { parentUid: 'veliC', classCloudId: ESKI_SINIF },
    [`parent_tokens/h_1`]: { teacherUid: ESKI, classCloudId: ESKI_SINIF },
    [`parent_tokens/h_2`]: { teacherUid: ESKI, classCloudId: ESKI_SINIF },
    // Eski öğretmenin başka sınıfı: dokunulmamalı.
    [`parent_links/veliZ_stu_${ESKI}_9`]: { ...bag('veliZ', 9, 500, 'Zeynep'), classCloudId: `cls_${ESKI}_7` },
    [`parent_tokens/h_9`]: { teacherUid: ESKI, classCloudId: `cls_${ESKI}_7` },
    // Eski oda ve mesajları: eski öğretmende kalır.
    [`class_rooms/${ESKI_SINIF}`]: { teacherUid: ESKI },
    [`class_rooms/${ESKI_SINIF}/messages/m1`]: { teacherUid: ESKI, parentUserId: 'veliA' },
  };
}

const eslesme = [
  { eski: `stu_${ESKI}_1`, yeni: `stu_${YENI}_rali00000001` },
  { eski: `stu_${ESKI}_2`, yeni: `stu_${YENI}_rece00000002` },
];

test('önizleme: velisi bağlı öğrenciler okul no ve adla; hiçbir şey değişmez', async () => {
  const db = sahteDb(okul());
  const once = new Map(db.belgeler);
  const s = await devirOnizle(db, YENI, { kod: 'k7m29qpx' }, SIMDI);
  assert.equal(s.sinifAdi, '5-A');
  assert.equal(s.eskiOgretmen, 'Ayşe Öğretmen');
  const ali = s.ogrenciler.find((o) => o.okulNo === 452);
  assert.deepEqual(ali, { eskiOgrenci: `stu_${ESKI}_1`, okulNo: 452, ad: 'Ali KAYA', veliSayisi: 2 });
  assert.equal(s.ogrenciler.length, 3, 'başka sınıfın öğrencisi yok');
  assert.deepEqual(db.belgeler, once);
});

test('KRITIK: eşleşen veliler taşınır, eşleşmeyen kapanır, eski kodlar silinir, kod kullanılır', async () => {
  const db = sahteDb(okul());
  const sonuc = await devirUygula(
    db,
    YENI,
    { kod: KOD, yeniSinif: YENI_SINIF, yeniSinifAdi: '6-A', eslesmeler: eslesme },
    SIMDI,
  );
  assert.deepEqual(sonuc, { tasinan: 3, ogrenci: 2, kapanan: 1, kod: 2 });
  const b = db.belgeler;

  // Ali'nin annesi ve babası yeni öğretmende.
  for (const veli of ['veliA', 'veliB']) {
    const yeni = b.get(`parent_links/${veli}_stu_${YENI}_rali00000001`);
    assert.equal(yeni.teacherUid, YENI);
    assert.equal(yeni.classCloudId, YENI_SINIF);
    assert.equal(yeni.className, '6-A');
    assert.equal(yeni.codeHash, '', 'eski kod taşınmaz');
    assert.equal(yeni.parentUid, veli);
    assert.equal(yeni.studentNumber, 452);
    assert.ok(b.has(`parent_class_access/${veli}_${YENI_SINIF}`));
    assert.ok(!b.has(`parent_links/${veli}_stu_${ESKI}_1`));
    assert.ok(!b.has(`parent_class_access/${veli}_${ESKI_SINIF}`));
    assert.equal(b.get(`parent_link_endings/${veli}_stu_${ESKI}_1`).reason, 'devir');
  }
  // Can yeni listede yok: bağ kapanır, veliye "yeni öğretmenden kod iste".
  assert.ok(!b.has(`parent_links/veliC_stu_${ESKI}_3`));
  assert.ok(!b.has(`parent_class_access/veliC_${ESKI_SINIF}`));
  assert.equal(b.get(`parent_link_endings/veliC_stu_${ESKI}_3`).reason, 'devir_kapandi');
  assert.ok(![...b.keys()].some((y) => y.startsWith('parent_links/veliC_')), 'Can taşınmadı');

  // Eski kodlar kapandı; başka sınıfın kodu yerinde.
  assert.ok(!b.has('parent_tokens/h_1') && !b.has('parent_tokens/h_2'));
  assert.ok(b.has('parent_tokens/h_9'));
  assert.ok(b.has(`parent_links/veliZ_stu_${ESKI}_9`), 'eski öğretmenin başka sınıfı');
  // Mesaj geçmişi eski odada kalır (kullanıcı kararı).
  assert.ok(b.has(`class_rooms/${ESKI_SINIF}/messages/m1`));
  assert.equal(b.get(`class_handovers/${OZET}`).status, 'kullanildi');
  assert.equal(b.get(`class_handovers/${OZET}`).usedBy, YENI);
});

test('KRITIK: kod ikinci kez kullanılamaz', async () => {
  const db = sahteDb(okul());
  const girdi = { kod: KOD, yeniSinif: YENI_SINIF, yeniSinifAdi: '6-A', eslesmeler: eslesme };
  await devirUygula(db, YENI, girdi, SIMDI);
  await assert.rejects(devirUygula(db, YENI, girdi, SIMDI), { kod: 'kullanilmis' });
  await assert.rejects(devirOnizle(db, YENI, { kod: KOD }, SIMDI), { kod: 'kullanilmis' });
});

test('KRITIK: reddetme yolları', async () => {
  const girdi = (ek = {}) => ({ kod: KOD, yeniSinif: YENI_SINIF, yeniSinifAdi: '6-A', eslesmeler: eslesme, ...ek });
  const dene = (db, uid, g, simdi = SIMDI) => devirUygula(db, uid, g, simdi);

  await assert.rejects(dene(sahteDb(okul()), YENI, girdi({ kod: 'AAAA-BBBB' })), { kod: 'kod-yok' });
  await assert.rejects(dene(sahteDb(okul()), YENI, girdi({ kod: 'KISA' })), { kod: 'gecersiz-kod' });
  await assert.rejects(dene(sahteDb(okul({ durum: 'iptal' })), YENI, girdi()), { kod: 'kullanilmis' });
  await assert.rejects(
    dene(sahteDb(okul()), YENI, girdi(), new Date(new Date('2027-09-08T10:00:00Z').getTime() + DEVIR_SURESI_MS + 1)),
    { kod: 'suresi-doldu' },
  );
  await assert.rejects(dene(sahteDb(okul()), ESKI, girdi()), { kod: 'kendi-kodu' });
  await assert.rejects(dene(sahteDb(okul()), YABANCI, girdi()), { kod: 'farkli-okul' });
  // Yeni sınıf ya da öğrenci çağıranın değilse.
  await assert.rejects(dene(sahteDb(okul()), YENI, girdi({ yeniSinif: `cls_${YABANCI}_1` })), { kod: 'gecersiz-sinif' });
  await assert.rejects(
    dene(sahteDb(okul()), YENI, girdi({ eslesmeler: [{ eski: `stu_${ESKI}_1`, yeni: `stu_${YABANCI}_r1` }] })),
    { kod: 'gecersiz-eslesme' },
  );
  // Aynı yeni öğrenciye iki eski öğrenci.
  await assert.rejects(
    dene(sahteDb(okul()), YENI, girdi({
      eslesmeler: [
        { eski: `stu_${ESKI}_1`, yeni: `stu_${YENI}_rx` },
        { eski: `stu_${ESKI}_2`, yeni: `stu_${YENI}_rx` },
      ],
    })),
    { kod: 'gecersiz-eslesme' },
  );
  // Yeni sınıfın odası yok.
  const odasiz = sahteDb(okul());
  odasiz.belgeler.delete(`class_rooms/${YENI_SINIF}`);
  await assert.rejects(dene(odasiz, YENI, girdi()), { kod: 'oda-yok' });
});

test('reddedilen denemeler hiçbir şeyi değiştirmez', async () => {
  const db = sahteDb(okul());
  const once = new Map(db.belgeler);
  await assert.rejects(
    devirUygula(db, YABANCI, { kod: KOD, yeniSinif: YENI_SINIF, eslesmeler: eslesme }, SIMDI),
    { kod: 'farkli-okul' },
  );
  assert.deepEqual(db.belgeler, once);
});

test('kod özeti telefondakiyle aynı (devir_deposu_test.dart aynı sabiti bekler)', () => {
  assert.equal(devirKoduOzeti('k7m2-9qpx'), '92a59b0f990b00e453130344243ee5bfaa32e576e2a9b129688c0bd1789a0a35');
  assert.equal(devirKoduOzeti('K7M2 9QPX'), devirKoduOzeti('k7m29qpx'));
});
