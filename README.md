# PSN Secure Public Cloud su Azure: infrastruttura come codice

Terraform e Ansible per costruire su Microsoft Azure l'architettura descritta nel **Manuale Utente "Secure Public Cloud su Cloud Provider Azure"** del Polo Strategico Nazionale ([PDF](https://www.polostrategiconazionale.it/app/uploads/2025/04/PSN-Manuale-Utente-SPC-Azure.pdf), Ed. 2, 04/04/2025), con un esempio completo: un **piccolo sito web** pubblicato in modo sicuro.

| Documento | Contenuto |
|---|---|
| [docs/01-hub-spoke-tecnologia.md](docs/01-hub-spoke-tecnologia.md) | La topologia Hub & Spoke secondo Microsoft (Azure Architecture Center) |
| [docs/02-hub-spoke-nel-progetto.md](docs/02-hub-spoke-nel-progetto.md) | Come la applichiamo: indirizzi, routing, DNS, flussi, scostamenti dal riferimento |
| [docs/03-governance-sicurezza.md](docs/03-governance-sicurezza.md) | Management Group, Azure Policy, ruoli, chiavi BYOK, backup, SIEM |
| [docs/04-analisi-costi.md](docs/04-analisi-costi.md) | Costi del piccolo sito: prezzi Azure a confronto con il listino ufficiale PSN |

---

## 1. Architettura in breve

Il manuale prevede tre aree, ognuna con un Management Group e una subscription:

| Area | Gestita da | Contenuto |
|---|---|---|
| **Management** | PSN | Log Analytics + Microsoft Sentinel, Managed HSM per le chiavi BYOK, backup Commvault |
| **Connectivity** | PSN | HUB di rete: Azure Firewall Premium, Application Gateway WAF, Bastion, DNS Private Resolver |
| **Landing Zone** | PA | Spoke con i workload della PA (qui: il sito web) |

```mermaid
flowchart TB
    U((Visitatori))
    OPS([Operatore PA / PSN])
    ONP["DC PSN<br/>Thales KMS · Commvault"]

    subgraph CONN["Connectivity (PSN)"]
        AGW[App Gateway<br/>WAF_v2]
        FW[Azure Firewall Premium<br/>IDPS · DNS proxy]
        BAS[Bastion]
        DNS[DNS Private<br/>Resolver]
    end

    subgraph MGMT["Management (PSN)"]
        LAW[Log Analytics<br/>+ Sentinel]
        HSM[Managed HSM<br/>chiavi BYOK]
        BKP[(Storage<br/>backup)]
    end

    subgraph LZ["Landing Zone (PA)"]
        VM[VM web nginx<br/>disco cifrato BYOK]
    end

    U -->|HTTPS| AGW --> FW --> VM
    OPS -->|SSH via tunnel| BAS --> VM
    VM -. DNS .-> FW -.-> DNS
    VM -. "chiave disco" .-> HSM
    ONP -. BYOK .-> HSM
    ONP -. Private Link .-> BKP
    FW & AGW & BAS -. log .-> LAW
```

**Regole che il codice rispetta (dal manuale):**

- tutto il traffico degli spoke, verso Internet, verso l'hub e tra spoke, passa dal firewall (UDR, §3.2);
- le VM usano il firewall come DNS (§3.2.3), non hanno IP pubblico e si amministrano solo da Bastion (§3.2.5);
- il web è esposto solo dall'Application Gateway con WAF (§3.2.6);
- i dischi sono cifrati con chiavi del cliente generate su Thales e importate nel Managed HSM (§3.4);
- le Azure Policy "[PSN POLICY]" sono applicate sui Management Group (§3.1.6);
- i ruoli PA e PSN corrispondono alla Tabella 3 del manuale (§3.1.4).

