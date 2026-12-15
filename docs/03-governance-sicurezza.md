# Governance, identità, chiavi e backup nel progetto

Corrispondenza tra il manuale PSN *Secure Public Cloud su Cloud Provider Azure* (§3.1, §3.3, §3.4) e il codice.

## 1. Management Group e subscription (§3.1.1)

```mermaid
flowchart TB
    T[Tenant Root Group]
    R["psn-root<br/>Allowed locations · Data Classification tag<br/>NIC senza IP pubblico · Internet via firewall"]
    M["psn-management (PSN)"]
    C["psn-connectivity (PSN)<br/>WAF in modalità Prevention"]
    L["psn-landingzone (PA)<br/>Not allowed resource types · Subnet con route table PSN<br/>Dischi e AKS con chiave del cliente"]
    SM[(Subscription Management)]
    SC[(Subscription Connectivity)]
    SW[(Subscription Workload)]

    T --> R --> M & C & L
    M --- SM
    C --- SC
    L --- SW
```

Codice: `terraform/modules/governance/main.tf`.

## 2. Azure Policy (§3.1.6, §3.1.8)

| Policy del manuale | Effetto | Scope nel progetto | Implementazione |
|---|---|---|---|
| Allowed PSN locations | Deny | Root | Built-in *Allowed locations*, solo `italynorth` |
| Enforce Data Classification Tag (Critical / Ordinary) | Deny | Root | Custom `psn-enforce-data-classification` |
| Not allowed resource types | Deny | **Landing Zone** | Built-in, lista identica al manuale |
| Network interfaces should not have public IPs | Audit | Root | Custom `psn-nic-no-public-ip` |
| All Internet traffic should be routed via Azure Firewall | AuditIfNotExists | Root | Built-in |
| WAF should use the specified mode for Application Gateway | Audit | Connectivity | Built-in, modalità *Prevention* |
| Subnets must have PSN Route Table | Deny | Landing Zone | Custom `psn-subnet-route-table` (nome `rt-psn-*`) |
| OS and data disks encrypted with a customer-managed key | Deny | Landing Zone | Built-in |
| AKS disks encrypted by customer-managed keys | Deny | Landing Zone | Built-in |
| Firewall Premium, IDPS attivo, firme IDPS, bypass list vuota | Audit | – | Applicate **direttamente** nella policy padre del firewall (`intrusion_detection { mode = "Deny" }`, nessun `traffic_bypass`) |
| Diagnostic settings (Key Vault, Storage, HUB) | Deploy / Audit | – | Create **direttamente** da Terraform verso il workspace di sicurezza (Firewall, App Gateway, Bastion, NSG, HSM, storage di backup) |

Le policy built-in sono cercate per *display name*: se Microsoft ne rinomina una, `terraform plan` si ferma con un errore invece di assegnare una policy diversa.

Per modificare una policy il manuale richiede una Service Request motivata al PSN, approvata solo se non aumenta il rischio.

## 3. Gruppi e ruoli (§3.1.3-3.1.5, Tabella 3)

| Gruppo Entra ID | Ruolo | Scope | Chi |
|---|---|---|---|
| grp-psn-pa-user-admin | User Administrator (ruolo di directory) | Tenant | PA |
| grp-psn-pa-spoke | [PSN] PA User - Spoke + [PSN] PA User - Spoke Network | Subscription Workload | PA |
| grp-psn-pa-hsm-reader | [PSN] PA User - Managed HSM | RG `Managed-HSM` | PA |
| grp-psn-pa-fw-policy | [PSN] PA User - Child FW Policy | Policy firewall figlia | PA |
| grp-psn-pa-hub-reader | Reader | Subscription Connectivity | PA |
| grp-psn-psn-ops | Contributor | Connectivity e Management | PSN |
| grp-psn-psn-soc-admin | Security Admin | Subscription Management | PSN (SOC) |
| grp-psn-psn-soc | Microsoft Sentinel Contributor | RG del workspace | PSN (SOC) |

Codice: `terraform/modules/identity/main.tf`. Note:

- Il ruolo *PA User - Spoke* del manuale (scrittura su tutto tranne la rete, rete limitata a VNet, subnet e NSG) è diviso in **due** role definition, perché in Azure le `notActions` si sottraggono alle `actions` e non è possibile riaggiungere azioni di rete già escluse.
- Il ruolo per la policy del firewall ha come scope la sola policy figlia, più restrittivo della subscription Connectivity indicata dal manuale.
- Le **utenze di emergenza** (Global Admin e Managed HSM Administrator, §3.1.2) non sono in Terraform: le crea il PSN e ne custodisce le password in una cassaforte digitale.
- Tutte le identità richiedono MFA (§3.1.7), da imporre con Conditional Access o Security Defaults del tenant.
- La creazione delle utenze PA (§3.1.5) è automatizzata da `ansible/playbooks/pa-users.yml`.

