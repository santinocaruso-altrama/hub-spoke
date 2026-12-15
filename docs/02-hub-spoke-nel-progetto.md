# Come applichiamo l'Hub & Spoke nel progetto

Questo documento collega la teoria ([01-hub-spoke-tecnologia.md](01-hub-spoke-tecnologia.md)) al manuale PSN *Secure Public Cloud su Cloud Provider Azure* (Ed. 2, 04/04/2025, §3.2) e al codice in [`terraform/`](../terraform).

## 1. Il layout

Il manuale (§3.2) dice: "Il design di rete è basato sul modello Hub&Spoke [...] In questo modello la vnet presente nell'HUB è in peering con le vnet presenti negli Spoke". Ogni elemento del modello Microsoft ha un corrispettivo:

```mermaid
flowchart TB
    INET((Internet))
    ONP["DC PSN on-premises<br/>(Thales KMS, Commvault CommServe)"]

    subgraph CONN["Subscription Connectivity - MG Connectivity (PSN)"]
        direction TB
        subgraph HUB["vnet-psn-hub 10.0.0.0/22"]
            AGW["Application Gateway WAF_v2<br/>snet-appgw 10.0.1.0/24"]
            FW["Azure Firewall Premium<br/>AzureFirewallSubnet 10.0.0.0/26<br/>IDPS + DNS proxy"]
            BAS["Azure Bastion Standard<br/>AzureBastionSubnet 10.0.0.64/26"]
            GWS["GatewaySubnet 10.0.0.128/26<br/>(riservata alla VPN PSN)"]
            DNSR["DNS Private Resolver<br/>in 10.0.0.192/28 - out 10.0.0.208/28"]
        end
    end

    subgraph MGMT["Subscription Management - MG Management (PSN)"]
        VM2["vnet-psn-mgmt 10.0.8.0/24<br/>private endpoint backup"]
    end

    subgraph LZ["Subscription Workload - MG Landing Zone (PA)"]
        VW["vnet-psn-web 10.1.0.0/22<br/>snet-web / snet-data / snet-pe"]
    end

    INET -->|HTTPS| AGW
    INET <-->|uscita SNAT| FW
    ONP <-.->|VPN| GWS
    HUB <-. peering .-> VM2
    HUB <-. peering .-> VW
```

| Elemento del modello Microsoft | Nel progetto | Codice |
|---|---|---|
| VNet hub nella subscription di connettività | `vnet-psn-hub`, subscription e Management Group *Connectivity*, gestiti dal PSN | `modules/connectivity/main.tf` |
| VNet spoke nelle subscription di landing zone | `vnet-psn-web` nella Landing Zone della PA; `vnet-psn-mgmt` per i servizi PSN | `modules/spoke/main.tf` |
| Peering hub ↔ spoke | Creato dal PSN all'attivazione dello spoke (§3.2.1), con `allow_forwarded_traffic` | `modules/spoke/main.tf` |
| Azure Firewall come uscita unica | Firewall **Premium** con IDPS in modalità *Deny* e Threat Intelligence *Deny* | `modules/connectivity/firewall.tf` |
| UDR verso il firewall | `rt-psn-<spoke>`: `0.0.0.0/0` e prefisso hub verso il firewall | `modules/spoke/main.tf` |
| Azure Bastion | SKU Standard; tunneling per Ansible opzionale (`bastion_tunneling_enabled`), da chiedere al PSN | `modules/connectivity/main.tf` |
| DNS centralizzato | DNS proxy del firewall → DNS Private Resolver → zone private e forwarding verso on-premises | `modules/connectivity/dns.tf` |
| Reverse proxy per l'ingresso | Application Gateway WAF_v2 nell'hub (§3.2.6) | `modules/connectivity/appgw.tf` |
| Gateway VPN/ExpressRoute | `GatewaySubnet` /26 riservata; il collegamento al DC PSN è a cura del PSN | `main.tf` (piano di indirizzamento) |
| Azure Monitor | Log Analytics + Microsoft Sentinel nella subscription Management | `modules/management/main.tf` |

## 2. Piano di indirizzamento

