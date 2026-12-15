#!/usr/bin/env python3
"""Stima mensile dei costi del "piccolo sito" su PSN Secure Public Cloud Azure.

Confronta due fonti ufficiali, entrambe IVA esclusa:
  * AZURE  - Azure Retail Prices API (https://prices.azure.com/api/retail/prices),
             EUR, region italynorth, prezzi Consumption, interrogata il 15/12/2026.
  * PSN    - Listino Polo Strategico Nazionale v31_08_2026, foglio "Listino_SPC_Azure"
             https://www.polostrategiconazionale.it/app/uploads/2026/09/Listino-Polo-Strategico-Nazionale_v31_08_2026.xlsx
             (il manuale SPC Azure, cap. 2.2 e 4, rimanda a questo listino).

Uso:  python3 docs/costi/calcolo_costi.py            -> tabella Markdown
      python3 docs/costi/calcolo_costi.py --csv      -> CSV
"""
import sys

HOURS = 730  # ore medie in un mese

# Ipotesi di traffico del piccolo sito (modificabili)
FW_DATA_GB = 100       # traffico ispezionato dal firewall al mese
SECURITY_LOG_GB = 15   # log firewall + WAF + syslog verso Sentinel
EGRESS_GB = 50         # traffico in uscita verso Internet
BACKUP_GB = 50         # backup in cloud (Commvault cloud library)
SOVEREIGN_GB = 50      # copia sovrana nel DC PSN
APPGW_CU = 1           # capacity unit medie App Gateway

# (componente, gruppo, quantità descritta, costo Azure, costo PSN, nota)
# None = prezzo non disponibile in quella fonte.
ROWS = [
    # ------------------------------------------------ HUB (Connectivity)
    ("Azure Firewall Premium - deployment", "HUB", f"{HOURS} h",
     1.5952 * HOURS,                 # Azure: Premium Deployment 1,5952 €/h
     16.13433576 / 10 * HOURS,       # PSN: "Public Cloud Security & Backup - Firewall - Deployment" 16,134 €/10 h
     "Le Capacity Unit Premium (nuovo meter 2026) sono escluse: dipendono dal carico"),
    ("Azure Firewall - dati elaborati", "HUB", f"{FW_DATA_GB} GB",
     0.0146 * FW_DATA_GB,            # Azure: Premium Data Processed 0,0146 €/GB
     15.10905486 / 1000 * FW_DATA_GB,  # PSN: "...Firewall - Data managed" 15,109 €/TB
     ""),
    ("Application Gateway WAF_v2 - fisso", "HUB", f"{HOURS} h",
     0.4266 * HOURS,                 # Azure: WAF v2 Standard Fixed Cost 0,4266 €/h
     47.26331036 / 100 * HOURS,      # PSN: Az App GW WAF v2-Std Fixed Cost 47,263 €/100 h
     ""),
    ("Application Gateway WAF_v2 - capacity unit", "HUB", f"{APPGW_CU} CU x {HOURS} h",
     0.0131 * APPGW_CU * HOURS,      # Azure: WAF v2 Capacity Units 0,0131 €/CU-h
     14.54587719 / 1000 * APPGW_CU * HOURS,  # PSN: 14,546 €/1000 CU-h
     ""),
    ("Azure Bastion Standard", "HUB", f"{HOURS} h",
     0.2643 * HOURS,                 # Azure: Standard Gateway 0,2643 €/h
     26.42152519 / 100 * HOURS,      # PSN: Az Bastion-Std GW 26,422 €/100 h
     "SKU Standard necessario per il tunneling usato da Ansible"),
    ("DNS Private Resolver (inbound + outbound)", "HUB", "2 endpoint",
     None,                           # Azure: non esposto dall'API retail per italynorth
     181.97537371 * 2,               # PSN: 181,975 € per endpoint
     "Prezzo Azure non disponibile via API: nel totale si usa il valore PSN"),
    ("IP pubblici statici Standard", "HUB", f"3 x {HOURS} h",
     0.0046 * 3 * HOURS,             # Azure: Standard IPv4 Static Public IP 0,0046 €/h
     0.91144833 / 200 * 3 * HOURS,   # PSN: 0,911 €/200 h
     "Firewall, App Gateway, Bastion"),
    ("Zone DNS private", "HUB", "2 zone",
     0.4558 * 2,                     # Azure: Private Zone 0,4558 €/zona (prime 25)
     0.91144833,                     # PSN: Az DNS-Private Zone-2 0,911 € (2 zone)
     ""),
    # ------------------------------------------------ Management
    ("Managed HSM Standard B1", "Management", f"{HOURS} h",
     2.9169 * HOURS,                 # Azure: Key Vault HSM Pool Standard B1 2,9169 €/h
     29.14539376 / 10 * HOURS,       # PSN: Az Key Vault HSM Pool-Std B1 29,145 €/10 h
     "Chiavi BYOK Thales; può essere condiviso tra più workload della PA"),
    ("Microsoft Sentinel pay-as-you-go", "Management", f"{SECURITY_LOG_GB} GB",
     5.0955 * SECURITY_LOG_GB,       # Azure: Sentinel Pay-as-you-go Analysis 5,0955 €/GB
     55.94086619 / 10 * SECURITY_LOG_GB,  # PSN: Sentinel - Pay-as-you-go Analysis 55,941 €/10 GB
     "Prezzo unificato (include l'ingestione Log Analytics); 90 gg di retention inclusi"),
    ("Storage backup (cloud library, Cool LRS)", "Management", f"{BACKUP_GB} GB",
     0.0091 * BACKUP_GB,             # Azure: Blob Cool LRS Data Stored 0,0091 €/GB
     10.61261103 / 1000 * BACKUP_GB,   # PSN: Tiered Blk Blob Cool LRS 10,613 €/TB
     "Licenze Commvault non presenti come voce separata nel listino"),
    ("Backup sovrano nel DC PSN", "Management", f"{SOVEREIGN_GB} GB",
     None,                           # servizio esclusivo PSN
     2.186952174 / 100 * SOVEREIGN_GB,  # PSN: Cloud Backup - Storage occupato 2,187 €/100 GB
     "Servizio solo PSN: escluso dal totale Azure"),
    # ------------------------------------------------ Workload (Spoke PA)
    ("VM web B2s (Linux)", "Workload", f"{HOURS} h",
     0.0438 * HOURS,                 # Azure: B2s 0,0438 €/h
     48.52676632 / 1000 * HOURS,     # PSN: Az VM BS Srs-B2s 48,527 €/1000 h
     ""),
    ("Disco OS Premium SSD P6 (64 GB)", "Workload", "1 disco",
     10.234,                         # Azure: P6 LRS Disk 10,234 €/mese
     10.21450716,                    # PSN: Az Prem SSD Mngd Dsks-P6 LRS 10,215 €/mese
     ""),
    ("Traffico in uscita Internet", "Workload", f"{EGRESS_GB} GB",
     0.0,                            # Azure: primi 100 GB/mese gratuiti
     72.86348441 / 1000 * EGRESS_GB,   # PSN: Internet-Std DT Out Z1 72,863 €/TB
     "Su Azure i primi 100 GB/mese sono gratuiti"),
]

