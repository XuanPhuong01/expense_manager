const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {initializeTestEnvironment, assertFails} = require('@firebase/rules-unit-testing');
const {doc, collection, setDoc, getDoc, getDocs, runTransaction, serverTimestamp, writeBatch} = require('firebase/firestore');

// Exercises the same write shape and retry invariant as the Dart service.
// This is a rules/emulator integration test, not execution of Flutter code.
test('OCR V6 sequential saves and retry preserve the old rules', async t => {
  const env = await initializeTestEnvironment({projectId:'demo-expense-manager-tnut',firestore:{host:'127.0.0.1',port:8085,rules:fs.readFileSync(path.join(__dirname,'..','firestore.rules'),'utf8')}});
  const uid = 'ocr-batch-' + process.pid + '-' + Date.now();
  const db = env.authenticatedContext(uid).firestore();
  const w = id => doc(db, `users/${uid}/wallets/${id}`);
  const tr = id => doc(db, `users/${uid}/transactions/${id}`);
  const txnData = (walletId,amount,category='Ăn uống') => ({walletId,type:'expense',amount,category,note:'Hóa đơn',createdAt:serverTimestamp()});
  const balance = async id => (await getDoc(w(id))).data().balance;
  const count = async () => (await getDocs(collection(db, `users/${uid}/transactions`))).size;
  async function save(id,walletId,amount,category='Ăn uống') {
    return runTransaction(db, async tx => {
      const old = await tx.get(tr(id));
      if (old.exists()) {
        const d = old.data();
        if(d.walletId!==walletId || d.amount!==amount || d.category!==category || d.type!=='expense' || d.note!=='Hóa đơn') throw Error('different record');
        return;
      }
      const d = (await tx.get(w(walletId))).data();
      if(!d || d.archived || d.balance<amount) throw Error('invalid wallet or funds');
      tx.set(tr(id),txnData(walletId,amount,category));
      tx.update(w(walletId),{balance:d.balance-amount,lastTransactionId:id,updatedAt:serverTimestamp()});
    });
  }
  try {
    for(const [id,n] of [['cash',500000],['bank',100000]]) await setDoc(w(id),{name:'Test',type:'cash',initialBalance:n,balance:n,currency:'VND',createdAt:serverTimestamp()});
    await t.test('two sequential receipts on the same wallet', async()=>{
      await save('r1','cash',180000); await save('r2','cash',117000);
      assert.equal(await balance('cash'),203000); assert.equal(await count(),2);
    });
    await t.test('retry existing ID does not debit twice; mismatched payload is rejected',async()=>{
      await save('r1','cash',180000); await assert.rejects(save('r1','cash',180001));
      assert.equal(await balance('cash'),203000); assert.equal(await count(),2);
    });
    await t.test('insufficient funds leaves no third record; resume on another valid receipt',async()=>{
      await assert.rejects(save('bad','bank',100001)); assert.equal((await getDoc(tr('bad'))).exists(),false);
      await save('r3','bank',80000,'Di chuyển');
      assert.equal(await balance('bank'),20000); assert.equal(await count(),3);
    });
    await t.test('old rules reject combined two-record debit with only one lastTransactionId',async()=>{
      const b=writeBatch(db); b.set(tr('bad1'),txnData('cash',1000)); b.set(tr('bad2'),txnData('cash',2000));
      b.update(w('cash'),{balance:200000,lastTransactionId:'bad2',updatedAt:serverTimestamp()});
      await assertFails(b.commit()); assert.equal(await count(),3); assert.equal(await balance('cash'),203000);
    });
  } finally { await env.cleanup(); }
});
