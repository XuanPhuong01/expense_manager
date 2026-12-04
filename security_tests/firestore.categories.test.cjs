const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, setDoc, updateDoc, getDoc, deleteDoc, serverTimestamp, writeBatch } = require('firebase/firestore');

test('Category V1: owner, stable reference and wallet integrity', async (t) => {
  const env = await initializeTestEnvironment({projectId:'demo-expense-manager-tnut',firestore:{host:'127.0.0.1',port:8085,rules:fs.readFileSync(path.join(__dirname,'..','firestore.rules'),'utf8')}});
  const id = 'cat_ABCDEFGHIJKLMNOPQRST';
  const incomeId = 'cat_abcdefghijklmnopqrst';
  const absent = 'cat_00000000000000000000';
  const base = 'users/alice/';
  const alice = env.authenticatedContext('alice').firestore();
  const bob = env.authenticatedContext('bob').firestore();
  const ref = doc(alice,base+'categories/'+id);
  const wallet = doc(alice,base+'wallets/w1');
  const tx = doc(alice,base+'transactions/t1');
  const budget = (key) => doc(alice,base+'budgets/2026-12_'+key);
  const category = (name,type='expense') => ({name,type,icon:'heart',archived:false,updatedAt:serverTimestamp()});
  const limit = (key) => ({month:'2026-12',categoryKey:key,limit:500000,updatedAt:serverTimestamp()});
  async function addExpense(ref, category, balance) {
    const batch = writeBatch(alice);
    batch.set(ref,{walletId:'w1',type:'expense',amount:150000,category,note:'Test',createdAt:serverTimestamp()});
    batch.update(wallet,{balance,lastTransactionId:ref.id,updatedAt:serverTimestamp()});
    return batch.commit();
  }
  try {
    await env.clearFirestore();
    await t.test('owner creates both types; invalid fields denied', async()=>{
      await assertSucceeds(setDoc(ref,category('Phóng sinh')));
      await assertSucceeds(setDoc(doc(alice,base+'categories/'+incomeId),category('Gia sư','income')));
      await assertFails(setDoc(doc(alice,base+'categories/'+absent),{...category('Sai'),icon:'not-allowed'}));
      await assertFails(updateDoc(ref,{type:'income',updatedAt:serverTimestamp()}));
    });
    await t.test('cross-account read and update denied',async()=>{
      const other=doc(bob,base+'categories/'+id);
      await assertFails(getDoc(other));
      await assertFails(updateDoc(other,{name:'Sai',updatedAt:serverTimestamp()}));
    });
    await t.test('budget allows own expense category; denies income and missing category',async()=>{
      await assertSucceeds(setDoc(budget(id),limit(id)));
      await assertFails(setDoc(budget(incomeId),limit(incomeId)));
      await assertFails(setDoc(budget(absent),limit(absent)));
      await assertSucceeds(setDoc(budget('food'),limit('food')));
    });
    await t.test('transaction with category still enforces correct wallet delta',async()=>{
      await assertSucceeds(setDoc(wallet,{name:'Ví test',type:'cash',initialBalance:1000000,balance:1000000,currency:'VND',createdAt:serverTimestamp()}));
      await assertFails(addExpense(tx,id,999999));
      await assertSucceeds(addExpense(tx,id,850000));
      await assertFails(addExpense(doc(alice,base+'transactions/t2'),absent,700000));
      await assertFails(addExpense(doc(alice,base+'transactions/t3'),incomeId,700000));
    });
    await t.test('rename and archive keep budget, transaction and balance; delete denied',async()=>{
      await assertSucceeds(updateDoc(ref,{name:'Thiện nguyện',updatedAt:serverTimestamp()}));
      await assertSucceeds(updateDoc(ref,{archived:true,updatedAt:serverTimestamp()}));
      await assertFails(deleteDoc(ref));
      assert.equal((await getDoc(tx)).data().category,id);
      assert.equal((await getDoc(budget(id))).data().limit,500000);
      assert.equal((await getDoc(wallet)).data().balance,850000);
    });
  } finally {await env.cleanup();}
});
