# SCI = ((E x I) + M) / R, par commande traitée, sur le mois type (50 000 commandes).
# Méthode simplifiée inspirée de Cloud Carbon Footprint (CCF, cloudcarbonfootprint.org/docs/methodology).
I = 58.9            # gCO2e/kWh : France, RTE éCO2mix (taux_co2), moyenne 96 mesures du 2026-12-03 15:15 au 2026-12-04 15:00 UTC
PUE = 1.135         # PUE AWS retenu par CCF
W_MIN, W_MAX = 0.74, 3.5   # W par vCPU, moyenne AWS selon CCF (inactif / pleine charge)
W_GB = 0.392        # W par Go de mémoire (CCF)
M_VCPU_H = 1000e3 / (48 * 4 * 8760)   # gCO2e/vCPU-h : 1 000 kgCO2e par serveur (base CCF), 48 vCPU, amorti 4 ans
R = 50000           # commandes traitées par mois
def w(u): return W_MIN + u * (W_MAX - W_MIN)
# (nom, vCPU, Go, heures/mois, taux d'utilisation CPU)
LAMBDA_GBS = 2621 + 542                    # Go-s du mois (512 Mo, partie A)
l_vcpu_h = LAMBDA_GBS * 1024 / 1769 / 3600 # Lambda : 1 vCPU par 1 769 Mo alloués
l_gb_h = LAMBDA_GBS / 3600
cas = {
 'toujours-allumee': [('3 x c7g.xlarge', 4*3, 8*3, 720, .10), ('RDS 2 x db.m7g.xlarge', 4*2, 16*2, 720, .10), ('ticketpdf t4g.medium', 2, 4, 720, .10)],
 'flashticket':      [('Lambda (équivalent)', l_vcpu_h, l_gb_h, 1, .50), ('ticketpdf t4g.medium', 2, 4, 720, .10), ('dev t4g.medium', 2, 4, 720, .10)],
 'flashticket + leviers': [('Lambda (équivalent)', l_vcpu_h, l_gb_h, 1, .50), ('ticketpdf t4g.medium', 2, 4, 720, .10), ('dev t4g.medium (heures ouvrées)', 2, 4, 220, .10)],
}
print(f"I = {I} gCO2e/kWh, PUE = {PUE}, M = {M_VCPU_H:.3f} gCO2e/vCPU-h, R = {R} commandes\n")
for nom, lignes in cas.items():
    E = sum((v * w(u) + g * W_GB) * h for _, v, g, h, u in lignes) * PUE / 1000   # kWh
    M = sum(v * h * M_VCPU_H for _, v, g, h, u in lignes)                            # gCO2e
    sci = (E * I + M) / R
    print(f"{nom:22} E = {E:7.2f} kWh  ExI = {E*I/1000:6.2f} kgCO2e  M = {M/1000:6.2f} kgCO2e  SCI = {sci:.3f} gCO2e/commande")
