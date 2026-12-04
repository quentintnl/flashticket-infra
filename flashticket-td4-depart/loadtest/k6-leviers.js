// Partie C : charge courte pour vérifier qu'un levier appliqué ne casse pas les SLO du jour 3.
// Usage : k6 run -e URL=<Function URL create-order> loadtest/k6-leviers.js
// Lancé par scripts/verif-leviers.sh. Durée réglable : -e DUREE=3m (défaut).
// Seuils = SLO du jour 3 : 95 % des créations en moins de 500 ms, disponibilité 99,9 %.
// k6 sort en erreur (code 99) si un seuil est franchi.
import http from "k6/http";
import { check } from "k6";

export const options = {
  scenarios: {
    // Chauffe : un terraform apply qui modifie une fonction (mémoire, variables) fait jeter
    // à LocalStack ses environnements chauds. Sans montée progressive, les démarrages à froid
    // simultanés saturent Docker (vu à J-3 : 56 conteneurs, 60 % d'erreurs). Non mesurée.
    chauffe: {
      executor: "ramping-arrival-rate",
      startRate: 1,
      timeUnit: "1s",
      stages: [{ target: 10, duration: "30s" }],
      preAllocatedVUs: 10,
      maxVUs: 20,
    },
    leviers: {
      executor: "constant-arrival-rate",
      startTime: "30s",
      rate: 10,
      timeUnit: "1s",
      duration: __ENV.DUREE || "3m",
      preAllocatedVUs: 20,
      maxVUs: 100,
    },
  },
  // Seuils évalués sur la phase de mesure uniquement.
  thresholds: {
    "http_req_duration{scenario:leviers}": ["p(95)<500"],
    "http_req_failed{scenario:leviers}": ["rate<0.001"],
  },
};

export default function () {
  const res = http.post(
    __ENV.URL,
    JSON.stringify({ eventId: "leviers", seats: 1, email: "leviers@example.com" }),
    { headers: { "content-type": "application/json", "Idempotency-Key": `lv-${__VU}-${__ITER}-${Date.now()}` } },
  );
  check(res, { "commande acceptée (2xx)": (r) => r.status >= 200 && r.status < 300 });
}
