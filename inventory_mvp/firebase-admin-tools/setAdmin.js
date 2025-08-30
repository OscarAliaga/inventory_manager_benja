const admin = require("firebase-admin");

// Inicializar con tu service account
admin.initializeApp({
  credential: admin.credential.cert(require("./serviceAccountKey.json")),
});

async function setAdmin(uid) {
  await admin.auth().setCustomUserClaims(uid, { role: "admin" });
  console.log(`✅ Admin role set for ${uid}`);
  process.exit(0);
}

// Reemplaza con el UID real de tu usuario
setAdmin("q0sRgFedEPeE2niIhOMHVa3FfuY2");
