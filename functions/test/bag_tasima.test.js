/**
 * Veli bağı taşıma ve erişim güvencesi (A5, 23 Aralık 2026).
 *
 * Yeniden eşleştirme: telefon yedeksiz değişti / sınıf yeniden yüklendi;
 * veliler eski öğrenci kimliğinden yenisine taşınır, veli hiçbir şey
 * görmez (kullanıcı kararı; not `tasindi`). Şube taşıma (Ö4): öğrenci
 * aynı, sınıf değişir. Erişim güvencesi (İ6): bağ silinince velinin o
 * sınıftaki duyuru erişimi bağlarla eşitlenir.
 */
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { baglariTasi, bagSilindi } from '../bag_tasima.js';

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
    islemSayisi: 0,
    async runTransaction(fn) {
      this.islemSayisi++;
      const islemler = [];
      const t = {
        get: (refYaDaSorgu) => refYaDaSorgu.get(),
        set: (ref, veri) => islemler.push(() => belgeler.set(ref.path, veri)),
        delete: (ref) => islemler.push(() => belgeler.delete(ref.path)),
      };
      const sonuc = await fn(t);
      islemler.forEach((f) => f());
      return sonuc;
    },
  };
}

const OGR = 'ogretmenAAAAAAAAAAA1';
const BASKA = 'ogretmenBaskaCCCCCC3';
const ESKI_SINIF = `cls_${OGR}_43`;
const YENI_SINIF = `cls_${OGR}_rk3m9q2x7v1pz`;
const B_SUBESI = `cls_${OGR}_44`;
const SIMDI = new Date('2027-01-10T10:00:00Z');

const bag = (veli, ogrenci, { sinif = ESKI_SINIF, ad = 'Ali KAYA', no = 452, ogretmen = OGR } = {}) => ({
  parentUid: veli,
  parentName: `Veli ${veli}`,
  relation: 'Anne',
  studentCloudId: `stu_${ogretmen}_${ogrenci}`,
  studentName: ad,
  studentNumber: no,
  classCloudId: sinif,
  className: sinif === ESKI_SINIF ? '5-A' : '5-B',
  teacherUid: ogretmen,
  status: 'active',
  codeHash: `h_${ogrenci}`,
});

function durum() {
  return {
    [`class_rooms/${ESKI_SINIF}`]: { teacherUid: OGR },
    [`class_rooms/${YENI_SINIF}`]: { teacherUid: OGR },
    [`class_rooms/${B_SUBESI}`]: { teacherUid: OGR },
    // Ali: anne + baba. Anne'nin aynı sınıfta bir çocuğu daha var (Ece).
    [`parent_links/veliA_stu_${OGR}_1`]: bag('veliA', 1),
    [`parent_links/veliB_stu_${OGR}_1`]: bag('veliB', 1),
    [`parent_links/veliA_stu_${OGR}_2`]: bag('veliA', 2, { ad: 'Ece KAYA', no: 453 }),
    [`parent_class_access/veliA_${ESKI_SINIF}`]: { parentUid: 'veliA', classCloudId: ESKI_SINIF },
    [`parent_class_access/veliB_${ESKI_SINIF}`]: { parentUid: 'veliB', classCloudId: ESKI_SINIF },
    [`parent_tokens/h_1`]: { teacherUid: OGR, studentCloudId: `stu_${OGR}_1`, classCloudId: ESKI_SINIF, className: '5-A' },
    [`parent_tokens/h_2`]: { teacherUid: OGR, studentCloudId: `stu_${OGR}_2`, classCloudId: ESKI_SINIF, className: '5-A' },
    // Başka öğretmenin bağı: hiçbir durumda dokunulmaz.
    [`parent_links/veliZ_stu_${BASKA}_1`]: bag('veliZ', 1, { ogretmen: BASKA, sinif: `cls_${BASKA}_1` }),
    [`parent_tokens/h_z`]: { teacherUid: BASKA, studentCloudId: `stu_${BASKA}_1`, classCloudId: `cls_${BASKA}_1` },
  };
}

const aliYeni = {
  eski: `stu_${OGR}_1`,
  yeni: `stu_${OGR}_rali00000001`,
  sinif: YENI_SINIF,
  sinifAdi: '5-A',
  ogrenciAdi: 'Ali Kaya',
  okulNo: 452,
};

