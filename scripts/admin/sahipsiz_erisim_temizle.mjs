#!/usr/bin/env node
/**
 * Etkin bağı olmayan veli sınıf erişimlerini siler (A5, 23 Aralık 2026).
 *
 * ## Neden
 *
 * `parent_class_access/{veli}_{sinif}` velinin o sınıfın duyurularını ve
 * kadrosunu okumasını açar. Değişmez (VELI_BAG_TASARIMI İ8-2): erişimi olan
 * her velinin o sınıfta en az bir etkin bağı olmalı. Eski sürümler bağ
 * kapanınca erişimi her zaman silmiyordu (öğrenci telefonda aranıyordu,
 * internetsiz işlem yarım kalıyordu); veli çocuğu olmayan sınıfı görmeye
 * devam ediyordu.
 *
 * A5'ten sonra `bagSilinince` tetikleyicisi her bağ silinişinde erişimi
 * bağlardan yeniden kurar. Bu script tetikleyiciden önce kalanları bir kez
 * temizler. Kullanıcı kararı (23 Aralık 2026): "sil gitsin".
 *
 * ## Kullanım
 *
 *   # PowerShell
 *   $env:GOOGLE_APPLICATION_CREDENTIALS = "C:\secrets\sinifcepte-sa.json"
 *   node scripts/admin/sahipsiz_erisim_temizle.mjs            # yalnız sayar
 *   node scripts/admin/sahipsiz_erisim_temizle.mjs --uygula   # siler
 *
 * Service account JSON **asla commit edilmez**. Çıktıda veli kimliği
 * yazılmaz; yalnız sayılar ve sınıf kimlikleri.
 */

import { initializeApp, applicationDefault } from 'firebase-admin/app';
import { getFirestore, FieldValue } from 'firebase-admin/firestore';

const PROJE = 'sinifcepte';
const SAYFA = 500;
const TOPLU = 400;

const uygula = process.argv.includes('--uygula');

if (!process.env.GOOGLE_APPLICATION_CREDENTIALS) {
  console.error('GOOGLE_APPLICATION_CREDENTIALS tanımlı değil (service account JSON yolu).');
  process.exit(2);
}

initializeApp({ credential: applicationDefault(), projectId: PROJE });
const db = getFirestore();

/** Koleksiyonun bütün belgeleri, belge kimliği sırasıyla sayfa sayfa. */
async function hepsi(koleksiyon) {
  const sonuc = [];
  let son = null;
  for (;;) {
    let q = db.collection(koleksiyon).orderBy('__name__').limit(SAYFA);
    if (son) q = q.startAfter(son);
    const s = await q.get();
    sonuc.push(...s.docs);
    if (s.size < SAYFA) return sonuc;
    son = s.docs[s.docs.length - 1];
  }
}

const etkin = (v) => (v?.status ?? 'active') === 'active';

// Önce erişimler, sonra bağlar: arada kurulan yeni bağın erişimi yanlışlıkla
// sahipsiz sayılmasın.
const erisimler = await hepsi('parent_class_access');
const baglar = await hepsi('parent_links');

const etkinCiftler = new Set();
for (const d of baglar) {
  const v = d.data();
  if (etkin(v) && v.parentUid && v.classCloudId) etkinCiftler.add(`${v.parentUid}_${v.classCloudId}`);
}

const sahipsiz = [];
for (const d of erisimler) {
  const v = d.data();
  const cift = v.parentUid && v.classCloudId ? `${v.parentUid}_${v.classCloudId}` : d.id;
  if (!etkinCiftler.has(cift)) sahipsiz.push(d);
}

const sinifBasina = new Map();
for (const d of sahipsiz) {
  const sinif = d.data().classCloudId || '(sınıf alanı yok)';
  sinifBasina.set(sinif, (sinifBasina.get(sinif) ?? 0) + 1);
}

console.log(`bag: ${baglar.length} (etkin cift ${etkinCiftler.size})`);
console.log(`erisim: ${erisimler.length}`);
console.log(`sahipsiz erisim: ${sahipsiz.length}`);
for (const [sinif, n] of [...sinifBasina].sort()) console.log(`  ${sinif}: ${n}`);

if (!uygula) {
  console.log('Yalnız sayıldı. Silmek için --uygula ekleyin.');
  process.exit(0);
}

// Silmeden hemen önce her biri yeniden denetlenir (bu arada bağ kurulmuş olabilir).
const silinecek = [];
for (const d of sahipsiz) {
  const v = d.data();
  if (v.parentUid && v.classCloudId) {
    const s = await db.collection('parent_links')
      .where('parentUid', '==', v.parentUid)
      .where('classCloudId', '==', v.classCloudId)
      .get();
    if (s.docs.some((b) => etkin(b.data()))) continue;
  }
  silinecek.push(d);
}
for (let i = 0; i < silinecek.length; i += TOPLU) {
  const toplu = db.batch();
  for (const d of silinecek.slice(i, i + TOPLU)) toplu.delete(d.ref);
  await toplu.commit();
}
await db.collection('audit_logs').add({
  tur: 'sahipsiz_erisim_temizligi',
  adet: silinecek.length,
  siniflar: Object.fromEntries(sinifBasina),
  olusturmaZamani: FieldValue.serverTimestamp(),
});
console.log(`silindi: ${silinecek.length}`);
