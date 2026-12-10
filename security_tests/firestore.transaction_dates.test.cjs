const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {initializeTestEnvironment, assertFails} = require('@firebase/rules-unit-testing');
const {doc, setDoc, getDoc, writeBatch, serverTimestamp, Timestamp} = require('firebase/firestore');

test('Transaction V3 retains timestamp and wallet invariants', async t => {
 const env = await initializeTestEnvironment({projectId:'demo-expense-manager-tnut',firestore:{host:'127.0.0.1',port:8085,rules:fs.readFileSync(path.join(__dirname,'..','firestore.rules'),'utf8')}});
 const uid='dates-'+process.pid+'-'+Date.now();
 const db=env.authenticatedContext(uid).firestore();
 const w=doc(db,`users/${uid}/wallets/w`);
 const tr=id=>doc(db,`users/${uid}/transactions/${id}`);
 const old=Timestamp.fromDate(new Date('2025-12-31T00:00:00Z'));
 const older=Timestamp.fromDate(new Date('2024-01-01T00:00:00Z'));
 const newer=Timestamp.fromDate(new Date('2026-01-01T00:00:00Z'));
 const future=Timestamp.fromMillis(Date.now()+86400000*365);
 async function create(id,fields,balance){
  const b=writeBatch(db); b.set(tr(id),{walletId:'w',type:'expense',amount:1000,category:'Khác',note:'',createdAt:serverTimestamp(),...fields});
  b.update(w,{balance,lastTransactionId:id,updatedAt:serverTimestamp()}); return b.commit();
 }
 async function edit(fields,balance=99000){const b=writeBatch(db); b.update(tr('a'),fields);b.update(w,{balance,lastTransactionId:'a',updatedAt:serverTimestamp()});return b.commit();}
 try{
  await setDoc(w,{name:'Test',type:'cash',initialBalance:100000,balance:100000,currency:'VND',createdAt:serverTimestamp()});
  await t.test('backdated expense uses server createdAt and correct balance',async()=>{await create('a',{occurredAt:old,receiptDate:older},99000);const d=(await getDoc(tr('a'))).data();assert.ok(d.createdAt.toMillis()>old.toMillis());assert.ok(d.occurredAt.isEqual(old));assert.ok(d.receiptDate.isEqual(older));assert.equal((await getDoc(w)).data().balance,99000);});
  await t.test('edit date only retains current balance and creation time',async()=>{const before=(await getDoc(tr('a'))).data();await edit({occurredAt:newer});const after=(await getDoc(tr('a'))).data();assert.ok(after.createdAt.isEqual(before.createdAt));assert.ok(after.occurredAt.isEqual(newer));assert.equal((await getDoc(w)).data().balance,99000);});
  await t.test('reject future or malformed date and fake createdAt',async()=>{await assertFails(create('b',{occurredAt:future},98000));await assertFails(create('c',{occurredAt:'2025-01-01'},98000));await assertFails(create('d',{createdAt:old},98000));await assertFails(edit({occurredAt:future}));await assertFails(edit({createdAt:older}));await assertFails(edit({receiptDate:old}));});
  await t.test('legacy write remains allowed',async()=>{await create('legacy',{},98000);assert.equal((await getDoc(tr('legacy'))).data().occurredAt,undefined);});
 }finally{await env.cleanup();}
});
