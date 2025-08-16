import * as admin from 'firebase-admin';
import { onDocumentCreated, onDocumentDeleted } from 'firebase-functions/v2/firestore';
import { setGlobalOptions } from 'firebase-functions/v2/options';

admin.initializeApp();
setGlobalOptions({ region: 'us-central1', memory: '256MiB', concurrency: 80 });

const db = admin.firestore();
const FieldValue = admin.firestore.FieldValue;

type InvTx = { productId: string; locationId?: string; qty: number; };
type ResTx = { productId: string; locationId?: string; qty: number; userId?: string };

async function updateStockAndProduct(productId: string, loc: string, deltaOnHand: number, deltaReserved: number) {
  const stockRef = db.collection('stock').doc(`${productId}_${loc}`);
  await db.runTransaction(async (t) => {
    const snap = await t.get(stockRef);
    const data = snap.exists ? snap.data()! : {};
    const prevOnHand = Number(data.onHand ?? 0);
    const prevReserved = Number(data.reserved ?? 0);

    const onHand = prevOnHand + deltaOnHand;
    const reserved = Math.max(0, prevReserved + deltaReserved);
    const available = Math.max(0, onHand - reserved);

    t.set(
      stockRef,
      { productId, locationId: loc, onHand, reserved, available, updatedAt: FieldValue.serverTimestamp() },
      { merge: true }
    );
    t.set(
      db.collection('products').doc(productId),
      { available },
      { merge: true }
    );
  });
}

// === Inventory transactions (physical stock in/out) ===
export const onInventoryTxnCreate = onDocumentCreated('inventory_transactions/{txId}', async (event) => {
  const tx = event.data?.data() as InvTx | undefined;
  if (!tx || typeof tx.qty !== 'number' || !tx.productId) return;
  const loc = tx.locationId || 'default';
  await updateStockAndProduct(tx.productId, loc, tx.qty, 0);
});

export const onInventoryTxnDelete = onDocumentDeleted('inventory_transactions/{txId}', async (event) => {
  const tx = event.data?.data() as InvTx | undefined;
  if (!tx || typeof tx.qty !== 'number' || !tx.productId) return;
  const loc = tx.locationId || 'default';
  await updateStockAndProduct(tx.productId, loc, -tx.qty, 0);
});

// === Reservation transactions (hold/release available stock) ===
// Create with positive qty to reserve; negative qty to release (UI provides both)
export const onReservationTxnCreate = onDocumentCreated('reservation_transactions/{resId}', async (event) => {
  const tx = event.data?.data() as ResTx | undefined;
  if (!tx || typeof tx.qty !== 'number' || !tx.productId) return;
  const loc = tx.locationId || 'default';
  await updateStockAndProduct(tx.productId, loc, 0, tx.qty);
});

export const onReservationTxnDelete = onDocumentDeleted('reservation_transactions/{resId}', async (event) => {
  const tx = event.data?.data() as ResTx | undefined;
  if (!tx || typeof tx.qty !== 'number' || !tx.productId) return;
  const loc = tx.locationId || 'default';
  await updateStockAndProduct(tx.productId, loc, 0, -tx.qty);
});
