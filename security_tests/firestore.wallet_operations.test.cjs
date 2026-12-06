const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, collection, setDoc, updateDoc, deleteDoc, getDoc, getDocs, serverTimestamp, writeBatch } = require('firebase/firestore');

test('Wallet V3 operations: atomicity, ownership, archive and ledger integrity', async (t) => {
  const env = await initializeTestEnvironment({projectId:'demo-expense-manager-tnut', firestore:{host:'127.0.0.1',port:8085,rules:fs.readFileSync(path.join(__dirname,'..','firestore.rules'),'utf8')}});
  const db = env.authenticatedContext('alice').firestore();
  const bob = env.authenticatedContext('bob').firestore();
  const w = (id, client=db) => doc(client, 'users/alice/wallets/'+id);
  const op = (id, client=db) => doc(client, 'users/alice/walletOperations/'+id);
  const txn = id => doc(db, 'users/alice/transactions/'+id);
  const walletData = balance => ({name:'Ví test',type:'bank',initialBalance:balance,balance,currency:'VND',createdAt:serverTimestamp()});
  const transfer = (fromId,toId,amount,beforeFrom,beforeTo) => ({kind:'transfer',fromId,toId,walletIds:[fromId,toId],amount,beforeFrom,afterFrom:beforeFrom-amount,beforeTo,afterTo:beforeTo+amount,note:'Test',createdAt:serverTimestamp()});
  const adjust = (fromId,beforeFrom,afterFrom) => ({kind:'adjustment',fromId,toId:'',walletIds:[fromId],amount:afterFrom-beforeFrom,beforeFrom,afterFrom,beforeTo:0,afterTo:0,note:'Đối chiếu',createdAt:serverTimestamp()});
  const change = (b,id,operationId,balance,client=db) => b.update(w(id,client),{balance,lastOperationId:operationId,updatedAt:serverTimestamp()});
  function batchOp(id,data,{client=db,skipTo=false,sourceBalance=data.afterFrom}={}) {
    const b=writeBatch(client); b.set(op(id,client),data); change(b,data.fromId,id,sourceBalance,client);
    if(data.kind==='transfer'&&!skipTo) change(b,data.toId,id,data.afterTo,client);
    return b;
  }
  const balance = async id => (await getDoc(w(id))).data().balance;
  const makeTx = (id,walletId,type,amount,after) => {
    const b=writeBatch(db);
    b.set(txn(id),{walletId,type,amount,category:'Khác',note:'Test',createdAt:serverTimestamp()});
    b.update(w(walletId),{balance:after,lastTransactionId:id,updatedAt:serverTimestamp()});
    return b;
  };
  try {
    await env.clearFirestore();
    for(const [id,n] of [['source',1000],['target',0],['zero',0],['history',100]]) await assertSucceeds(setDoc(w(id),walletData(n)));
    await t.test('valid transfer changes both wallets and no income/expense documents', async()=>{
      await assertSucceeds(batchOp('transfer1',transfer('source','target',300,1000,0)).commit());
      assert.equal(await balance('source'),700); assert.equal(await balance('target'),300);
      assert.equal((await getDocs(collection(db,'users/alice/transactions'))).size,0);
      assert.equal((await getDoc(op('transfer1'))).data().amount,300);
    });
    await t.test('reject transfer with missing destination update', async()=>{
      await assertFails(batchOp('partial',transfer('source','target',100,700,300),{skipTo:true}).commit());
      assert.equal(await balance('source'),700); assert.equal(await balance('target'),300);
    });
    await t.test('reject incorrect balances and stale snapshots', async()=>{
      await assertFails(batchOp('wrong',transfer('source','target',100,700,300),{sourceBalance:601}).commit());
      await assertFails(batchOp('stale',transfer('source','target',100,1000,300)).commit());
    });
    await t.test('reject insufficient, zero, negative and same-wallet transfers',async()=>{
      for(const [id,d] of [['insufficient',transfer('source','target',701,700,300)],['zero-transfer',transfer('source','target',0,700,300)],['negative',transfer('source','target',-1,700,300)],['same',transfer('source','source',100,700,700)]]) await assertFails(batchOp(id,d).commit());
    });
    await t.test('reject operation-only create and wallet-only balance update', async()=>{
      await assertFails(setDoc(op('standalone'),adjust('source',700,800)));
      await assertFails(updateDoc(w('source'),{balance:800,lastOperationId:'standalone',updatedAt:serverTimestamp()}));
    });
    await t.test('valid positive and negative adjustment, no income/expense documents',async()=>{
      await assertSucceeds(batchOp('adjust1',adjust('source',700,800)).commit());
      await assertSucceeds(batchOp('adjust2',adjust('source',800,750)).commit());
      assert.equal(await balance('source'),750);
      assert.equal((await getDocs(collection(db,'users/alice/transactions'))).size,0);
    });
    await t.test('reject adjustment without reason, negative target, false delta and no-op', async()=>{
      await assertFails(batchOp('no-reason',{...adjust('source',750,800),note:''}).commit());
      await assertFails(batchOp('negative-target',adjust('source',750,-1)).commit());
      await assertFails(batchOp('wrong-delta',{...adjust('source',750,800),amount:999}).commit());
      await assertFails(batchOp('noop',adjust('source',750,750)).commit());
    });
    await t.test('operations immutable, cannot replay old record',async()=>{
      await assertFails(updateDoc(op('transfer1'),{note:'rewritten'}));
      await assertFails(deleteDoc(op('transfer1')));
      await assertFails(batchOp('transfer1',transfer('source','target',100,750,300)).commit());
      await assertFails(updateDoc(w('source'),{balance:700,lastOperationId:'transfer1',updatedAt:serverTimestamp()}));
    });
    await t.test('other user cannot read, adjust or transfer Alice wallets',async()=>{
      await assertFails(getDoc(op('transfer1',bob)));
      await assertFails(batchOp('cross',adjust('source',750,800),{client:bob}).commit());
      await assertFails(updateDoc(w('zero',bob),{archived:true,updatedAt:serverTimestamp()}));
    });
    await t.test('archive zero-balance wallet; deny archive with funds and hard delete',async()=>{
      await assertSucceeds(updateDoc(w('zero'),{archived:true,updatedAt:serverTimestamp()}));
      assert.equal((await getDoc(w('zero'))).data().archived,true);
      await assertFails(updateDoc(w('source'),{archived:true,updatedAt:serverTimestamp()}));
      await assertFails(deleteDoc(w('zero')));
    });
    await t.test('archived wallet cannot receive transactions, transfers or adjustments',async()=>{
      await assertFails(makeTx('archive-income','zero','income',100,100).commit());
      await assertFails(batchOp('archive-transfer',transfer('source','zero',100,750,0)).commit());
      await assertFails(batchOp('archive-adjust',adjust('zero',0,100)).commit());
    });
    await t.test('restore wallet then allow normal transaction',async()=>{
      await assertSucceeds(updateDoc(w('zero'),{archived:false,updatedAt:serverTimestamp()}));
      await assertSucceeds(makeTx('restored-income','zero','income',100,100).commit());
      assert.equal(await balance('zero'),100);
    });
    await t.test('archived historical wallet keeps old transaction but denies edit/delete until restored',async()=>{
      await assertSucceeds(makeTx('history-tx','history','expense',100,0).commit());
      await assertSucceeds(updateDoc(w('history'),{archived:true,updatedAt:serverTimestamp()}));
      assert.equal((await getDoc(txn('history-tx'))).data().amount,100);
      const e=writeBatch(db); e.update(txn('history-tx'),{amount:50}); e.update(w('history'),{balance:50,lastTransactionId:'history-tx',updatedAt:serverTimestamp()});
      await assertFails(e.commit());
      const d=writeBatch(db); d.delete(txn('history-tx')); d.update(w('history'),{balance:100,lastTransactionId:'history-tx',updatedAt:serverTimestamp()});
      await assertFails(d.commit());
      await assertSucceeds(updateDoc(w('history'),{archived:false,updatedAt:serverTimestamp()}));
      const d2=writeBatch(db); d2.delete(txn('history-tx')); d2.update(w('history'),{balance:100,lastTransactionId:'history-tx',updatedAt:serverTimestamp()});
      await assertSucceeds(d2.commit());
    });
    await t.test('cannot combine wallet operation and ordinary transaction on same wallet',async()=>{
      await assertSucceeds(makeTx('source-tx','source','income',100,850).commit());
      const b=batchOp('mixed',adjust('source',850,900)); b.update(txn('source-tx'),{amount:150});
      await assertFails(b.commit());
      assert.equal(await balance('source'),850);
    });
    await t.test('ordinary transaction still works after adjustment',async()=>{
      await assertSucceeds(makeTx('after-adjust','source','expense',50,800).commit());
      assert.equal(await balance('source'),800);
    });
    await t.test('reverse transfer preserves both wallets and original record', async()=>{
      await assertSucceeds(setDoc(w('reverseA'),walletData(1000)));
      await assertSucceeds(setDoc(w('reverseB'),walletData(0)));
      await assertSucceeds(batchOp('forwardA',transfer('reverseA','reverseB',300,1000,0)).commit());
      const count=(await getDocs(collection(db,'users/alice/transactions'))).size;
      await assertSucceeds(batchOp('undo_forwardA',{...transfer('reverseB','reverseA',300,300,700),note:'Hoàn tác bản ghi forwardA'}).commit());
      assert.equal(await balance('reverseA'),1000); assert.equal(await balance('reverseB'),0);
      assert.equal((await getDoc(op('forwardA'))).data().amount,300);
      assert.equal((await getDoc(op('undo_forwardA'))).data().fromId,'reverseB');
      assert.equal((await getDocs(collection(db,'users/alice/transactions'))).size,count);
    });
    await t.test('same reversal document cannot be overwritten or replayed',async()=>{
      await assertFails(updateDoc(op('undo_forwardA'),{note:'changed'}));
      await assertFails(batchOp('undo_forwardA',transfer('reverseA','reverseB',100,1000,0)).commit());
      assert.equal(await balance('reverseA'),1000); assert.equal(await balance('reverseB'),0);
    });
    await t.test('reverse adjustment restores balance without deleting original',async()=>{
      await assertSucceeds(batchOp('forwardAdjustment',adjust('reverseB',0,200)).commit());
      const count=(await getDocs(collection(db,'users/alice/transactions'))).size;
      await assertSucceeds(batchOp('undo_forwardAdjustment',{...adjust('reverseB',200,0),note:'Hoàn tác bản ghi forwardAdjustment'}).commit());
      assert.equal(await balance('reverseB'),0);
      assert.equal((await getDoc(op('forwardAdjustment'))).data().amount,200);
      assert.equal((await getDoc(op('undo_forwardAdjustment'))).data().amount,-200);
      assert.equal((await getDocs(collection(db,'users/alice/transactions'))).size,count);
    });
    await t.test('partial or stale reverse transfer is rejected',async()=>{
      await assertSucceeds(batchOp('forwardB',transfer('reverseA','reverseB',300,1000,0)).commit());
      await assertFails(batchOp('undo_forwardB',transfer('reverseB','reverseA',300,300,700),{skipTo:true}).commit());
      await assertSucceeds(makeTx('later-expense','reverseB','expense',50,250).commit());
      await assertFails(batchOp('undo_forwardB',transfer('reverseB','reverseA',300,300,700)).commit());
      assert.equal(await balance('reverseA'),700); assert.equal(await balance('reverseB'),250);
    });
  } finally { await env.cleanup(); }
});
