# Analisi dei costi: piccolo sito su PSN Secure Public Cloud Azure

Confronto tra **prezzi pubblici Azure** e **listino ufficiale PSN** per l'infrastruttura di questo repository con un solo sito web. Tutti gli importi sono **mensili, in euro, IVA esclusa**.

## 1. Fonti

| Fonte | Dettagli |
|---|---|
| **Azure Retail Prices API** (Microsoft) | <https://prices.azure.com/api/retail/prices>, valuta EUR, region `italynorth`, prezzi *Consumption* (pay-as-you-go), interrogata il 15/12/2026 |
| **Listino PSN v31_08_2026**, foglio *Listino_SPC_Azure* | <https://www.polostrategiconazionale.it/app/uploads/2026/09/Listino-Polo-Strategico-Nazionale_v31_08_2026.xlsx> (anche [PDF](https://www.polostrategiconazionale.it/app/uploads/2026/11/Listino-Polo-Strategico-Nazionale_v31_08_2026.pdf)), pubblicato su <https://www.polostrategiconazionale.it/obiettivo-cloud/documentazione/> |
| Manuale utente SPC Azure, Ed. 2 (04/04/2025) | §2.2: si possono attivare solo elementi presenti nel listino PSN; §4: fatturazione bimestrale per "Famiglia di servizio" (campi *Macrotipologia* e *Tipo 1* del listino) |
| Guida alla Convenzione PSN v2026 | <https://www.polostrategiconazionale.it/app/uploads/2026/09/PSN_Guida-alla-Convenzione_v2026-2.pdf>: importi "oltre IVA, se dovuta", adeguamento ISTAT annuale (+0,89% per il 2026) |

### Come funziona il listino PSN per SPC Azure

- È un **listino per SKU Microsoft** (circa 8.900 righe per Azure, region "Microsoft Azure Milano"), con un prezzo fisso per ciascuna voce. Nella Convenzione e nella Guida **non c'è uno sconto o un ricarico percentuale** sul listino Microsoft: i prezzi sono fissati per congruità con il Dipartimento per la Trasformazione Digitale e aggiornati ogni quadrimestre (30/4, 31/8, 31/12).
- La fatturazione è **bimestrale posticipata**, con fatture separate per canoni, servizi professionali e consumi.
- SPC Azure è **non gestito**: la PA amministra il proprio tenant. Il supporto con accesso alla console si compra a parte come *Premium Support* (voce a "Consumption", valore 0,0964; quasi certamente il 9,64% del consumo, ma il listino non lo esplicita).
- Alcune voci sono servizi PSN propri, non SKU Microsoft: *Public Cloud Security & Backup - Firewall*, *Cloud Backup - Storage occupato* (la copia sovrana), *Defense in Depth - XDR*.

## 2. Ipotesi del "piccolo sito"

| Parametro | Valore |
|---|---|
| Ore al mese | 730 (servizi sempre accesi) |
| VM web | 1 × B2s Linux (2 vCPU, 4 GB) con disco OS Premium SSD P6 64 GB |
| Traffico ispezionato dal firewall | 100 GB/mese |
| Log di sicurezza verso Sentinel | 15 GB/mese |
| Traffico in uscita verso Internet | 50 GB/mese |
| Backup in cloud | 50 GB + 50 GB di copia sovrana nel DC PSN |
| Application Gateway | 1 capacity unit media |

Le ipotesi sono variabili in testa a [`costi/calcolo_costi.py`](costi/calcolo_costi.py), che rigenera la tabella:

```bash
python3 docs/costi/calcolo_costi.py           # Markdown
python3 docs/costi/calcolo_costi.py --csv     # CSV per un foglio di calcolo
```

## 3. Confronto voce per voce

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
| **TOTALE mensile** | | | **4.303,24** | **4.365,11** | **+1,4%** | |
| Premium Support PSN (opzionale, 9,64% del consumo) | | | – | 420,80 | | |

**Totale annuo:** Azure retail ≈ 51.639 €, listino PSN ≈ 52.381 € (≈ 57.431 € con Premium Support).

```mermaid
xychart-beta
    title "Costo mensile per gruppo (€, IVA esclusa)"
    x-axis ["HUB (Connectivity)", "Management", "Workload"]
    y-axis "€ / mese" 0 --> 2400
    bar [2054.81, 2206.22, 42.21]
    bar [2102.68, 2213.15, 49.28]
```

*Prima barra di ogni coppia: Azure retail. Seconda: listino PSN.*

```mermaid
pie showData
    title Dove vanno i 4.365 €/mese (listino PSN)
    "Managed HSM" : 2127.61
    "Azure Firewall Premium" : 1179.32
    "DNS Private Resolver" : 363.95
    "Application Gateway WAF" : 355.64
    "Azure Bastion" : 192.88
    "Sentinel" : 83.91
    "VM + disco del sito" : 45.63
    "Altro (IP, DNS, backup, egress)" : 16.17
```