test('KRITIK: yeniden eşleştirme — veliler yeni öğrenciye taşınır, veli pencere görmez (tasindi)', async () => {
  const db = sahteDb(durum());
  const sonuc = await baglariTasi(db, OGR, { tasimalar: [aliYeni] }, SIMDI);
  assert.deepEqual(sonuc, { tasinan: 2, ogrenci: 1, kod: 1 });
  const b = db.belgeler;
  for (const veli of ['veliA', 'veliB']) {
    const yeni = b.get(`parent_links/${veli}_stu_${OGR}_rali00000001`);
    assert.equal(yeni.parentUid, veli);
    assert.equal(yeni.teacherUid, OGR);
    assert.equal(yeni.classCloudId, YENI_SINIF);
    assert.equal(yeni.studentName, 'Ali Kaya', 'ad telefondaki kayıttan');
    assert.equal(yeni.studentNumber, 452);
    assert.equal(yeni.codeHash, '', 'eski kod taşınmaz');
    assert.equal(yeni.tasindiFrom, `stu_${OGR}_1`);
    assert.equal(yeni.relation, 'Anne', 'veli bilgisi korunur');
    assert.ok(!b.has(`parent_links/${veli}_stu_${OGR}_1`));
    assert.equal(b.get(`parent_link_endings/${veli}_stu_${OGR}_1`).reason, 'tasindi');
    assert.ok(b.has(`parent_class_access/${veli}_${YENI_SINIF}`));
  }
  // Baba'nın eski sınıfta başka çocuğu yok: eski erişim kapanır.
  assert.ok(!b.has(`parent_class_access/veliB_${ESKI_SINIF}`));
  // Anne'nin eski sınıfta Ece'si duruyor: eski erişim KALIR.
  assert.ok(b.has(`parent_class_access/veliA_${ESKI_SINIF}`));
  assert.ok(b.has(`parent_links/veliA_stu_${OGR}_2`));
  // Ali'nin eski kodu kapandı; Ece'ninki yerinde.
  assert.ok(!b.has('parent_tokens/h_1'));
  assert.ok(b.has('parent_tokens/h_2'));
  // Başka öğretmen: dokunulmadı.
  assert.ok(b.has(`parent_links/veliZ_stu_${BASKA}_1`) && b.has('parent_tokens/h_z'));
});

test('KRITIK: şube taşıma (Ö4) — bağ yerinde, sınıf ve erişim yeni şubede, kod yeni şubeye geçer', async () => {
  const db = sahteDb(durum());
  const sonuc = await baglariTasi(
    db,
    OGR,
    { tasimalar: [{ eski: `stu_${OGR}_1`, yeni: `stu_${OGR}_1`, sinif: B_SUBESI, sinifAdi: '5-B' }] },
    SIMDI,
  );
  assert.deepEqual(sonuc, { tasinan: 2, ogrenci: 1, kod: 1 });
  const b = db.belgeler;
  for (const veli of ['veliA', 'veliB']) {
    const l = b.get(`parent_links/${veli}_stu_${OGR}_1`);
    assert.equal(l.classCloudId, B_SUBESI);
    assert.equal(l.className, '5-B');
    assert.equal(l.codeHash, 'h_1', 'bağın öteki alanları korunur');
    assert.ok(!b.has(`parent_link_endings/${veli}_stu_${OGR}_1`), 'bağ kapanmadı, not yok');
    assert.ok(b.has(`parent_class_access/${veli}_${B_SUBESI}`));
  }
  assert.ok(!b.has(`parent_class_access/veliB_${ESKI_SINIF}`));
  assert.ok(b.has(`parent_class_access/veliA_${ESKI_SINIF}`), 'Ece hâlâ 5-A');
  assert.equal(b.get('parent_tokens/h_1').classCloudId, B_SUBESI);
  assert.equal(b.get('parent_tokens/h_1').className, '5-B');
  assert.equal(b.get('parent_tokens/h_1').studentCloudId, `stu_${OGR}_1`);
});

const aliAdDuzeltme = {
  eski: `stu_${OGR}_1`,
  yeni: `stu_${OGR}_1`,
  sinif: ESKI_SINIF,
  sinifAdi: '5-A',
  ogrenciAdi: 'Ali Can KAYA',
  okulNo: 462,
};