La corrispondenza completa tra paragrafi del manuale e codice è nella [sezione 7](#7-dal-manuale-al-codice).

## 2. Struttura del repository

```
.
├── terraform/
│   ├── main.tf                  # piano di indirizzamento e composizione dei moduli
│   ├── providers.tf             # un provider per subscription (management, connectivity, spoke)
│   ├── variables.tf · outputs.tf · terraform.tfvars.example
│   └── modules/
│       ├── governance/          # Management Group, policy PSN
│       ├── management/          # Log Analytics, Sentinel, Managed HSM, storage di backup
│       ├── connectivity/        # HUB: firewall, App Gateway, Bastion, DNS resolver, UDR
│       ├── spoke/               # VNet spoke, UDR, NSG, peering, zone DNS, VM cifrate (workload)
│       └── identity/            # gruppi Entra ID, ruoli custom, assegnazioni RBAC
├── ansible/
│   ├── scripts/bastion-inventory.sh   # tunnel Bastion + inventario dinamico
│   ├── playbooks/site.yml             # baseline di sicurezza + nginx sulle VM
│   ├── playbooks/hsm-grant.yml        # accesso della identity alle chiavi HSM (dopo il BYOK)
│   ├── playbooks/pa-users.yml         # onboarding utenze PA (§3.1.5)
│   └── roles/{baseline,webserver}
└── docs/                          # documentazione e calcolo dei costi
```

**Perché anche Ansible.** Terraform costruisce le risorse Azure. Ansible serve per tre attività che Terraform non copre bene:

1. **configurare il sistema operativo** delle VM (hardening, aggiornamenti automatici, auditd, nginx), raggiungibili solo tramite Bastion;
2. **concedere l'accesso alle chiavi** del Managed HSM, che si può fare solo dopo l'attivazione dell'HSM e l'import BYOK da Thales, a cura del PSN;
3. **creare le utenze della PA**, attività operativa ricorrente e non infrastrutturale.

## 3. Come funziona il deploy

Il deploy avviene in **due fasi**, perché la policy PSN vieta i dischi senza chiave del cliente e la chiave esiste solo dopo che il PSN l'ha importata da Thales.

```mermaid
flowchart LR
    subgraph F1["Fase 1 · terraform apply (cmk_key_id = null)"]
        A1[Management Group<br/>e policy] --> A2[Log Analytics<br/>Sentinel]
        A2 --> A3[HUB: firewall, WAF,<br/>Bastion, DNS]
        A3 --> A4[Spoke: VNet, UDR,<br/>NSG, peering]
        A4 --> A5[Managed HSM<br/>+ identity]
        A5 --> A6[Gruppi e ruoli]
    end
    subgraph PSN["Attività PSN"]
        B1[Attivazione HSM<br/>security domain] --> B2[Chiave Thales<br/>import BYOK]
        B2 --> B3[ansible hsm-grant.yml]
    end
    subgraph F2["Fase 2 · terraform apply (cmk_key_id = URI chiave)"]
        C1[Disk Encryption Set] --> C2[VM web<br/>disco cifrato]
    end
    subgraph F3["Fase 3 · Ansible"]
        D1[bastion-inventory.sh] --> D2[site.yml<br/>hardening + nginx]
    end
    F1 --> PSN --> F2 --> F3
```

### Prerequisiti

- Tre subscription nello stesso tenant Entra ID della PA, e un'identità con *Owner* sulle subscription, permessi sui Management Group e *Privileged Role Administrator* (per i gruppi assegnabili a ruoli).
- Terraform ≥ 1.9, Azure CLI (`az login`), Ansible ≥ 2.16, `jq`, una chiave SSH.

### Passi

```bash
# 0. Configurazione
cd terraform
cp terraform.tfvars.example terraform.tfvars   # compilare tenant, subscription, prefisso, hostname
az login --tenant <tenant-id>

# 1. Fase 1: governance, HUB, spoke, HSM, identità
terraform init
terraform plan -out tfplan
terraform apply tfplan

# 2. Attività PSN: attivare l'HSM (security domain), importare la chiave Thales (BYOK), poi:
cd ../ansible
ansible-galaxy collection install -r requirements.yml -p collections
ansible-playbook playbooks/hsm-grant.yml              # stampa gli URI delle chiavi disponibili

# 3. Fase 2: impostare cmk_key_id in terraform.tfvars, poi
cd ../terraform && terraform apply

# 4. Configurazione delle VM tramite tunnel Bastion (se il PSN concede il tunneling;
#    altrimenti vedi "Ansible senza tunneling" qui sotto)
cd ../ansible
scripts/bastion-inventory.sh start
ansible-playbook playbooks/site.yml
scripts/bastion-inventory.sh stop

# 5. DNS pubblico: record A di site_hostname verso l'output site_public_ip
terraform -chdir=../terraform output site_public_ip
```

Per l'HTTPS passare un certificato PFX in `appgw_ssl_certificate`: l'Application Gateway attiva il listener 443 e reindirizza la porta 80 su HTTPS. Senza certificato il sito è servito in HTTP: va bene per un collaudo, non per la produzione.

### Ansible senza tunneling

Il tunneling di Bastion (client nativo, `az network bastion tunnel`) non è citato dal manuale PSN, che descrive solo l'accesso dal portale (§3.2.5). Bastion sta nella subscription Connectivity gestita dal PSN, quindi va chiesto con una **Service Request**. Il codice supporta entrambi i casi:

| | Con tunneling (default) | Senza tunneling |
|---|---|---|
| `terraform.tfvars` | `bastion_tunneling_enabled = true` | `bastion_tunneling_enabled = false`<br/>`ansible_controller = { enabled = true, git_fqdns = ["github.com"] }` |
| Da dove parte Ansible | PC dell'operatore, via `scripts/bastion-inventory.sh` | VM `vm-<prefix>-web-ansible` nella subnet `snet-mgmt` dello spoke |
| Come ci si collega | Tunnel SSH su `127.0.0.1:2201...` | Bastion dal portale Azure (*Connect → Bastion*), come nel manuale |
| SKU Bastion | Standard | Standard o Basic (`bastion_sku = "Basic"`, circa 66 €/mese in meno) |
| Costo aggiuntivo | – | Controller B1ms + disco E4: circa 18 €/mese (Azure) o 20 €/mese (listino PSN) |

```mermaid
flowchart LR
    OP([Operatore])
    subgraph HUB
        BAS[Azure Bastion]
    end
    subgraph SPOKE["Spoke PA"]
        CTL["vm-...-ansible<br/>snet-mgmt 10.1.3.10"]
        WEB["VM web<br/>snet-web"]
    end
    OP -- "con tunneling: az network bastion tunnel" --> BAS
    OP -- "senza tunneling: portale Azure" --> BAS
    BAS -- SSH --> WEB
    BAS -- SSH --> CTL
    CTL -- "SSH (chiave dedicata)" --> WEB
```

Il controller nasce già pronto (cloud-init): Ansible dai repository Ubuntu, con `ansible.posix` e `community.general` inclusi, l'inventario delle VM web in `/etc/ansible-psn/hosts.yml` e una chiave SSH dedicata. La chiave è autorizzata sulle VM web con l'estensione VMAccessForLinux, quindi attivare il controller dopo la fase 2 **non** ricrea le VM web. Come ogni VM della Landing Zone ha disco cifrato BYOK e tag `DataClassification`, quindi va creato insieme alle VM web nella fase 2.

Dal portale Azure, collegati al controller con Bastion:

```bash
git clone https://github.com/<organizzazione>/<repository>.git && cd <repository>/ansible
ansible-playbook playbooks/site.yml        # inventario e chiave arrivano da /etc/profile.d/ansible-psn.sh
```

`git_fqdns` apre sul firewall solo gli host git indicati, in HTTPS e solo dalla subnet del controller. La chiave privata del controller è generata da Terraform e quindi è anche nello stato: per questo il backend remoto deve essere cifrato e con accesso ristretto.

**Stato Terraform.** Per un uso reale attivare il backend `azurerm` commentato in `terraform/versions.tf`, con uno Storage Account nella subscription Management.

### Onboarding delle utenze PA

```bash
cp pa-users.example.yml pa-users.yml   # elenco utenti e gruppi PSN
ansible-playbook playbooks/pa-users.yml -e @pa-users.yml
```

Crea gli utenti mancanti con cambio password al primo accesso, li aggiunge ai gruppi e scrive le password iniziali in `ansible/.secrets/initial-passwords.csv` (permessi 0600), da spostare subito nella cassaforte digitale come richiede il manuale.

## 4. Il percorso di una richiesta

```mermaid
sequenceDiagram
    autonumber
    actor U as Visitatore
    participant AGW as App Gateway WAF (hub)
    participant FW as Firewall Premium (hub)
    participant VM as VM web (spoke)
    participant LAW as Sentinel

    U->>AGW: HTTPS www.ente.it
    AGW->>AGW: TLS + regole OWASP 3.2 (Prevention)
    AGW->>FW: HTTP verso 10.1.0.10 (UDR)
    FW->>FW: regola PA + IDPS (Deny)
    FW->>VM: HTTP :80 (NSG e UFW: solo da snet-appgw)
    VM-->>U: risposta (stesso percorso al contrario)
    AGW-)LAW: log WAF
    FW-)LAW: log firewall e IDPS
```

Dettagli su DNS, accesso amministrativo e uscita verso Internet in [docs/02-hub-spoke-nel-progetto.md](docs/02-hub-spoke-nel-progetto.md#4-i-flussi-del-piccolo-sito).

## 5. Costi del piccolo sito

Stima mensile IVA esclusa, con le ipotesi descritte in [docs/04-analisi-costi.md](docs/04-analisi-costi.md): 1 VM B2s, 100 GB ispezionati dal firewall, 15 GB di log, 50 GB di backup.

| Gruppo | Azure retail (Italy North) | Listino PSN v31_08_2026 | Δ |
|---|---:|---:|---:|
| HUB (Firewall, WAF, Bastion, DNS) | 2.054,81 € | 2.102,68 € | +2,3% |
| Management (HSM, Sentinel, backup) | 2.206,22 € | 2.213,15 € | +0,3% |
| Workload (VM, disco, traffico) | 42,21 € | 49,28 € | +16,8% |
| **Totale mensile** | **4.303,24 €** | **4.365,11 €** | **+1,4%** |
| Premium Support PSN (opzionale, 9,64%) | – | 420,80 € | |

```mermaid
pie showData
    title Ripartizione (listino PSN, €/mese)
    "Managed HSM" : 2127.61
    "Azure Firewall Premium" : 1179.32
    "DNS Private Resolver" : 363.95
    "Application Gateway WAF" : 355.64
    "Azure Bastion" : 192.88
    "Sentinel" : 83.91
    "VM + disco del sito" : 45.63
    "Altro" : 16.17
```

In sintesi:

- **il sito vale circa l'1% della spesa.** Il resto è la piattaforma di sicurezza prevista dal modello PSN: un costo fisso che si divide tra tutti i workload della PA;
- **sul totale il listino PSN è allineato ai prezzi Azure (+1,4%)**, ma voce per voce va da circa 0% (HSM, Bastion, dischi) a +10-11% (App Gateway, VM B2s, Sentinel) fino a circa +26% per le VM con reservation triennale;
- le fonti sono la Azure Retail Prices API e il [listino ufficiale PSN](https://www.polostrategiconazionale.it/app/uploads/2026/09/Listino-Polo-Strategico-Nazionale_v31_08_2026.xlsx) a cui rimanda il manuale (§2.2 e §4). Lo script [`docs/costi/calcolo_costi.py`](docs/costi/calcolo_costi.py) ricalcola la tabella con ipotesi diverse.

## 6. Verifiche eseguite

- `terraform validate`: configurazione valida (provider azurerm 4.x, azuread 3.x).
- `ansible-playbook --syntax-check` superato per i tre playbook; `bash -n` sullo script dei tunnel.
- Il cloud-init del controller Ansible è stato renderizzato con valori di prova ed è YAML valido.
- **Non** è stato eseguito `terraform plan` o `apply` su un tenant reale: servono tre subscription e i permessi sui Management Group. Al primo `plan` controllare in particolare:
  - i *display name* delle policy built-in (se Microsoft ne cambia uno, il plan si ferma con un errore esplicito);
  - che il ruolo usato possa creare gruppi assegnabili a ruoli di directory.

## 7. Dal manuale al codice

| Manuale | Argomento | Dove |
|---|---|---|
| §3.1.1 | Management Group Management / Connectivity / Landing Zone | `modules/governance/main.tf` |
| §3.1.2 | Utenze di emergenza | Fuori da Terraform, gestite dal PSN ([docs/03](docs/03-governance-sicurezza.md#3-gruppi-e-ruoli-313-315-tabella-3)) |
| §3.1.3-3.1.4 | Gruppi e ruoli (Tabella 3) | `modules/identity/main.tf` |
| §3.1.5 | Creazione utenze | `ansible/playbooks/pa-users.yml` |
| §3.1.6, §3.1.8 | Azure Policy [PSN POLICY] | `modules/governance/policies.tf` |
| §3.1.9 | Microsoft Sentinel | `modules/management/main.tf` |
| §3.2, §3.2.1 | Hub & Spoke, peering, UDR | `modules/connectivity/main.tf`, `modules/spoke/main.tf` |
| §3.2.2 | Subnet con route table | `modules/spoke/main.tf` (subnet inline) |
| §3.2.3 | DNS proxy, Private Resolver, zone private, forwarding | `modules/connectivity/dns.tf`, `modules/spoke/main.tf` |
| §3.2.4 | Firewall Premium, policy padre/figlia, regole network e application | `modules/connectivity/firewall.tf` |
| §3.2.5 | Bastion (tunneling opzionale o controller Ansible) | `modules/connectivity/main.tf`, `modules/spoke/controller.tf`, `ansible/scripts/bastion-inventory.sh` |
| §3.2.6 | Application Gateway con WAF, log | `modules/connectivity/appgw.tf` |
| §3.3 | Backup Commvault: cloud library e tag per i VM Group | `modules/management/main.tf`, tag `backup` delle VM |
| §3.4, §3.4.1 | Managed HSM, identity, Disk Encryption Set | `modules/management/main.tf`, `modules/spoke/workload.tf`, `ansible/playbooks/hsm-grant.yml` |
| §3.4.2-3.4.4 | Rotazione e cambio chiave | variabile `cmk_key_id` + `terraform apply` |
| §4 | Fatturazione | [docs/04-analisi-costi.md](docs/04-analisi-costi.md) |

## 8. Fuori dallo scopo

Attività riservate al PSN o che richiedono materiale non pubblico:

- attivazione del Managed HSM (security domain) e generazione delle chiavi su Thales CipherTrust;
- installazione e registrazione del VSA / Media Agent Commvault e configurazione di piani e VM Group;
- VPN verso il DC PSN (la `GatewaySubnet` è già riservata) e regole Sentinel del SOC;
- utenze di emergenza e Conditional Access per l'MFA;
- attivazione del tunneling su Bastion, da chiedere con una Service Request (in alternativa: controller Ansible);
- DDoS Protection e ispezione TLS sul firewall, consigliate da Microsoft ma da concordare con il PSN per costo e gestione dei certificati.