Calcolato in `terraform/main.tf` con `cidrsubnet()` a partire da tre variabili, così che il PSN concordi con la PA solo gli spazi di primo livello (§3.2.1: "Concordare un piano di indirizzamento per il nuovo Spoke").

| VNet | Subnet | CIDR | Note |
|---|---|---|---|
| hub `10.0.0.0/22` | AzureFirewallSubnet | 10.0.0.0/26 | /26 minimo raccomandato da Microsoft; senza NSG |
| | AzureBastionSubnet | 10.0.0.64/26 | /26 richiesto dallo SKU Standard |
| | GatewaySubnet | 10.0.0.128/26 | /26 raccomandato da Microsoft |
| | snet-dns-inbound | 10.0.0.192/28 | delegata a `Microsoft.Network/dnsResolvers` |
| | snet-dns-outbound | 10.0.0.208/28 | delegata a `Microsoft.Network/dnsResolvers` |
| | snet-appgw | 10.0.1.0/24 | dedicata ad Application Gateway v2 |
| mgmt `10.0.8.0/24` | snet-backup | 10.0.8.0/26 | VSA / Media Agent Commvault (installati dal PSN) |
| | snet-pe | 10.0.8.64/26 | private endpoint dello storage di backup |
| web `10.1.0.0/22` | snet-web | 10.1.0.0/24 | VM web (IP statici da .10) |
| | snet-data | 10.1.1.0/24 | database o servizi interni futuri |
| | snet-pe | 10.1.2.0/24 | private endpoint dei PaaS |
| | snet-mgmt | 10.1.3.0/24 | controller Ansible (10.1.3.10), solo se il tunneling Bastion non è concesso |

Gli spazi non si sovrappongono e lasciano margine per nuovi spoke (`10.2.0.0/22`, ...). Le reti on-premises del PSN vanno escluse da questi intervalli e indicate in `onprem_address_prefixes`.

## 3. Routing: tutto passa dal firewall

Il manuale (§3.2): "Sia nell'HUB che nello Spoke sono presenti delle Tabelle di Routing dette UDR [...] che fanno sì che tutto il traffico dagli Spoke, sia verso Internet, che tra Spoke e Hub, venga forzato verso il Firewall".