test('KRITIK: ad/numara düzeltme (Ö11) — bağdaki ad ve numara, koddaki ad güncellenir; sınıf, erişim aynı', async () => {
  const db = sahteDb(durum());
  const once = new Map(db.belgeler);
  const sonuc = await baglariTasi(db, OGR, { tasimalar: [aliAdDuzeltme] }, SIMDI);
  assert.deepEqual(sonuc, { tasinan: 2, ogrenci: 1, kod: 1 });
  const b = db.belgeler;
  for (const veli of ['veliA', 'veliB']) {
    const l = b.get(`parent_links/${veli}_stu_${OGR}_1`);
    assert.equal(l.studentName, 'Ali Can KAYA');
    assert.equal(l.studentNumber, 462);
    assert.equal(l.classCloudId, ESKI_SINIF);
    assert.equal(l.codeHash, 'h_1', 'bağın öteki alanları korunur');
    assert.ok(!b.has(`parent_link_endings/${veli}_stu_${OGR}_1`), 'veli pencere görmez');
    assert.deepEqual(b.get(`parent_class_access/${veli}_${ESKI_SINIF}`), once.get(`parent_class_access/${veli}_${ESKI_SINIF}`));
  }
  assert.deepEqual(b.get(`parent_links/veliA_stu_${OGR}_2`), once.get(`parent_links/veliA_stu_${OGR}_2`), 'Ece değişmez');
  assert.equal(b.get('parent_tokens/h_1').studentName, 'Ali Can KAYA');
  assert.equal(b.get('parent_tokens/h_1').classCloudId, ESKI_SINIF);
  assert.equal(b.get('parent_tokens/h_1').studentNumber, undefined, 'numara koda yazılmaz (ikinci faktör)');
  assert.deepEqual(b.get('parent_tokens/h_2'), once.get('parent_tokens/h_2'));
  assert.deepEqual(b.get(`parent_links/veliZ_stu_${BASKA}_1`), once.get(`parent_links/veliZ_stu_${BASKA}_1`));
});

test('ad düzeltmede numara verilmezse eski numara kalır; şube taşımada ad verilmezse eski ad kalır', async () => {
  const db = sahteDb(durum());
  await baglariTasi(db, OGR, { tasimalar: [{ ...aliAdDuzeltme, okulNo: 0 }] }, SIMDI);
  assert.equal(db.belgeler.get(`parent_links/veliA_stu_${OGR}_1`).studentNumber, 452);
  assert.equal(db.belgeler.get(`parent_links/veliA_stu_${OGR}_1`).studentName, 'Ali Can KAYA');
  const db2 = sahteDb(durum());
  await baglariTasi(db2, OGR, { tasimalar: [{ eski: `stu_${OGR}_1`, yeni: `stu_${OGR}_1`, sinif: B_SUBESI, sinifAdi: '5-B' }] }, SIMDI);
  assert.equal(db2.belgeler.get(`parent_links/veliA_stu_${OGR}_1`).studentName, 'Ali KAYA');
  assert.equal(db2.belgeler.get(`parent_links/veliA_stu_${OGR}_1`).studentNumber, 452);
});

test('KRITIK: tekrar çağırmak zararsız (internetsiz bekleyen iş yeniden denenir)', async () => {
  for (const t of [aliYeni, aliAdDuzeltme, { eski: `stu_${OGR}_1`, yeni: `stu_${OGR}_1`, sinif: B_SUBESI, sinifAdi: '5-B' }]) {
    const db = sahteDb(durum());
    await baglariTasi(db, OGR, { tasimalar: [t] }, SIMDI);
    const ilk = new Map(db.belgeler);
    const ikinci = await baglariTasi(db, OGR, { tasimalar: [t] }, new Date('2027-01-11T10:00:00Z'));
    assert.equal(ikinci.tasinan, 0);
    assert.deepEqual(db.belgeler, ilk);
  }
});

test('veli yeni öğrenciye zaten bağlıysa (yeni kodla) o bağ ezilmez', async () => {
  const d = durum();
  d[`parent_links/veliB_stu_${OGR}_rali00000001`] = {
    ...bag('veliB', 'rali00000001', { sinif: YENI_SINIF }),
    codeHash: 'h_yeni',
  };
  const db = sahteDb(d);
  await baglariTasi(db, OGR, { tasimalar: [aliYeni] }, SIMDI);
  assert.equal(db.belgeler.get(`parent_links/veliB_stu_${OGR}_rali00000001`).codeHash, 'h_yeni');
  assert.ok(!db.belgeler.has(`parent_links/veliB_stu_${OGR}_1`));
});

