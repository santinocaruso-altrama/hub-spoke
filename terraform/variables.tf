variable "tenant_id" {
  description = "ID del tenant Entra ID dedicato alla PA."
  type        = string
}

variable "subscription_ids" {
  description = "Subscription per Management, Connectivity (HUB) e Workload (Spoke della Landing Zone)."
  type = object({
    management   = string
    connectivity = string
    workload     = string
  })
}

variable "location" {
  description = "Region PSN. Le policy negano ogni altra region (manuale §3.1.8)."
  type        = string
  default     = "italynorth"
}

variable "prefix" {
  description = "Prefisso breve per i nomi delle risorse (es. codice della PA)."
  type        = string
  default     = "psn"

  validation {
    condition     = can(regex("^[a-z0-9]{2,8}$", var.prefix))
    error_message = "Il prefisso deve avere da 2 a 8 caratteri minuscoli o cifre."
  }
}

variable "tags" {
  description = "Tag comuni a tutte le risorse."
  type        = map(string)
  default = {
    owner       = "psn"
    environment = "prod"
    managed-by  = "terraform"
  }
}

# ---------------------------------------------------------------- governance

variable "root_management_group_parent_id" {
  description = "Management group padre del gruppo radice PSN. Null = Tenant Root Group."
  type        = string
  default     = null
}

# ---------------------------------------------------------------- rete

variable "hub_address_space" {
  description = "Spazio di indirizzamento della VNet HUB."
  type        = string
  default     = "10.0.0.0/22"
}

variable "management_address_space" {
  description = "Spazio di indirizzamento della VNet dello spoke Management (backup, private endpoint)."
  type        = string
  default     = "10.0.8.0/24"
}

variable "workload_address_space" {
  description = "Spazio di indirizzamento della VNet dello spoke di workload della PA."
  type        = string
  default     = "10.1.0.0/22"
}

variable "onprem_address_prefixes" {
  description = "Reti on-premises del PSN raggiungibili via VPN (instradate verso il firewall)."
  type        = list(string)
  default     = []
}

variable "dns_forwarding_rules" {
  description = "Regole del DNS forwarding ruleset verso DNS on-premises (manuale §3.2.3). Il dominio termina con il punto."
  type = map(object({
    domain_name = string
    target_ips  = list(string)
  }))
  default = {}
}

variable "workload_private_dns_zones" {
  description = "Zone DNS private create dalla PA nello spoke e collegate alla VNet HUB."
  type        = list(string)
  default     = []
}

# ---------------------------------------------------------------- KMS

variable "create_managed_hsm" {
  description = "Crea il Managed HSM. Dopo la creazione va attivato (security domain) e popolato con le chiavi Thales BYOK."
  type        = bool
  default     = true
}

variable "managed_hsm_admin_object_ids" {
  description = "Object ID degli amministratori del Managed HSM (utenza di emergenza + operatori PSN)."
  type        = list(string)
  default     = []
}

variable "managed_hsm_soft_delete_days" {
  description = "Retention delle chiavi cancellate, da 7 a 90 giorni (manuale §3.4.3)."
  type        = number
  default     = 90
}

variable "cmk_key_id" {
  description = <<-EOT
    ID della chiave BYOK importata nel Managed HSM (versione inclusa o versionless).
    Finché è null non vengono creati Disk Encryption Set e VM: la policy PSN
    nega i dischi senza chiave gestita dal cliente.
  EOT
  type        = string
  default     = null
}

# ---------------------------------------------------------------- workload

variable "web_vm" {
  description = "VM web del piccolo sito. count = 0 per non crearla."
  type = object({
    count               = number
    size                = string
    admin_username      = string
    ssh_public_key_path = string
    data_classification = string
  })
  default = {
    count               = 1
    size                = "Standard_B2s"
    admin_username      = "azureadmin"
    ssh_public_key_path = "~/.ssh/id_rsa.pub"
    data_classification = "Ordinary"
  }

  validation {
    condition     = contains(["Ordinary", "Critical"], var.web_vm.data_classification)
    error_message = "data_classification deve essere Ordinary o Critical."
  }
}

# ---------------------------------------------------------------- accesso amministrativo

variable "bastion_sku" {
  description = "SKU di Azure Bastion: Standard (necessario per il tunneling) o Basic (più economico, solo accesso dal portale)."
  type        = string
  default     = "Standard"

  validation {
    condition     = contains(["Basic", "Standard"], var.bastion_sku)
    error_message = "bastion_sku deve essere Basic o Standard."
  }
}

variable "bastion_tunneling_enabled" {
  description = <<-EOT
    Abilita il tunneling (client nativo) su Bastion, usato da Ansible eseguito dal PC
    dell'operatore. Il manuale PSN non lo prevede esplicitamente: va chiesto al PSN con
    una Service Request. Se false, usare il controller Ansible (ansible_controller).
  EOT
  type        = bool
  default     = true

  validation {
    condition     = !var.bastion_tunneling_enabled || var.bastion_sku == "Standard"
    error_message = "Il tunneling richiede bastion_sku = \"Standard\"."
  }
}

variable "ansible_controller" {
  description = <<-EOT
    VM Linux nello spoke da cui eseguire Ansible quando il tunneling Bastion non è
    concesso. Si raggiunge da Bastion via portale; ha già Ansible, l'inventario e una
    chiave SSH autorizzata sulle VM web. git_fqdns: host git da cui clonare il repository
    (es. ["github.com"]), aperti sul firewall.
  EOT
  type = object({
    enabled   = bool
    size      = optional(string, "Standard_B1ms")
    git_fqdns = optional(list(string), [])
  })
  default = {
    enabled = false
  }
}

variable "appgw_ssl_certificate" {
  description = "Certificato PFX per l'HTTPS sull'Application Gateway. Null = solo HTTP (sconsigliato in produzione)."
  type = object({
    pfx_path = string
    password = string
  })
  default   = null
  sensitive = true
}

variable "site_hostname" {
  description = "Nome host pubblico del sito, usato per listener e probe dell'Application Gateway."
  type        = string
  default     = "www.example.gov.it"
}

variable "log_retention_days" {
  description = "Retention del Log Analytics workspace."
  type        = number
  default     = 90
}