| Route table | Associata a | Route | Effetto |
|---|---|---|---|
| `rt-psn-psn-web`, `rt-psn-psn-mgmt` | tutte le subnet dello spoke | `0.0.0.0/0` → firewall; prefisso hub → firewall | Uscita Internet, verso hub e verso altri spoke sempre ispezionata |
| `rt-psn-appgw` | snet-appgw | prefissi degli spoke → firewall | Anche il traffico pubblicato passa dall'IDPS. Niente route di default: Application Gateway v2 deve uscire direttamente verso Internet |
| `rt-psn-gateway` (solo se c'è on-premises) | GatewaySubnet | prefissi degli spoke → firewall | Il traffico dal DC PSN agli spoke è ispezionato |

Il propagarsi delle route BGP è disattivato nelle route table degli spoke: una route appresa dalla VPN non può aggirare il firewall.

**Spoke-to-spoke.** Il progetto sceglie la prima delle due opzioni Microsoft: nessun peering diretto, il traffico tra spoke segue la `0.0.0.0/0` verso il firewall. Siccome la policy del firewall non contiene regole tra spoke, gli spoke sono **isolati di default**; un flusso tra spoke si apre con una regola esplicita nella policy figlia della PA.

### Perché la route table sta in un resource group separato

La policy PSN *Not allowed resource types* vieta `microsoft.network/routetables` nella Landing Zone, ma ogni spoke ha bisogno della sua UDR. Il modulo `spoke` crea perciò `rg-<spoke>-routing-psn`, contenente solo la route table, con un'**esenzione** dalla policy limitata a quel resource group. La PA non può modificare la route table (il suo ruolo custom non ha `routeTables/write`), ma può associarla alle subnet (`routeTables/join/action`).

La policy *Subnets must have PSN Route Table* (Deny) nega le subnet senza una route table `rt-psn-*`. Per non essere bloccate alla creazione, le subnet dello spoke sono dichiarate **inline** nella VNet: nascono già con route table e NSG.

## 4. I flussi del piccolo sito

### 4.1 Un visitatore apre il sito

```mermaid
sequenceDiagram
    autonumber
    actor U as Visitatore
    participant AGW as App Gateway WAF_v2 (hub)
    participant FW as Azure Firewall Premium (hub)
    participant VM as VM web nginx (spoke PA)

    U->>AGW: HTTPS www.ente.it (IP pubblico AGW)
    AGW->>AGW: TLS offload, regole OWASP 3.2 + Bot Manager (Prevention)
    AGW->>FW: HTTP verso 10.1.0.10 (UDR rt-psn-appgw)
    FW->>FW: regola PA "appgw-to-web-http" + IDPS
    FW->>VM: HTTP :80
    VM->>VM: NSG e UFW: :80 solo da snet-appgw
    VM-->>FW: risposta (UDR: prefisso hub verso firewall)
    FW-->>AGW: risposta
    AGW-->>U: HTTPS
```

È lo schema "Application Gateway prima del firewall" di Microsoft: il WAF protegge l'applicazione, il firewall aggiunge l'IDPS e mantiene la regola "tutto passa dal firewall". Il traffico di ritorno è simmetrico perché sia la subnet dell'App Gateway sia lo spoke hanno una route verso il firewall. nginx ricava l'IP reale del visitatore da `X-Forwarded-For`.

### 4.2 La VM risolve un nome

```mermaid
sequenceDiagram
    autonumber
    participant VM as VM spoke
    participant FW as DNS proxy del firewall
    participant IN as Resolver inbound
    participant Z as Zone private collegate all'hub
    participant OUT as Resolver outbound
    participant ONP as DNS on-premises PSN

    VM->>FW: query (DNS della VNet = IP del firewall)
    FW->>IN: inoltro
    alt zona privata (privatelink.*, zone della PA)
        IN->>Z: risoluzione
        Z-->>IN: record A privato
    else dominio on-premises (forwarding ruleset)
        IN->>OUT: regola del ruleset
        OUT->>ONP: inoltro
        ONP-->>OUT: risposta
    else nome pubblico
        IN-->>IN: Azure DNS ricorsivo
    end
    IN-->>FW: risposta
    FW-->>VM: risposta
```

È la raccomandazione Microsoft per le regole FQDN ("tutte le risorse in uscita attraverso il firewall usino lo stesso provider DNS del firewall stesso"). Nel manuale (§3.2.3): "Tutte le vnet sono configurate per fornire alle Vm [...] l'IP del Firewall come DNS server". Una zona privata creata dalla PA nello spoke diventa risolvibile quando viene collegata alla VNet hub: è il "link alla vnet di Connectivity" che il manuale assegna al PSN, e che il modulo `spoke` crea per ogni zona in `workload_private_dns_zones`.

### 4.3 L'amministratore configura la VM

Ci sono due modalità, scelte con `bastion_tunneling_enabled` e `ansible_controller`. Il manuale descrive solo l'accesso dal portale e non cita il tunneling, quindi la prima va concordata con il PSN.

**A. Con tunneling Bastion** (Ansible dal PC dell'operatore):

```mermaid
sequenceDiagram
    autonumber
    actor A as Operatore
    participant S as bastion-inventory.sh
    participant B as Azure Bastion (hub)
    participant VM as VM web
    A->>S: start
    S->>B: az network bastion tunnel (porta locale 2201)
    B->>VM: SSH :22 (NSG e UFW: solo da AzureBastionSubnet)
    A->>VM: ansible-playbook site.yml via 127.0.0.1:2201
```

**B. Senza tunneling** (controller Ansible nello spoke):

```mermaid
sequenceDiagram
    autonumber
    actor A as Operatore
    participant B as Azure Bastion (portale)
    participant C as Controller Ansible (snet-mgmt)
    participant VM as VM web
    A->>B: Connect → Bastion dal portale Azure (§3.2.5)
    B->>C: SSH :22 (NSG: solo da AzureBastionSubnet)
    A->>C: git clone + ansible-playbook site.yml
    C->>VM: SSH :22 con chiave dedicata (NSG: solo da 10.1.3.10/32, UFW: snet-mgmt)
```

Il traffico controller → VM web resta dentro la VNet dello spoke: come dice il manuale (§3.2.1), le subnet della stessa VNet "si vedono tra di loro, al netto di specifici NSG". Per questo il filtro è sugli NSG e non sul firewall. Il controller esce verso Internet solo dal firewall, per i repository Ubuntu e gli host git indicati in `git_fqdns`.

Le VM non hanno IP pubblico (policy *Network interfaces should not have public IPs*; *Not allowed resource types* vieta comunque gli IP pubblici nella Landing Zone). L'unico accesso è Bastion (§3.2.5).

### 4.4 Uscita verso Internet

Le VM escono solo per gli FQDN consentiti dalla regola applicativa `pa-app-os-updates` (repository Ubuntu); tutto il resto viene negato dal firewall. La subnet ha `default_outbound_access_enabled = false`, quindi non esiste un'uscita implicita di Azure che aggiri il firewall.

## 5. Firewall: policy padre e figlia

Il manuale (§3.2.4) descrive due livelli di policy: quelle del PSN "non sono modificabili dalla PA e precedono le policy che la pubblica amministrazione" inserisce.

```mermaid
flowchart TB
    P["fwp-psn-psn (padre, PSN)<br/>IDPS Deny, Threat Intel Deny, DNS proxy<br/>rcg-psn-baseline: NTP, AzureMonitor"]
    C["fwp-pa-psn (figlia, PA)<br/>pa-rcg-web: appgw → web :80/443<br/>pa-app-os-updates: repository Ubuntu"]
    F[afw-psn-hub]
    P -->|base_policy_id| C
    C -->|firewall_policy_id| F
```

- Il firewall è associato alla policy **figlia**, che eredita regole e impostazioni dalla padre. Le regole PSN vengono valutate per prime.
- I nomi delle regole della PA hanno il prefisso `pa` come suggerisce il manuale.
- Il gruppo `grp-psn-pa-fw-policy` ha il ruolo custom *[PSN] PA User - Child FW Policy* sulla sola policy figlia: può modificare rule collection group e regole, non le impostazioni della policy e non la padre.

## 6. Dove il progetto si discosta dal riferimento Microsoft

| Tema | Riferimento Microsoft | Progetto | Motivo |
|---|---|---|---|
| Spoke-to-spoke | Peering diretto consigliato per la bassa latenza | Sempre tramite firewall | Il manuale PSN impone che tutto il traffico tra spoke passi dal firewall |
| DDoS Protection | Consigliata sulle VNet perimetrali | Non attivata | Costo: piano Network Protection ≈ 2.683 €/mese (Azure) o ≈ 2.669 €/mese (listino PSN); IP Protection ≈ 181-201 € per IP al mese. Da valutare con il PSN |
| Gateway VPN | Nell'hub | Solo la subnet riservata | Il collegamento al DC PSN è realizzato e gestito dal PSN |
| Virtual Network Manager | Utile su larga scala | Non usato | Con 2 spoke Terraform basta; da valutare oltre la decina di spoke |
| Multi-region | Un hub per region | Una sola region (Italy North) | La policy *Allowed PSN locations* consente solo la region del PSN |
| Policy "Not allowed resource types" | – | Assegnata alla Landing Zone invece che alla Root | Alla Root bloccherebbe anche Firewall, App Gateway e Bastion dell'hub |
| Ispezione TLS | Disponibile con Premium | Non configurata | Richiede una CA intermedia in Key Vault concordata con il PSN |
| Accesso amministrativo | Bastion | Bastion; il tunneling è opzionale, in alternativa c'è il controller Ansible nello spoke | Il manuale descrive solo l'accesso dal portale (§3.2.5) |

## 7. Aggiungere uno spoke

1. Concordare con il PSN lo spazio di indirizzi (es. `10.2.0.0/22`).
2. Aggiungere in `terraform/main.tf` un nuovo `module "spoke_<nome>"` con `source = "./modules/spoke"` e i provider della subscription.
3. Aggiungere il prefisso a `local.spoke_prefixes`, così che le route dell'App Gateway e del gateway lo includano.
4. Aprire nella policy figlia solo i flussi necessari.
5. `terraform plan` e `terraform apply`.
