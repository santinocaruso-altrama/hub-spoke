# La topologia di rete Hub & Spoke in Azure

> Fonte: Azure Architecture Center, *Topologia di rete hub-spoke in Azure*
> <https://learn.microsoft.com/it-it/azure/architecture/networking/architecture/hub-spoke>
> (ultimo aggiornamento della pagina: 5 novembre 2026). Le frasi tra virgolette sono citazioni testuali.
> Come la applichiamo nel progetto: [02-hub-spoke-nel-progetto.md](02-hub-spoke-nel-progetto.md).

## 1. Cos'è

Microsoft definisce il modello così: "Il modello di rete hub-spoke, noto anche come *hub e spoke*, è la topologia di rete consigliata dal Cloud Adoption Framework per Azure".

L'idea è semplice:

- una **rete virtuale hub** è il punto centrale di connettività e ospita i servizi condivisi (firewall, accesso amministrativo, DNS, gateway verso on-premises);
- più **reti virtuali spoke** ospitano i carichi di lavoro, isolate tra loro;
- hub e spoke sono collegati con il **peering di rete virtuale**.

```mermaid
flowchart TB
    INET((Internet))
    ONP[Rete on-premises]

    subgraph HUB["VNet HUB (servizi condivisi)"]
        FW[Azure Firewall]
        BAS[Azure Bastion]
        GW[Gateway VPN / ExpressRoute]
        DNS[DNS Private Resolver]
    end

    subgraph S1["VNet Spoke 1 - produzione"]
        W1[Workload]
    end
    subgraph S2["VNet Spoke 2 - test"]
        W2[Workload]
    end
    subgraph S3["VNet Spoke 3 - servizi"]
        W3[Workload]
    end

    INET <--> FW
    ONP <--> GW
    HUB <-. peering .-> S1
    HUB <-. peering .-> S2
    HUB <-. peering .-> S3
```

### Perché usarlo

| Beneficio | Cosa significa |
|---|---|
| Servizi condivisi | DNS, NTP, identità, firewall stanno una volta sola nell'hub e servono tutti gli spoke |
| Sicurezza centralizzata | Un unico punto di ispezione e controllo per il traffico in ingresso, in uscita e tra spoke |
| Isolamento | Ogni ambiente o workload ha il suo spoke, anche in subscription diverse |
| Costi | "un'istanza condivisa di Azure Firewall costa meno di più appliance virtuali distribuite per carico di lavoro" |
| Scalabilità | Supera i limiti di una singola subscription; gli spoke si aggiungono senza toccare gli altri |

L'hub è una risorsa regionale: "Se i carichi di lavoro si trovano in più aree, posizionare un hub in ogni area".

## 2. I componenti

| Componente | Ruolo |
|---|---|
| **VNet hub** | Servizi di rete condivisi, connettività con on-premises, controllo dell'ingresso e dell'uscita, accesso remoto, routing |
| **VNet spoke** | Isolano i workload; possono stare in subscription diverse. "Nella maggior parte degli scenari, si dovrebbe collegare ogni spoke a una singola rete hub nella stessa regione" |
| **Peering** | Connessione "nontransitiva e a bassa latenza" sul backbone Azure. Il peering diretto tra spoke va usato "solo in circostanze particolari" |
| **Azure Firewall** | Punto di uscita verso Internet per gli spoke; ispezione con IDPS; proxy DNS per le regole FQDN. Lo SKU Premium aggiunge ispezione TLS, IDPS e filtro URL |
| **Azure Bastion** | Accesso RDP/SSH alle VM "senza esporre gli indirizzi IP pubblici" |
| **Gateway VPN / ExpressRoute** | Collegano l'hub alla rete on-premises; gli spoke usano il gateway dell'hub |
| **Route table (UDR)** | Forzano il traffico degli spoke verso il firewall |
| **NSG** | Filtrano il traffico sulle subnet degli spoke |
| **Azure Monitor / Network Watcher** | Log e metriche dell'hub, Connection Monitor, Traffic Analytics, flow log |
| **Azure DDoS Protection** | Da attivare sulle reti con IP pubblici (firewall, gateway) |
| **Azure Virtual Network Manager** | Gestione su larga scala: gruppi di rete, connettività, regole di sicurezza, UDR automatiche, IPAM |

### Subnet obbligatorie dell'hub

- **AzureFirewallSubnet**: "Creare una subnet denominata *AzureFirewallSubnet* con un intervallo di indirizzi di almeno `/26`". Non supporta gli NSG.
- **GatewaySubnet**: almeno `/26`, per non limitare lo SKU del gateway e permettere circuiti ExpressRoute aggiuntivi.

## 3. I flussi di traffico

```mermaid
flowchart LR
    subgraph Spoke A
        A[VM]
    end
    subgraph HUB
        FW[Azure Firewall]
        GW[Gateway]
    end
    subgraph Spoke B
        B[VM]
    end
    INET((Internet))
    ONP[On-premises]

    A -- "1 uscita (UDR 0.0.0.0/0)" --> FW --> INET
    A -- "2 spoke-to-spoke (UDR)" --> FW --> B
    A -- "3 verso on-premises" --> FW --> GW --> ONP
    INET -- "4 ingresso (DNAT o reverse proxy)" --> FW
```