## 4. Chiavi BYOK e Managed HSM (§3.4)

```mermaid
sequenceDiagram
    autonumber
    participant TF as Terraform (fase 1)
    participant PSN as Operatori PSN
    participant TH as Thales CipherTrust (DC PSN)
    participant HSM as Managed HSM (RG Managed-HSM)
    participant AN as Ansible hsm-grant.yml
    participant TF2 as Terraform (fase 2)

    TF->>HSM: crea l'HSM + identity id-psn-hsm-access
    PSN->>HSM: attivazione (download del security domain, quorum di chiavi)
    PSN->>TH: genera la chiave (es. vm-standard-prod)
    TH->>HSM: import BYOK
    AN->>HSM: ruolo "Crypto Service Encryption User" all'identity
    TF2->>TF2: cmk_key_id = URI della chiave
    TF2->>HSM: Disk Encryption Set (identity id-psn-hsm-access)
    TF2->>TF2: VM con disco cifrato dal DES
```

- La **Managed Identity** nel RG `Managed-HSM` è quella del manuale: "consentendo l'accesso alle chiavi per i differenti workload". I Disk Encryption Set degli spoke la usano come identità `UserAssigned`.
- `data_classification = "Critical"` crea un Disk Encryption Set di tipo `ConfidentialVmEncryptedWithCustomerKey` per le Confidential VM (§3.4.1); in quel caso servono anche uno SKU confidenziale (es. DCasv5) e un'immagine compatibile.
- **Rotazione** (§3.4.2, §3.4.4): il PSN sincronizza la nuova versione da Thales; la PA aggiorna `cmk_key_id` e rilancia `terraform apply`, che aggiorna il Disk Encryption Set. Su una Confidential VM la modifica va fatta a VM spenta.
- **Disabilitazione e cancellazione** (§3.4.2-3.4.3) avvengono solo su Thales. Una chiave disabilitata rende la VM non avviabile; una chiave cancellata resta recuperabile per `managed_hsm_soft_delete_days` (7-90, default 90). La purge protection è attiva.

## 5. Backup (§3.3)

```mermaid
flowchart LR
    subgraph PA["Tenant PA"]
        VM[VM web<br/>tag backup=30gg]
        VSA["VSA / Media Agent<br/>(snet-backup)"]
        ST[("Storage Account Cool<br/>container commvault<br/>solo private endpoint")]
    end
    subgraph DC["DC PSN on-premises"]
        CS[CommServe + Web Console]
        DISK[(Disk library<br/>copia sovrana)]
    end
    CS -- Private Link / VPN --> VSA
    VSA -- snapshot via API Azure --> VM
    VSA --> ST
    VSA -. "piano Sovereignty: copia semestrale" .-> DISK
```

- Terraform crea la **cloud library**: Storage Account Cool LRS senza accesso pubblico, container `commvault`, private endpoint nello spoke Management con DNS `privatelink.blob.core.windows.net`, soft delete 30 giorni.
- Il **VSA / Media Agent / Network Gateway** Commvault viene installato dal PSN in fase di onboarding: richiede supporti e licenze Commvault e la registrazione verso il CommServe (porta TCP 8403).
- I piani di default del manuale sono "ASL01 - 1d 30d" (giornaliero alle 21:00, retention 30 giorni) e "ASL01 - 1d 30d Sovereignty" (in più, una copia semestrale nel DC PSN conservata un anno).
- Le VM create da Terraform hanno il tag `backup = 30gg`, utilizzabile nelle *Rules* dinamiche dei VM Group Commvault (§3.3.5).

## 6. Monitoraggio e SIEM (§3.1.9)

- Workspace `log-psn-security` con Microsoft Sentinel attivo.
- Inviano i log: Firewall (tabelle dedicate), Application Gateway (`AzureDiagnostics`, compatibile con la query WAF del manuale), Bastion, NSG, Managed HSM, storage di backup, syslog delle VM tramite Azure Monitor Agent.
- Le regole di analisi Sentinel e l'inoltro al SIEM del PSN sono configurate dal SOC del PSN.