test('KRITIK: reddetme yolları; reddedilen deneme hiçbir şeyi değiştirmez', async () => {
  const dene = (db, tasimalar, uid = OGR) => baglariTasi(db, uid, { tasimalar }, SIMDI);
  const db = sahteDb(durum());
  const once = new Map(db.belgeler);

  await assert.rejects(dene(db, []), { kod: 'gecersiz-tasima' });
  await assert.rejects(baglariTasi(db, OGR, {}, SIMDI), { kod: 'gecersiz-tasima' });
  await assert.rejects(dene(db, Array.from({ length: 301 }, (_, i) => ({ ...aliYeni, eski: `stu_${OGR}_${i}`, yeni: `stu_${OGR}_y${i}` }))), { kod: 'gecersiz-tasima' });
  // Başka öğretmenin öğrencisini kendine çekemez / kendi öğrencisini ona veremez.
  await assert.rejects(dene(db, [{ ...aliYeni, eski: `stu_${BASKA}_1` }]), { kod: 'gecersiz-tasima' });
  await assert.rejects(dene(db, [{ ...aliYeni, yeni: `stu_${BASKA}_9` }]), { kod: 'gecersiz-tasima' });
  // Başka öğretmenin sınıfına taşıyamaz.
  await assert.rejects(dene(db, [{ ...aliYeni, sinif: `cls_${BASKA}_1` }]), { kod: 'gecersiz-sinif' });
  // Aynı eski iki kez / iki eski aynı yeniye.
  await assert.rejects(dene(db, [aliYeni, { ...aliYeni, yeni: `stu_${OGR}_rx` }]), { kod: 'gecersiz-tasima' });
  await assert.rejects(dene(db, [aliYeni, { ...aliYeni, eski: `stu_${OGR}_2` }]), { kod: 'gecersiz-tasima' });
  // Başka öğretmen çağırırsa kimlik deseni tutmaz.
  await assert.rejects(dene(db, [aliYeni], BASKA), { kod: 'gecersiz-tasima' });
  // Hedef oda yok.
  await assert.rejects(dene(db, [{ ...aliYeni, sinif: `cls_${OGR}_odasiz` }]), { kod: 'oda-yok' });
  // Oda başkasının.
  db.belgeler.set(`class_rooms/cls_${OGR}_cal`, { teacherUid: BASKA });
  await assert.rejects(dene(db, [{ ...aliYeni, sinif: `cls_${OGR}_cal` }]), { kod: 'oda-yok' });
  db.belgeler.delete(`class_rooms/cls_${OGR}_cal`);

  assert.deepEqual(db.belgeler, once);
});

test('KRITIK: erişim güvencesi — son bağ silinince erişim kapanır', async () => {
  const db = sahteDb({
    [`parent_class_access/veliB_${ESKI_SINIF}`]: { parentUid: 'veliB', classCloudId: ESKI_SINIF },
  });
  assert.equal(await bagSilindi(db, bag('veliB', 1)), 'silindi');
  assert.ok(!db.belgeler.has(`parent_class_access/veliB_${ESKI_SINIF}`));
  // Aynı anda silinen iki bağın tetikleri birbirini görmeden erişimi geri
  // kurmasın: okuma ve yazma tek işlemde.
  assert.equal(db.islemSayisi, 1);
});

test('KRITIK: erişim güvencesi — aynı sınıfta başka çocuk varsa erişim kalır, yoksa kurulur', async () => {
  const ece = bag('veliA', 2, { ad: 'Ece KAYA' });
  const db = sahteDb({
    [`parent_links/veliA_stu_${OGR}_2`]: ece,
    [`parent_class_access/veliA_${ESKI_SINIF}`]: { parentUid: 'veliA', classCloudId: ESKI_SINIF },
  });
  assert.equal(await bagSilindi(db, bag('veliA', 1)), 'yerinde');
  assert.ok(db.belgeler.has(`parent_class_access/veliA_${ESKI_SINIF}`));

  // Telefon kardeşi görmeyip erişimi yanlışlıkla silmişse geri kurulur.
  db.belgeler.delete(`parent_class_access/veliA_${ESKI_SINIF}`);
  assert.equal(await bagSilindi(db, bag('veliA', 1), SIMDI), 'kuruldu');
  assert.deepEqual(db.belgeler.get(`parent_class_access/veliA_${ESKI_SINIF}`), {
    parentUid: 'veliA',
    classCloudId: ESKI_SINIF,
    studentCloudId: `stu_${OGR}_2`,
    grantedAt: SIMDI.toISOString(),
  });
});

test('erişim güvencesi — arşivlenmiş bağ sayılmaz; başka sınıfın bağı sayılmaz; eksik veri', async () => {
  const db = sahteDb({
    [`parent_links/veliA_stu_${OGR}_2`]: { ...bag('veliA', 2), status: 'archived' },
    [`parent_links/veliA_stu_${OGR}_3`]: bag('veliA', 3, { sinif: B_SUBESI }),
    [`parent_class_access/veliA_${ESKI_SINIF}`]: { parentUid: 'veliA', classCloudId: ESKI_SINIF },
    [`parent_class_access/veliA_${B_SUBESI}`]: { parentUid: 'veliA', classCloudId: B_SUBESI },
  });
  assert.equal(await bagSilindi(db, bag('veliA', 1)), 'silindi');
  assert.ok(!db.belgeler.has(`parent_class_access/veliA_${ESKI_SINIF}`));
  assert.ok(db.belgeler.has(`parent_class_access/veliA_${B_SUBESI}`), 'öteki şube etkilenmez');
  assert.equal(await bagSilindi(db, { parentUid: 'veliA' }), 'eksik');
  assert.equal(await bagSilindi(db, undefined), 'eksik');
});