1. **Spoke verso Internet.** "Uno scopo principale della topologia di rete hub-spoke è indirizzare il traffico Internet in uscita attraverso i meccanismi di controllo nell'hub." Serve una UDR nello spoke che mandi `0.0.0.0/0` al firewall. Il traffico esce con gli IP pubblici del firewall (SNAT); per più porte SNAT si può collegare un NAT Gateway alla `AzureFirewallSubnet`.
2. **Spoke verso spoke.** Il peering non è transitivo, quindi due spoke non si vedono da soli. Le strade sono due:
   - **attraverso il firewall dell'hub**: UDR negli spoke verso il firewall e peering che accettano traffico inoltrato. Aggiunge un hop ma permette l'ispezione;
   - **peering diretto o connettività diretta di Virtual Network Manager**: "non aggiunge un hop tra i due raggi ed è consigliato per ridurre al minimo la latenza", da limitare a spoke dello stesso ambiente e workload.
3. **Spoke verso on-premises.** Nel peering dell'hub si consente il transito del gateway, negli spoke si usa il gateway remoto, e tutti i peering accettano il traffico inoltrato.
4. **Internet verso spoke.** Il firewall può fare DNAT verso il backend privato, ma in quel caso il backend vede l'IP del firewall. Se serve l'IP del client si termina la connessione su un reverse proxy (**Application Gateway** o Front Door), che lo passa nell'header `X-Forwarded-For`.

## 4. Raccomandazioni Well-Architected

| Pilastro | Raccomandazioni principali |
|---|---|
| **Affidabilità** | Zone di disponibilità per i servizi dell'hub; un hub per region con i soli spoke della stessa region; failover ExpressRoute verso VPN; tutte le risorse che escono dal firewall devono usare lo stesso DNS del firewall (proxy DNS), altrimenti le regole FQDN bloccano traffico legittimo |
| **Sicurezza** | DDoS Protection sulle VNet perimetrali; "impostare sempre regole esplicite `deny` nei gruppi di sicurezza di rete"; Azure Firewall Premium per IDPS e ispezione TLS; regole di amministrazione della sicurezza di Virtual Network Manager, che "hanno la precedenza e vengono valutate prima delle regole del gruppo di sicurezza di rete" |
| **Costi** | Firewall condiviso invece di appliance per workload; SKU adatto alle funzioni usate; peering diretto per flussi ad alto volume e basso rischio tra spoke; filtri sui flow log |
| **Eccellenza operativa** | Impostazioni di diagnostica su Firewall, Bastion e gateway, ma senza raccogliere log inutili ("possono comportare costi di monitoraggio elevati"); Connection Monitor; Traffic Analytics; piano di indirizzamento senza sovrapposizioni con on-premises |
| **Prestazioni** | Peering diretto per i flussi a bassa latenza; SKU del gateway adeguato; l'IDPS riduce il throughput del firewall; ExpressRoute FastPath con le appliance di ispezione nell'hub |

## 5. Alternative e scenari avanzati

- **Azure Virtual Network Manager**: gestisce peering, route table e regole di sicurezza su molti spoke tra subscription e region (gruppi connessi, mesh, IPAM, distribuzioni controllate).
- **Azure Virtual WAN**: hub gestito da Microsoft. L'hub-spoke "classico" gestito dal cliente resta preferibile quando servono appliance non supportate da Virtual WAN o una configurazione più flessibile.
- **Più hub** (multi-region o throughput oltre un singolo firewall/gateway) con criteri comuni tramite **Azure Firewall Manager**.
- **Azure Route Server** per transito ExpressRoute-VPN o prefissi BGP personalizzati.

## 6. Pianificazione degli indirizzi

- Pianificare lo spazio IP in base ai peering e senza sovrapposizioni con on-premises e altre VNet Azure (IPAM di Virtual Network Manager).
- "Il numero di peering di rete virtuale per ciascuna rete virtuale è limitato": con molti spoke da interconnettere servono il firewall o Virtual Network Manager.
- Il peering funziona anche tra subscription e tenant Microsoft Entra diversi.
- È la base delle **Azure Landing Zone**: hub nella subscription di Connectivity, spoke nelle subscription di Landing Zone.

## Riferimenti

- Architettura hub-spoke: <https://learn.microsoft.com/it-it/azure/architecture/networking/architecture/hub-spoke>
- Hub-spoke con Virtual WAN: <https://learn.microsoft.com/it-it/azure/architecture/networking/architecture/hub-spoke-virtual-wan-architecture>
- Topologia di rete nel Cloud Adoption Framework: <https://learn.microsoft.com/it-it/azure/cloud-adoption-framework/ready/azure-best-practices/hub-spoke-network-topology>
- Firewall e Application Gateway: <https://learn.microsoft.com/it-it/azure/architecture/example-scenario/gateway/firewall-application-gateway>
- Architettura del DNS Private Resolver: <https://learn.microsoft.com/it-it/azure/dns/private-resolver-architecture>
- Esempio di implementazione: <https://github.com/Azure-Samples/azure-hub-spoke>