PREMIUM_SUPPORT = 0.0964  # PSN "Premium Support" - unità "Consumption" (presumibilmente 9,64%)


def fmt(v):
    if v is None:
        return "n.d."
    return f"{v:,.2f}".replace(",", "X").replace(".", ",").replace("X", ".")


def delta(a, p):
    if a in (None, 0) or p is None:
        return ""
    d = (p - a) / a * 100
    return "≈0%" if abs(d) < 0.05 else f"{d:+.1f}%".replace(".", ",")


def totals():
    by_group = {}
    tot_a = tot_p = 0.0
    for name, group, qty, a, p, note in ROWS:
        # Riga senza prezzo Azure: si usa il PSN, tranne i servizi esclusivi PSN.
        a_eff = a if a is not None else (p if "solo PSN" not in note else 0.0)
        g = by_group.setdefault(group, [0.0, 0.0])
        g[0] += a_eff
        g[1] += p or 0.0
        tot_a += a_eff
        tot_p += p or 0.0
    return by_group, tot_a, tot_p


def markdown():
    out = ["| Componente | Gruppo | Quantità/mese | Azure retail € | Listino PSN € | Δ PSN vs Azure | Note |",
           "|---|---|---|---:|---:|---:|---|"]
    for name, group, qty, a, p, note in ROWS:
        out.append(f"| {name} | {group} | {qty} | {fmt(a)} | {fmt(p)} | {delta(a, p)} | {note} |")
    by_group, ta, tp = totals()
    for g, (a, p) in by_group.items():
        out.append(f"| **Subtotale {g}** | | | **{fmt(a)}** | **{fmt(p)}** | {delta(a, p)} | |")
    out.append(f"| **TOTALE mensile** | | | **{fmt(ta)}** | **{fmt(tp)}** | {delta(ta, tp)} | |")
    out.append(f"| Premium Support PSN (opzionale, {PREMIUM_SUPPORT * 100:.2f}% del consumo) | | | – | {fmt(tp * PREMIUM_SUPPORT)} | | |")
    out.append("")
    out.append(f"Totale annuo: Azure retail ≈ {fmt(ta * 12)} €, listino PSN ≈ {fmt(tp * 12)} € "
               f"(con Premium Support ≈ {fmt(tp * (1 + PREMIUM_SUPPORT) * 12)} €).")
    return "\n".join(out)


def csv():
    out = ["componente;gruppo;quantita;azure_eur;psn_eur;nota"]
    for name, group, qty, a, p, note in ROWS:
        out.append(f"{name};{group};{qty};{'' if a is None else round(a, 2)};{'' if p is None else round(p, 2)};{note}")
    return "\n".join(out)


if __name__ == "__main__":
    print(csv() if "--csv" in sys.argv else markdown())