## 4. Cosa emerge

1. **Il sito costa circa l'1% del totale.** VM e disco valgono circa 46 €/mese; il resto (≈ 4.300 €) è la piattaforma di sicurezza imposta dal modello PSN: Managed HSM per le chiavi BYOK (49%), Firewall Premium (27%), DNS Private Resolver, WAF, Bastion. È un **costo fisso**, uguale per uno o dieci siti.
2. **PSN e Azure sono quasi allineati sul totale (+1,4%)**, ma non voce per voce:
   - **≈ 0%**: Managed HSM, Bastion, IP pubblici, dischi, storage Hot, zone DNS;
   - **≈ +1-3%**: Firewall (servizio PSN *Public Cloud Security & Backup*), VM serie D pay-as-you-go (+2,6% su D2s v5);
   - **≈ +10-11%**: Application Gateway WAF_v2, VM B2s, Sentinel, chiavi Key Vault HSM, P10;
   - **≈ +26-27%**: VM **Reserved 3 anni** (es. c2r8 a 446,90 €/anno contro circa 353 €/anno della reservation Azure D2s v5). Per le VM, a parità di impegno triennale, il risparmio della reservation su PSN è minore che su Azure diretto.
   
   Le differenze sembrano dovute a "fotografie" del listino Microsoft prese in momenti diversi più l'adeguamento ISTAT, non a un ricarico uniforme: è una deduzione, i documenti PSN non lo spiegano.
3. **Voci senza corrispettivo diretto.** Il DNS Private Resolver non è esposto dall'API retail per Italy North (nel totale Azure è stato usato il prezzo PSN). La copia sovrana nel DC PSN (2,19 €/100 GB al mese) esiste solo su PSN. Il listino SPC Azure non contiene voci per onboarding, landing zone o licenze Commvault.
4. **Con Premium Support** (+9,64%) il PSN costa circa l'11% in più di Azure retail, ma include il supporto del PSN, che su Azure diretto andrebbe acquistato separatamente (piani di supporto Microsoft o partner).

## 5. Leve di ottimizzazione

| Leva | Effetto stimato | Vincoli |
|---|---|---|
| **Più siti o workload sulla stessa piattaforma** | Il costo per sito scende: con 10 siti la piattaforma pesa circa 430 €/sito al mese | Nessuno: è lo scopo dell'hub & spoke |
| Bastion Basic al posto di Standard | -66 €/mese (-46 €/mese contando il controller Ansible da attivare) | Niente tunneling: Ansible gira dal controller nello spoke (`ansible_controller`) |
| Spegnere Bastion quando non serve | fino a -190 €/mese | Va ricreato prima di ogni intervento (`terraform apply`) |
| Un solo endpoint del DNS Private Resolver | -182 €/mese | Solo se non serve l'inoltro verso DNS on-premises (niente endpoint outbound) |
| VM Reserved 3 anni (listino PSN c2r4 300,12 €/anno) | VM da 35 a 25 €/mese | Impegno triennale; in caso di recesso anticipato viene fatturato il residuo (manuale §4) |
| Ridurre i log del firewall | Sentinel proporzionale ai GB | Non disattivare i log richiesti dal SOC PSN |

**Componenti opzionali non inclusi nel totale:** controller Ansible, necessario se il PSN non concede il tunneling Bastion: VM B1ms (Azure 0,0219 €/h, PSN 24,25 €/1000 h) + disco Standard SSD E4 (Azure 2,19 €, PSN 2,43 € al mese), in totale ≈ 18,18 €/mese su Azure e ≈ 20,13 €/mese su listino PSN; DDoS Network Protection ≈ 2.669 €/mese su listino PSN (Azure ≈ 2.683), oppure DDoS IP Protection ≈ 201 € per IP al mese (Azure ≈ 181); Defender for Servers tramite PSN *XDR per Servers* (1,84 € per 100 ore-istanza, ≈ 13,5 €/mese per VM); Capacity Unit del Firewall Premium oltre la base (0,1003 €/h su Azure, 0,1101 €/h su PSN per CU).

## 6. Limiti dell'analisi

- I prezzi Azure sono pay-as-you-go di listino, senza sconti EA/MCA o reservation.
- Il listino PSN è la versione v31_08_2026: la prossima revisione quadrimestrale (31/12/2026) può cambiare i valori.
- Nel 2026 Microsoft ha introdotto le **Capacity Unit** per Azure Firewall Premium (presenti anche nel listino PSN come "aggiornamento CSP secondo quadrimestre 2026"); il numero di CU fatturate dipende dal carico e qui non è stimato.
- Costi non inclusi: servizi professionali PSN (es. Cloud Security Specialist 261,18 €/giorno), licenze Commvault se fatturate a parte, eventuale VPN verso il DC PSN.
- Gli importi PSN sono quelli del listino ufficiale: l'importo finale dipende dal Contratto di Utenza e dal Piano dei Fabbisogni della singola PA.
