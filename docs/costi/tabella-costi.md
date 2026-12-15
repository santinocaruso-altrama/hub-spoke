| Componente | Gruppo | Quantità/mese | Azure retail € | Listino PSN € | Δ PSN vs Azure | Note |
|---|---|---|---:|---:|---:|---|
| Azure Firewall Premium - deployment | HUB | 730 h | 1.164,50 | 1.177,81 | +1,1% | Le Capacity Unit Premium (nuovo meter 2026) sono escluse: dipendono dal carico |
| Azure Firewall - dati elaborati | HUB | 100 GB | 1,46 | 1,51 | +3,5% |  |
| Application Gateway WAF_v2 - fisso | HUB | 730 h | 311,42 | 345,02 | +10,8% |  |
| Application Gateway WAF_v2 - capacity unit | HUB | 1 CU x 730 h | 9,56 | 10,62 | +11,0% |  |
| Azure Bastion Standard | HUB | 730 h | 192,94 | 192,88 | ≈0% | SKU Standard necessario per il tunneling usato da Ansible |
| DNS Private Resolver (inbound + outbound) | HUB | 2 endpoint | n.d. | 363,95 |  | Prezzo Azure non disponibile via API: nel totale si usa il valore PSN |
| IP pubblici statici Standard | HUB | 3 x 730 h | 10,07 | 9,98 | -0,9% | Firewall, App Gateway, Bastion |
| Zone DNS private | HUB | 2 zone | 0,91 | 0,91 | ≈0% |  |
| Managed HSM Standard B1 | Management | 730 h | 2.129,34 | 2.127,61 | -0,1% | Chiavi BYOK Thales; può essere condiviso tra più workload della PA |
| Microsoft Sentinel pay-as-you-go | Management | 15 GB | 76,43 | 83,91 | +9,8% | Prezzo unificato (include l'ingestione Log Analytics); 90 gg di retention inclusi |
| Storage backup (cloud library, Cool LRS) | Management | 50 GB | 0,46 | 0,53 | +16,6% | Licenze Commvault non presenti come voce separata nel listino |
| Backup sovrano nel DC PSN | Management | 50 GB | n.d. | 1,09 |  | Servizio solo PSN: escluso dal totale Azure |
| VM web B2s (Linux) | Workload | 730 h | 31,97 | 35,42 | +10,8% |  |
| Disco OS Premium SSD P6 (64 GB) | Workload | 1 disco | 10,23 | 10,21 | -0,2% |  |
| Traffico in uscita Internet | Workload | 50 GB | 0,00 | 3,64 |  | Su Azure i primi 100 GB/mese sono gratuiti |
| **Subtotale HUB** | | | **2.054,81** | **2.102,68** | +2,3% | |
| **Subtotale Management** | | | **2.206,22** | **2.213,15** | +0,3% | |
| **Subtotale Workload** | | | **42,21** | **49,28** | +16,8% | |
| **TOTALE mensile** | | | **4.303,24** | **4.365,11** | +1,4% | |
| Premium Support PSN (opzionale, 9.64% del consumo) | | | – | 420,80 | | |

Totale annuo: Azure retail ≈ 51.638,94 €, listino PSN ≈ 52.381,31 € (con Premium Support ≈ 57.430,87 €).
